#include "process_spectrum.h"

#include <audioclient.h>
#include <mmdeviceapi.h>
#include <mmreg.h>
#include <process.h>
#include <wrl.h>
#include <wrl/wrappers/corewrappers.h>

#include <utility>

namespace shiki {
namespace {
using Microsoft::WRL::ClassicCom;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::FtmBase;
using Microsoft::WRL::Make;
using Microsoft::WRL::RuntimeClass;
using Microsoft::WRL::RuntimeClassFlags;
using Microsoft::WRL::Wrappers::Event;

// The installed 19041 SDK predates this ABI. Both enum fields are 32-bit.
// https://learn.microsoft.com/en-us/samples/microsoft/windows-classic-samples/applicationloopbackaudio-sample/
struct LoopbackActivationParams {
  DWORD type = 1;  // AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK
  DWORD process_id = GetCurrentProcessId();
  DWORD mode = 0;  // PROCESS_LOOPBACK_MODE_INCLUDE_TARGET_PROCESS_TREE
};
static_assert(sizeof(LoopbackActivationParams) == 12);

class Activation : public RuntimeClass<RuntimeClassFlags<ClassicCom>,
                                       IActivateAudioInterfaceCompletionHandler,
                                       FtmBase> {
 public:
  LoopbackActivationParams params;
  Event done{CreateEventW(nullptr, TRUE, FALSE, nullptr)};
  ComPtr<IAudioClient> client;

  IFACEMETHODIMP ActivateCompleted(
      IActivateAudioInterfaceAsyncOperation* operation) override {
    HRESULT status = E_FAIL;
    ComPtr<IUnknown> result;
    if (SUCCEEDED(operation->GetActivateResult(&status, &result)) &&
        SUCCEEDED(status) && result) {
      result.As(&client);
    }
    SetEvent(done.Get());
    return S_OK;
  }
};

ComPtr<IAudioClient> OpenProcessAudio(HANDLE stop) {
  auto activation = Make<Activation>();
  if (!activation || !activation->done.IsValid()) return {};
  PROPVARIANT arguments{};
  arguments.vt = VT_BLOB;
  arguments.blob.cbSize = sizeof(activation->params);
  arguments.blob.pBlobData = reinterpret_cast<BYTE*>(&activation->params);
  ComPtr<IActivateAudioInterfaceAsyncOperation> pending;
  if (FAILED(ActivateAudioInterfaceAsync(L"VAD\\Process_Loopback",
                                         __uuidof(IAudioClient), &arguments,
                                         activation.Get(), &pending))) {
    return {};
  }
  const HANDLE events[] = {stop, activation->done.Get()};
  if (WaitForMultipleObjects(ARRAYSIZE(events), events, FALSE, 2000) !=
      WAIT_OBJECT_0 + 1) return {};
  return activation->client;
}
}  // namespace

ProcessSpectrum::~ProcessSpectrum() {
  Stop();
}

bool ProcessSpectrum::IsSupported() {
  OSVERSIONINFOEXW minimum{};
  minimum.dwOSVersionInfoSize = sizeof(minimum);
  minimum.dwBuildNumber = 20348;
  const auto mask = VerSetConditionMask(0, VER_BUILDNUMBER, VER_GREATER_EQUAL);
  return VerifyVersionInfoW(&minimum, VER_BUILDNUMBER, mask) != FALSE;
}

bool ProcessSpectrum::Start(
    std::function<void(const AudioSpectrum::Bands&)> consumer) {
  Stop();
  if (!IsSupported() || !consumer) return false;
  stop_ = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (!stop_) return false;
  consume_ = std::move(consumer);
  thread_ = reinterpret_cast<HANDLE>(
      _beginthreadex(nullptr, 0, Run, this, 0, nullptr));
  if (!thread_) Stop();
  return thread_ != nullptr;
}

void ProcessSpectrum::Stop() {
  if (thread_) {
    SetEvent(stop_);
    WaitForSingleObject(thread_, INFINITE);
    CloseHandle(thread_);
    thread_ = nullptr;
  }
  if (stop_) CloseHandle(std::exchange(stop_, nullptr));
  consume_ = {};
}

unsigned __stdcall ProcessSpectrum::Run(void* context) {
  if (FAILED(CoInitializeEx(nullptr, COINIT_MULTITHREADED))) return 0;
  static_cast<ProcessSpectrum*>(context)->Capture();
  CoUninitialize();
  return 0;
}

void ProcessSpectrum::Capture() {
  Event samples{CreateEventW(nullptr, FALSE, FALSE, nullptr)};
  if (!samples.IsValid()) return;
  const auto client = OpenProcessAudio(stop_);
  if (!client || WaitForSingleObject(stop_, 0) == WAIT_OBJECT_0) return;
  constexpr DWORD rate = AudioSpectrum::kSampleRate;
  const WAVEFORMATEX format{
      WAVE_FORMAT_IEEE_FLOAT, 2, rate, rate * 8, 8, 32, 0};
  constexpr DWORD flags = AUDCLNT_STREAMFLAGS_LOOPBACK |
                          AUDCLNT_STREAMFLAGS_EVENTCALLBACK |
                          AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM;
  ComPtr<IAudioCaptureClient> input;
  if (FAILED(client->Initialize(AUDCLNT_SHAREMODE_SHARED, flags, 0, 0, &format,
                                 nullptr)) ||
      FAILED(client->GetService(IID_PPV_ARGS(&input))) ||
      FAILED(client->SetEventHandle(samples.Get())) ||
      FAILED(client->Start())) return;

  AudioSpectrum analyzer;
  AudioSpectrum::Bands last{};
  const auto publish = [&](const AudioSpectrum::Bands& levels) {
    if (last != levels) {
      last = levels;
      consume_(levels);
    }
  };
  const HANDLE events[] = {stop_, samples.Get()};
  bool ok = true;
  while (ok) {
    const auto signal = WaitForMultipleObjects(ARRAYSIZE(events), events,
                                               FALSE, 150);
    if (signal == WAIT_TIMEOUT) {
      analyzer.Reset();
      publish({});
      continue;
    }
    if (signal != WAIT_OBJECT_0 + 1) break;

    // Each packet is acquired and released on this same worker thread.
    // https://learn.microsoft.com/windows/win32/api/audioclient/nf-audioclient-iaudiocaptureclient-getbuffer
    while (WaitForSingleObject(stop_, 0) != WAIT_OBJECT_0) {
      UINT32 pending = 0;
      ok = SUCCEEDED(input->GetNextPacketSize(&pending));
      if (!ok || !pending) break;
      BYTE* bytes = nullptr;
      UINT32 frames = 0;
      DWORD packet_flags = 0;
      ok = SUCCEEDED(input->GetBuffer(&bytes, &frames, &packet_flags,
                                       nullptr, nullptr));
      if (!ok) break;
      if (packet_flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY) {
        analyzer.Reset();
      }
      analyzer.Feed(packet_flags & AUDCLNT_BUFFERFLAGS_SILENT
                        ? nullptr
                        : reinterpret_cast<const float*>(bytes),
                    frames, publish);
      ok = SUCCEEDED(input->ReleaseBuffer(frames));
      if (!ok) break;
    }
  }
  client->Stop();
  publish({});
}

}  // namespace shiki

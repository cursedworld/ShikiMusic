#include "spectrum_channel.h"

#include <flutter/event_stream_handler_functions.h>
#include <flutter/standard_method_codec.h>

#include <utility>

namespace shiki {
namespace {
constexpr UINT kSpectrumFrame = WM_APP + 0x61;
using Value = flutter::EncodableValue;
}  // namespace

SpectrumChannel::SpectrumChannel(HWND window,
                                 flutter::BinaryMessenger* messenger)
    : window_(window),
      events_(messenger, "shiki/music_spectrum",
              &flutter::StandardMethodCodec::GetInstance()),
      capabilities_(messenger, "shiki/music_spectrum_capabilities",
                    &flutter::StandardMethodCodec::GetInstance()) {
  capabilities_.SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() == "available") {
      result->Success(Value(ProcessSpectrum::IsSupported()));
    } else {
      result->NotImplemented();
    }
  });
  events_.SetStreamHandler(
      std::make_unique<flutter::StreamHandlerFunctions<Value>>(
          [this](const Value*, auto&& sink) {
            Stop();
            sink_ = std::move(sink);
            capture_.Start([this](const auto& frame) { PostFrame(frame); });
            return nullptr;
          },
          [this](const Value*) {
            Stop();
            return nullptr;
          }));
}

SpectrumChannel::~SpectrumChannel() {
  events_.SetStreamHandler(nullptr);
  capabilities_.SetMethodCallHandler(nullptr);
  Stop();
}

void SpectrumChannel::Stop() {
  capture_.Stop();
  sink_.reset();
  const std::lock_guard<std::mutex> lock(mutex_);
  pending_.reset();
}

void SpectrumChannel::PostFrame(const AudioSpectrum::Bands& frame) {
  const std::lock_guard<std::mutex> lock(mutex_);
  const bool should_post = !pending_.has_value();
  pending_ = frame;
  if (should_post && !PostMessageW(window_, kSpectrumFrame, 0, 0)) {
    pending_.reset();
  }
}

bool SpectrumChannel::HandleMessage(UINT message) {
  if (message != kSpectrumFrame) return false;
  std::optional<AudioSpectrum::Bands> frame;
  {
    const std::lock_guard<std::mutex> lock(mutex_);
    frame = std::exchange(pending_, std::nullopt);
  }
  if (frame && sink_) {
    sink_->Success(Value(std::vector<float>(frame->begin(), frame->end())));
  }
  return true;
}

}  // namespace shiki

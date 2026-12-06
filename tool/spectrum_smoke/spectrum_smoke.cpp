#include "process_spectrum.h"

#include <mmsystem.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <iostream>
#include <string_view>
#include <vector>

namespace {
using shiki::AudioSpectrum;

std::vector<float> TonePcm(double hz, float amplitude, float right_gain) {
  constexpr size_t frames = AudioSpectrum::kSampleRate / 5;
  std::vector<float> pcm(frames * 2);
  for (size_t i = 0; i < frames; ++i) {
    const float value = amplitude * static_cast<float>(
        std::sin(6.283185307179586 * hz * i / AudioSpectrum::kSampleRate));
    pcm[2 * i] = value;
    pcm[2 * i + 1] = right_gain * value;
  }
  return pcm;
}

AudioSpectrum::Bands Tone(double hz, float right_gain, float amplitude = 0.22f) {
  const auto pcm = TonePcm(hz, amplitude, right_gain);
  AudioSpectrum analyzer;
  AudioSpectrum::Bands last{};
  analyzer.Feed(pcm.data(), pcm.size() / 2,
                [&](const auto& levels) { last = levels; });
  return last;
}

size_t Peak(const AudioSpectrum::Bands& levels) {
  return static_cast<size_t>(
      std::max_element(levels.begin(), levels.end()) - levels.begin());
}

bool CheckDynamics() {
  const auto pcm = TonePcm(440, 0.28f, 1);
  const auto strongest = Tone(440, 1, 0.49f);
  const auto quiet = Tone(4300, 1, 0.007f);
  AudioSpectrum analyzer;
  float attack = 0;
  float steady = 0;
  int frames = 0;
  analyzer.Feed(pcm.data(), pcm.size() / 2, [&](const auto& levels) {
    steady = levels[Peak(levels)];
    if (++frames == 1) attack = steady;
  });

  frames = 0;
  float tail = 0;
  float end = steady;
  analyzer.Feed(nullptr, AudioSpectrum::kSampleRate / 2, [&](const auto& levels) {
    end = levels[Peak(levels)];
    if (++frames == 4) tail = end;
  });

  const float contrast = strongest[Peak(strongest)] - steady;
  std::cout << "Dynamics: attack=" << attack / steady
            << " louder-note contrast=" << contrast << " tail=" << tail / steady
            << " quiet-note level=" << quiet[Peak(quiet)]
            << " silence=" << end << "\n";
  return steady > 0.5f && attack > 0.88f * steady && contrast > 0.10f &&
         tail > 0.05f * steady && tail < 0.32f * steady &&
         quiet[Peak(quiet)] > 0.26f && end == 0;
}

bool PlayQuietTone(unsigned hz) {
  constexpr DWORD rate = AudioSpectrum::kSampleRate;
  std::vector<int16_t> pcm(rate / 2);
  for (size_t i = 0; i < pcm.size(); ++i) {
    const double window = std::min({1.0, i / 500.0, (pcm.size() - i) / 500.0});
    pcm[i] = static_cast<int16_t>(
        450 * window * std::sin(6.283185307179586 * hz * i / rate));
  }
  const HANDLE done = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  if (!done) return false;
  const WAVEFORMATEX format{WAVE_FORMAT_PCM, 1, rate, rate * 2, 2, 16, 0};
  HWAVEOUT player = nullptr;
  bool result = false;
  if (waveOutOpen(&player, WAVE_MAPPER, &format,
                  reinterpret_cast<DWORD_PTR>(done), 0, CALLBACK_EVENT) ==
      MMSYSERR_NOERROR) {
    ResetEvent(done);
    WAVEHDR buffer{};
    buffer.lpData = reinterpret_cast<LPSTR>(pcm.data());
    buffer.dwBufferLength = static_cast<DWORD>(pcm.size() * sizeof(int16_t));
    if (waveOutPrepareHeader(player, &buffer, sizeof(buffer)) == MMSYSERR_NOERROR) {
      if (waveOutWrite(player, &buffer, sizeof(buffer)) == MMSYSERR_NOERROR) {
        result = WaitForSingleObject(done, 2000) == WAIT_OBJECT_0;
      }
      waveOutReset(player);
      waveOutUnprepareHeader(player, &buffer, sizeof(buffer));
    }
    waveOutClose(player);
  }
  CloseHandle(done);
  return result;
}

bool CheckCapture() {
  shiki::ProcessSpectrum capture;
  std::atomic<int> bass{0}, treble{0}, total{0};
  if (!capture.Start([&](const auto& levels) {
        ++total;
        const auto peak = Peak(levels);
        if (levels[peak] < 0.26f) return;
        if (peak < 7) ++bass;
        if (peak > 15) ++treble;
      })) {
    std::cerr << "Process loopback unavailable\n";
    return false;
  }
  Sleep(220);
  const bool initially_quiet = total == 0;
  const bool rendered = PlayQuietTone(110) && PlayQuietTone(4300);
  capture.Stop();
  const int stopped_at = total;
  Sleep(80);
  if (!initially_quiet || !rendered || bass < 3 || treble < 3 ||
      total != stopped_at) {
    std::cerr << "Capture check failed: quiet=" << initially_quiet
              << " render=" << rendered << " bass=" << bass
              << " treble=" << treble << "\n";
    return false;
  }
  std::cout << "PASS: live process audio, bass " << bass << " frames, treble "
            << treble << ", no frames after stop\n";
  return true;
}

uint64_t CpuTicks() {
  FILETIME created{}, exited{}, kernel{}, user{};
  GetProcessTimes(GetCurrentProcess(), &created, &exited, &kernel, &user);
  const auto ticks = [](const FILETIME& time) {
    return (uint64_t{time.dwHighDateTime} << 32) | time.dwLowDateTime;
  };
  return ticks(kernel) + ticks(user);
}

void Benchmark() {
  std::vector<float> pcm(AudioSpectrum::kSampleRate * 2);
  for (unsigned i = 0; i < AudioSpectrum::kSampleRate; ++i) {
    pcm[2 * i] = pcm[2 * i + 1] = static_cast<float>(
        0.1 * std::sin(6.283185307179586 * i * 440 / AudioSpectrum::kSampleRate));
  }
  AudioSpectrum analyzer;
  double checksum = 0;
  const auto before = CpuTicks();
  for (int second = 0; second < 120; ++second) {
    analyzer.Feed(pcm.data(), AudioSpectrum::kSampleRate,
                  [&](const auto& levels) { checksum += levels[Peak(levels)]; });
  }
  const double ms = (CpuTicks() - before) / 10000.0;
  std::cout << "120 seconds of PCM: " << ms << " ms CPU ("
            << ms / 120 << " ms CPU per second of audio), checksum "
            << checksum << "\n";
}
}  // namespace

int main(int argc, char** argv) {
  if (argc == 2 && std::string_view(argv[1]) == "--capture") {
    return CheckCapture() ? 0 : 1;
  }
  if (argc == 2 && std::string_view(argv[1]) == "--benchmark") {
    Benchmark();
    return 0;
  }
  const auto bass = Tone(110, 1);
  const auto middle = Tone(1100, 1);
  const auto treble = Tone(6100, -1);
  if (!(Peak(bass) < Peak(middle) && Peak(middle) < Peak(treble)) ||
      bass[Peak(bass)] < 0.5f || middle[Peak(middle)] < 0.5f ||
      treble[Peak(treble)] < 0.5f) {
    std::cerr << "Expected distinct bass, mid and treble peaks, including "
                 "opposite-phase stereo\n";
    return 1;
  }

  AudioSpectrum silence;
  int frames = 0;
  bool nonzero = false;
  silence.Feed(nullptr, AudioSpectrum::kSampleRate, [&](const auto& levels) {
    ++frames;
    nonzero |= std::any_of(levels.begin(), levels.end(),
                           [](float v) { return v != 0; });
  });
  if (nonzero || frames < 24 || frames > 30) {
    std::cerr << "Expected zero levels in silence at a bounded frame rate\n";
    return 1;
  }
  std::cout << "PASS: three frequency regions, separate stereo channels, "
               "silence, " << frames << " frames per second\n";
  if (!CheckDynamics()) {
    std::cerr << "Expected a fast attack, headroom for accents, and a short "
                 "gradual decay to silence\n";
    return 1;
  }
}

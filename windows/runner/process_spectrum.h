#ifndef RUNNER_PROCESS_SPECTRUM_H_
#define RUNNER_PROCESS_SPECTRUM_H_

#include <windows.h>

#include <functional>

#include "audio_spectrum.h"

namespace shiki {

// Reads rendered audio from this process. The consumer runs on the capture
// thread; Start and Stop are owned by the window's thread.
class ProcessSpectrum {
 public:
  ProcessSpectrum() = default;
  ~ProcessSpectrum();
  ProcessSpectrum(const ProcessSpectrum&) = delete;
  ProcessSpectrum& operator=(const ProcessSpectrum&) = delete;

  static bool IsSupported();
  bool Start(std::function<void(const AudioSpectrum::Bands&)> consumer);
  void Stop();

 private:
  static unsigned __stdcall Run(void* context);
  void Capture();

  HANDLE stop_ = nullptr;
  HANDLE thread_ = nullptr;
  std::function<void(const AudioSpectrum::Bands&)> consume_;
};

}  // namespace shiki

#endif  // RUNNER_PROCESS_SPECTRUM_H_

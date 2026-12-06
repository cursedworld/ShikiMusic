#ifndef RUNNER_SPECTRUM_CHANNEL_H_
#define RUNNER_SPECTRUM_CHANNEL_H_

#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/method_channel.h>

#include <memory>
#include <mutex>
#include <optional>

#include "process_spectrum.h"

namespace shiki {

class SpectrumChannel {
 public:
  SpectrumChannel(HWND window, flutter::BinaryMessenger* messenger);
  ~SpectrumChannel();
  bool HandleMessage(UINT message);

 private:
  // At most one notification is queued even if Flutter is busy. Raw audio
  // never crosses this boundary, only the latest set of 24 magnitudes.
  void PostFrame(const AudioSpectrum::Bands& frame);
  void Stop();

  HWND window_;
  flutter::EventChannel<flutter::EncodableValue> events_;
  flutter::MethodChannel<flutter::EncodableValue> capabilities_;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> sink_;
  std::mutex mutex_;
  std::optional<AudioSpectrum::Bands> pending_;
  ProcessSpectrum capture_;
};

}  // namespace shiki

#endif  // RUNNER_SPECTRUM_CHANNEL_H_

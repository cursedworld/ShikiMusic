#ifndef RUNNER_AUDIO_SPECTRUM_H_
#define RUNNER_AUDIO_SPECTRUM_H_

#include <algorithm>
#include <array>
#include <cmath>
#include <complex>
#include <cstddef>

namespace shiki {

// Overlapping Hann-windowed FFTs from stereo PCM. Each channel contributes
// power separately so music with opposing stereo phases does not disappear.
class AudioSpectrum {
 public:
  static constexpr unsigned kSampleRate = 44100;
  static constexpr size_t kBandCount = 24;
  using Bands = std::array<float, kBandCount>;

  AudioSpectrum() {
    constexpr double tau = 6.283185307179586;
    for (size_t i = 0; i < kWindowSize; ++i) {
      window_[i] = static_cast<float>(
          0.5 - 0.5 * std::cos(tau * static_cast<double>(i) / (kWindowSize - 1)));
    }
    for (size_t i = 0; i < roots_.size(); ++i) {
      const double angle = -tau * static_cast<double>(i) / kWindowSize;
      roots_[i] = {static_cast<float>(std::cos(angle)),
                   static_cast<float>(std::sin(angle))};
    }
    for (size_t i = 0; i < edges_.size(); ++i) {
      const double hz =
          55 * std::pow(16000.0 / 55, static_cast<double>(i) / kBandCount);
      edges_[i] = static_cast<size_t>(
          std::ceil(hz * kWindowSize / kSampleRate));
    }
  }

  // WASAPI may supply a silent packet with no sample pointer.
  template <class Consumer>
  void Feed(const float* pcm, size_t frames, Consumer&& consume) {
    for (size_t i = 0; i < frames; ++i) {
      left_[head_] = pcm ? CleanSample(pcm[2 * i]) : 0;
      right_[head_] = pcm ? CleanSample(pcm[2 * i + 1]) : 0;
      head_ = (head_ + 1) & (kWindowSize - 1);
      if (--until_frame_ == 0) {
        consume(Analyze());
        until_frame_ = kSampleRate / 30;
      }
    }
  }

  void Reset() {
    head_ = 0;
    until_frame_ = kWindowSize;
    levels_.fill(0);
  }

 private:
  static constexpr size_t kWindowSize = 2048;
  using Samples = std::array<float, kWindowSize>;

  static float CleanSample(float sample) {
    return std::isfinite(sample) ? std::clamp(sample, -1.0f, 1.0f) : 0;
  }

  void AccumulatePower(const Samples& samples) {
    size_t reversed = 0;
    for (size_t i = 0; i < kWindowSize; ++i) {
      fft_[reversed] = {samples[(head_ + i) & (kWindowSize - 1)] * window_[i],
                        0};
      size_t bit = kWindowSize >> 1;
      for (; reversed & bit; bit >>= 1) reversed ^= bit;
      reversed ^= bit;
    }
    for (size_t size = 2; size <= kWindowSize; size <<= 1) {
      const size_t half = size >> 1;
      for (size_t i = 0; i < kWindowSize; i += size) {
        for (size_t j = 0; j < half; ++j) {
          const auto a = fft_[i + j];
          const auto b = fft_[i + j + half] * roots_[j * (kWindowSize / size)];
          fft_[i + j] = a + b;
          fft_[i + j + half] = a - b;
        }
      }
    }
    for (size_t i = edges_.front(); i < edges_.back(); ++i) {
      power_[i] += std::norm(fft_[i]);
    }
  }

  const Bands& Analyze() {
    power_.fill(0);
    AccumulatePower(left_);
    AccumulatePower(right_);
    for (size_t i = 0; i < levels_.size(); ++i) {
      const size_t end = std::max(edges_[i + 1], edges_[i] + 1);
      const float power = *std::max_element(
          power_.begin() + edges_[i], power_.begin() + end);
      constexpr float scale = 8.0f / (kWindowSize * kWindowSize);
      const float db = 10.0f * std::log10(power * scale + 1e-12f);
      // Leave room for loud accents without losing quiet notes at low volume.
      const float strength = std::clamp((db + 72.0f) / 66.0f, 0.0f, 1.0f);
      const float goal = strength * (0.40f + 0.60f * strength);
      float& level = levels_[i];
      level += (goal > level ? 0.96f : 0.45f) * (goal - level);
      if (level < 0.008f) level = 0;
    }
    return levels_;
  }

  size_t head_ = 0;
  size_t until_frame_ = kWindowSize;
  Samples left_{}, right_{}, window_{};
  std::array<std::complex<float>, kWindowSize / 2> roots_{};
  std::array<std::complex<float>, kWindowSize> fft_{};
  std::array<float, kWindowSize / 2> power_{};
  std::array<size_t, kBandCount + 1> edges_{};
  Bands levels_{};
};

}  // namespace shiki

#endif  // RUNNER_AUDIO_SPECTRUM_H_

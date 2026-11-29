#include "shiki_loudness.h"

#include <math.h>
#include <stdint.h>
#include <stdlib.h>

/* dr_mp3, upstream 7f032b984ae5dd3ab8a58721375aca9200f91965.
 * The vendored header contains its MIT-0 / public domain license. */
#define DR_MP3_IMPLEMENTATION
#define DR_MP3_ONLY_MP3
#define DR_MP3_FLOAT_OUTPUT
#include "vendor/dr_mp3.h"

enum {
  chunk_frames = 8192,
  max_seconds = 7200,
  max_blocks = 10 * max_seconds,
  blocks_per_chunk = 1024,
  max_chunks = (max_blocks + blocks_per_chunk - 1) / blocks_per_chunk
};

typedef struct {
  double b0, b1, b2, a1, a2;
} Biquad;

typedef struct {
  double z1, z2;
} FilterState;

typedef struct {
  drmp3 mp3;
  Biquad shelf, highpass;
  FilterState shelf_state[2], highpass_state[2];
  uint32_t frames, next_hop, hops, count;
  double parts[4], energy;
  float *blocks[max_chunks];
  float pcm[chunk_frames * 2];
  double lufs;
} Scan;

/* K-weighting: ITU-R BS.1770-5 Annex 1. The filter parameters reproduce
 * Tables 1 and 2 at 48 kHz and are mapped to the actual MP3 sample rate. */
static void init_filters(Scan *s) {
  const double pi = 3.14159265358979323846;
  double k = tan(pi * 1681.974450955533 / s->mp3.sampleRate);
  double q = 0.7071752369554196;
  double vh = pow(10.0, 3.999843853973347 / 20.0);
  double vb = pow(vh, 0.4996667741545416);
  double a0 = 1.0 + k / q + k * k;
  s->shelf = (Biquad){
      (vh + vb * k / q + k * k) / a0,
      2.0 * (k * k - vh) / a0,
      (vh - vb * k / q + k * k) / a0,
      2.0 * (k * k - 1.0) / a0,
      (1.0 - k / q + k * k) / a0};

  k = tan(pi * 38.13547087602444 / s->mp3.sampleRate);
  q = 0.5003270373238773;
  a0 = 1.0 + k / q + k * k;
  s->highpass = (Biquad){1.0, -2.0, 1.0, 2.0 * (k * k - 1.0) / a0,
                         (1.0 - k / q + k * k) / a0};
}

static inline double filter(const Biquad *c, FilterState *s, double in) {
  const double out = c->b0 * in + s->z1;
  s->z1 = c->b1 * in - c->a1 * out + s->z2;
  s->z2 = c->b2 * in - c->a2 * out;
  return out;
}

static inline double weighted_energy(Scan *s, unsigned int channel,
                                     float sample) {
  const double a = filter(&s->shelf, &s->shelf_state[channel], sample);
  const double b = filter(&s->highpass, &s->highpass_state[channel], a);
  return b * b;
}

void *shiki_loudness_open(const shiki_path_char *path) {
  if (!path) return NULL;
  Scan *s = (Scan *)calloc(1, sizeof(*s));
  if (!s) return NULL;
#ifdef _WIN32
  const int opened = drmp3_init_file_w(&s->mp3, path, NULL);
#else
  const int opened = drmp3_init_file(&s->mp3, path, NULL);
#endif
  if (!opened) {
    free(s);
    return NULL;
  }
  if (s->mp3.channels < 1 || s->mp3.channels > 2 ||
      s->mp3.sampleRate < 8000 || s->mp3.sampleRate > 48000 ||
      s->mp3.streamLength > 256ULL * 1024 * 1024) {
    shiki_loudness_close(s);
    return NULL;
  }
  init_filters(s);
  s->next_hop = (s->mp3.sampleRate + 5) / 10;
  s->lufs = NAN;
  return s;
}

static double gated_mean(const Scan *s, double threshold) {
  double sum = 0.0;
  uint32_t count = 0;
  for (uint32_t i = 0; i < s->count; ++i) {
    const float energy = s->blocks[i / blocks_per_chunk][i % blocks_per_chunk];
    if (energy > threshold) {
      sum += energy;
      ++count;
    }
  }
  return count ? sum / count : 0.0;
}

/* Reserve blocks on demand and avoid copying the accumulated energies when
 * the track crosses a chunk boundary. Both gating passes keep the same order. */
static int append_block(Scan *s, float energy) {
  if (s->count == max_blocks) return 0;
  const uint32_t chunk = s->count / blocks_per_chunk;
  const uint32_t offset = s->count % blocks_per_chunk;
  if (offset == 0) {
    const uint32_t left = max_blocks - s->count;
    const uint32_t size = left < blocks_per_chunk ? left : blocks_per_chunk;
    s->blocks[chunk] = (float *)malloc(size * sizeof(float));
    if (!s->blocks[chunk]) return 0;
  }
  s->blocks[chunk][offset] = energy;
  ++s->count;
  return 1;
}

int shiki_loudness_step(void *handle) {
  Scan *s = (Scan *)handle;
  if (!s) return -1;
  const uint64_t n = drmp3_read_pcm_frames_f32(&s->mp3, chunk_frames, s->pcm);
  const uint32_t rate = s->mp3.sampleRate;
  if (s->frames + n > rate * max_seconds) return -1;
  if (n == 0) {
    const double absolute_gate = pow(10.0, (-70.0 + 0.691) / 10.0);
    const double relative_gate = gated_mean(s, absolute_gate) * 0.1;
    const double mean = gated_mean(s, fmax(absolute_gate, relative_gate));
    if (mean <= 0.0 || !isfinite(mean)) return -1;
    s->lufs = -0.691 + 10.0 * log10(mean);
    return 1000;
  }
  const uint32_t channels = s->mp3.channels;
  for (uint32_t i = 0; i < n; ++i) {
    s->energy += weighted_energy(s, 0, s->pcm[i * channels]);
    if (channels == 2)
      s->energy += weighted_energy(s, 1, s->pcm[i * channels + 1]);
    if (++s->frames == s->next_hop) {
      if (!isfinite(s->energy)) return -1;
      s->parts[s->hops++ % 4] = s->energy;
      s->energy = 0;
      if (s->hops >= 4) {
        const double sum = s->parts[0] + s->parts[1] + s->parts[2] + s->parts[3];
        if (!append_block(s, (float)(sum / (rate * 0.4)))) return -1;
      }
      s->next_hop = ((s->hops + 1) * rate + 5) / 10;
    }
  }
  if (!s->mp3.streamLength) return 0;
  const uint64_t progress = s->mp3.streamCursor * 1000 / s->mp3.streamLength;
  return progress >= 1000 ? 999 : (int)progress;
}

double shiki_loudness_result(const void *handle) {
  return handle ? ((const Scan *)handle)->lufs : NAN;
}

void shiki_loudness_close(void *handle) {
  Scan *s = (Scan *)handle;
  if (s) {
    drmp3_uninit(&s->mp3);
    for (uint32_t i = 0; i < s->count; i += blocks_per_chunk) {
      free(s->blocks[i / blocks_per_chunk]);
    }
    free(s);
  }
}

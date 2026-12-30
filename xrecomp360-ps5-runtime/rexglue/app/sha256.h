// SPDX-License-Identifier: GPL-3.0-or-later
// SHA-256 (FIPS 180-4), with the processor's own instructions when it has them. Uses nothing from outside.
#pragma once
#include <cpuid.h>
#include <immintrin.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

static const uint32_t kSha256[64] __attribute__((aligned(16))) = {
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};

static inline uint32_t Sha256Turn(uint32_t x, int n) { return x >> n | x << (32 - n); }

static void Sha256Plain(uint32_t state[8], const uint8_t* data, size_t blocks) {
  for (; blocks; --blocks, data += 64) {
    uint32_t w[64], s[8];
    for (int i = 0; i < 16; ++i) w[i] = (uint32_t)data[4 * i] << 24 | (uint32_t)data[4 * i + 1] << 16 | (uint32_t)data[4 * i + 2] << 8 | data[4 * i + 3];
    for (int i = 16; i < 64; ++i) {
      const uint32_t a = w[i - 15], b = w[i - 2];
      w[i] = w[i - 16] + (Sha256Turn(a, 7) ^ Sha256Turn(a, 18) ^ a >> 3) + w[i - 7] + (Sha256Turn(b, 17) ^ Sha256Turn(b, 19) ^ b >> 10);
    }
    for (int i = 0; i < 8; ++i) s[i] = state[i];
    for (int i = 0; i < 64; ++i) {
      const uint32_t t1 = s[7] + (Sha256Turn(s[4], 6) ^ Sha256Turn(s[4], 11) ^ Sha256Turn(s[4], 25)) + ((s[4] & s[5]) ^ (~s[4] & s[6])) + kSha256[i] + w[i];
      const uint32_t t2 = (Sha256Turn(s[0], 2) ^ Sha256Turn(s[0], 13) ^ Sha256Turn(s[0], 22)) + ((s[0] & s[1]) ^ (s[0] & s[2]) ^ (s[1] & s[2]));
      s[7] = s[6], s[6] = s[5], s[5] = s[4], s[4] = s[3] + t1, s[3] = s[2], s[2] = s[1], s[1] = s[0], s[0] = t1 + t2;
    }
    for (int i = 0; i < 8; ++i) state[i] += s[i];
  }
}

__attribute__((target("sha,sse4.1"))) static void Sha256Fast(uint32_t state[8], const uint8_t* data, size_t blocks) {
  const __m128i order = _mm_set_epi64x(0x0c0d0e0f08090a0b, 0x0405060700010203);
  __m128i a = _mm_shuffle_epi32(_mm_loadu_si128((const __m128i*)state), 0xB1), b = _mm_shuffle_epi32(_mm_loadu_si128((const __m128i*)(state + 4)), 0x1B);
  __m128i abef = _mm_alignr_epi8(a, b, 8), cdgh = _mm_blend_epi16(b, a, 0xF0);
  for (; blocks; --blocks, data += 64) {
    const __m128i abef_before = abef, cdgh_before = cdgh;
    __m128i w[4];
    for (int i = 0; i < 4; ++i) w[i] = _mm_shuffle_epi8(_mm_loadu_si128((const __m128i*)(data + 16 * i)), order);
    for (int i = 0; i < 16; ++i) {
      if (i >= 4) {  // the next four words
        const __m128i sum = _mm_add_epi32(_mm_sha256msg1_epu32(w[i & 3], w[(i + 1) & 3]), _mm_alignr_epi8(w[(i + 3) & 3], w[(i + 2) & 3], 4));
        w[i & 3] = _mm_sha256msg2_epu32(sum, w[(i + 3) & 3]);
      }
      const __m128i words = _mm_add_epi32(w[i & 3], _mm_load_si128((const __m128i*)&kSha256[4 * i]));
      cdgh = _mm_sha256rnds2_epu32(cdgh, abef, words);
      abef = _mm_sha256rnds2_epu32(abef, cdgh, _mm_shuffle_epi32(words, 0x0E));
    }
    abef = _mm_add_epi32(abef, abef_before), cdgh = _mm_add_epi32(cdgh, cdgh_before);
  }
  a = _mm_shuffle_epi32(abef, 0x1B), b = _mm_shuffle_epi32(cdgh, 0xB1);
  _mm_storeu_si128((__m128i*)state, _mm_blend_epi16(a, b, 0xF0));
  _mm_storeu_si128((__m128i*)(state + 4), _mm_alignr_epi8(b, a, 8));
}

struct Sha256 {
  uint32_t state[8];
  uint64_t size;
  void (*run)(uint32_t[8], const uint8_t*, size_t);
};

/// The fast way is used only after it gave the same result as the plain one here.
static void Sha256Begin(struct Sha256* sha) {
  static const uint32_t kStart[8] = {0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19};
  uint32_t other[8];
  uint8_t sample[192];
  unsigned a, b, c, d;
  for (int i = 0; i < 8; ++i) sha->state[i] = other[i] = kStart[i];
  sha->size = 0, sha->run = Sha256Plain;
  if (!__get_cpuid_count(7, 0, &a, &b, &c, &d) || !(b >> 29 & 1)) return;
  for (int i = 0; i < 192; ++i) sample[i] = (uint8_t)(i * 37 + 11);
  Sha256Plain(other, sample, 3), Sha256Fast(sha->state, sample, 3);
  bool same = true;
  for (int i = 0; i < 8; ++i) same &= other[i] == sha->state[i], sha->state[i] = kStart[i];
  if (same) sha->run = Sha256Fast;
}

/// Every part but the last must be a multiple of 64 bytes.
static void Sha256Add(struct Sha256* sha, const uint8_t* data, size_t size) {
  sha->run(sha->state, data, size / 64);
  sha->size += size;
  if (size % 64 == 0) return;
  uint8_t last[128] = {0};
  const size_t rest = size % 64, whole = rest < 56 ? 64 : 128;
  for (size_t i = 0; i < rest; ++i) last[i] = data[size - rest + i];
  last[rest] = 0x80;
  for (int i = 0; i < 8; ++i) last[whole - 1 - (size_t)i] = (uint8_t)(sha->size * 8 >> (8 * i));
  sha->run(sha->state, last, whole / 64);
}

static void Sha256End(struct Sha256* sha, uint8_t result[32]) {
  if (sha->size % 64 == 0) {
    uint8_t last[64] = {0x80};
    for (int i = 0; i < 8; ++i) last[63 - i] = (uint8_t)(sha->size * 8 >> (8 * i));
    sha->run(sha->state, last, 1);
  }
  for (int i = 0; i < 32; ++i) result[i] = (uint8_t)(sha->state[i / 4] >> (24 - 8 * (i % 4)));
}

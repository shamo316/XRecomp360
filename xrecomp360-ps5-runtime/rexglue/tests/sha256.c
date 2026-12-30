// SPDX-License-Identifier: GPL-3.0-or-later
// Prints the SHA-256 of a file as app/sha256.h makes it: the plain way, and the fast way with the processor's three SHA instructions written out
// after Intel's description, because the test machine does not have them. usage: sha256 <file>
#include <immintrin.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
static uint32_t R(uint32_t x, int n) { return x >> n | x << (32 - n); }
typedef struct { uint32_t v[4]; } V;
static V From(__m128i m) { V v; memcpy(&v, &m, 16); return v; }
static __m128i To(V v) { __m128i m; memcpy(&m, &v, 16); return m; }
static __m128i Rounds(__m128i m1, __m128i m2, __m128i mk) {
  const V s1 = From(m1), s2 = From(m2), k = From(mk);
  uint32_t a = s2.v[3], b = s2.v[2], c = s1.v[3], d = s1.v[2], e = s2.v[1], f = s2.v[0], g = s1.v[1], h = s1.v[0];
  for (int i = 0; i < 2; ++i) {
    const uint32_t t = h + (R(e, 6) ^ R(e, 11) ^ R(e, 25)) + ((e & f) ^ (~e & g)) + k.v[i], u = (R(a, 2) ^ R(a, 13) ^ R(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
    h = g, g = f, f = e, e = d + t, d = c, c = b, b = a, a = t + u;
  }
  return To((V){{f, e, b, a}});
}
static uint32_t S0(uint32_t x) { return R(x, 7) ^ R(x, 18) ^ x >> 3; }
static uint32_t S1(uint32_t x) { return R(x, 17) ^ R(x, 19) ^ x >> 10; }
static __m128i Msg1(__m128i m1, __m128i m2) {
  const V a = From(m1), b = From(m2);
  return To((V){{a.v[0] + S0(a.v[1]), a.v[1] + S0(a.v[2]), a.v[2] + S0(a.v[3]), a.v[3] + S0(b.v[0])}});
}
static __m128i Msg2(__m128i m1, __m128i m2) {
  const V a = From(m1), b = From(m2);
  V r;
  r.v[0] = a.v[0] + S1(b.v[2]), r.v[1] = a.v[1] + S1(b.v[3]), r.v[2] = a.v[2] + S1(r.v[0]), r.v[3] = a.v[3] + S1(r.v[1]);
  return To(r);
}
#define _mm_sha256rnds2_epu32 Rounds
#define _mm_sha256msg1_epu32 Msg1
#define _mm_sha256msg2_epu32 Msg2
#include "../app/sha256.h"
int main(int count, char** arguments) {
  static uint8_t data[1 << 20];
  uint8_t sums[2][32];
  for (int way = 0; way < 2; ++way) {
    FILE* file = fopen(arguments[count - 1], "rb");
    if (!file) return 1;
    struct Sha256 sha;
    Sha256Begin(&sha);
    sha.run = way ? Sha256Fast : Sha256Plain;
    for (size_t got; (got = fread(data, 1, sizeof data, file)) != 0;) Sha256Add(&sha, data, got);
    Sha256End(&sha, sums[way]);
    fclose(file);
  }
  if (memcmp(sums[0], sums[1], 32) != 0) return printf("the two ways differ\n"), 1;
  for (int i = 0; i < 32; ++i) printf("%02x", sums[0][i]);
  printf("\n");
}

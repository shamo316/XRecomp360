// SPDX-License-Identifier: GPL-3.0-or-later
// The title gets the right number of blanks from screens of different rates, also when some come late.
#include <cstdio>

#include "gpu/xenos/host/screen_blanks.h"

int main() {
  int failed = 0;
  for (const double hz : {59.94, 60.0, 119.88, 60000.0 / 1001.0}) {
    rex::gpu::ScreenBlanks blanks;
    unsigned total = 0, uneven = 0;
    double last = 0;
    constexpr int kCount = 100000;
    for (int i = 1; i <= kCount; ++i) {
      const double now = i / hz + (i * 7919 % 100) * 2e-5;  // each call up to 2 ms late
      const unsigned count = blanks.Take((now - last) * rex::gpu::kScreenRateHz);
      last = now;
      total += count;
      if (hz < 100 && count != 1) ++uneven;
    }
    const double expected = hz < 100 ? kCount : kCount / 2.0;
    const bool good = uneven == 0 && total > expected * 0.998 && total < expected * 1.002;
    std::printf("%s: %.2f Hz, %u blanks of %.0f, %u uneven\n", good ? "passed" : "FAILED", hz, total, expected, uneven);
    failed += !good;
  }
  rex::gpu::ScreenBlanks blanks;
  const bool late = blanks.Take(1) == 1 && blanks.Take(3) == 3 && blanks.Take(100) == 4 && blanks.Take(1) == 1;
  std::printf("%s: late calls\n", late ? "passed" : "FAILED");
  return failed + !late;
}

// SPDX-License-Identifier: GPL-3.0-or-later
// Checks ../app/rumble.h with a made-up clock.
#include "../app/rumble.h"

#include <cstdio>
#include <cstdlib>

using namespace std::chrono_literals;

static void Check(bool good, const char* what) {
  if (good) return;
  std::fprintf(stderr, "FAILED: %s\n", what);
  std::exit(1);
}

int main() {
  for (int value = 0; value < 256; ++value) {
    Check(ScaleRumble(uint8_t(value), kGameRumble) == value, "4 is exactly what the game asks for");
    Check(ScaleRumble(uint8_t(value), 0) == 0, "0 is off");
    Check(ScaleRumble(uint8_t(value), 8) == std::min(value * 2, 255), "8 is double, up to the most there is");
    for (uint8_t strength = 1; strength <= 8; ++strength) {
      const int now = ScaleRumble(uint8_t(value), strength);
      Check((now == 0) == (value == 0), "no small value is lost, and nothing comes from nothing");
      Check(now >= ScaleRumble(uint8_t(value), strength - 1), "more is never weaker");
    }
  }
  Check(ScaleRumble(1, 1) == 1 && ScaleRumble(10, 1) == 3 && ScaleRumble(100, 3) == 75 && ScaleRumble(200, 5) == 250 && ScaleRumble(255, 5) == 255, "rounded");

  const Rumble::Clock::time_point start{100s};
  const auto is = [](console::Vibration speeds, int large, int small) { return speeds.large == large && speeds.small == small; };
  Rumble rumble;
  Check(is(rumble.At(8, start), 0, 0), "nothing at first");
  rumble.Game({80, 20});
  Check(is(rumble.At(4, start), 80, 20) && is(rumble.At(2, start), 40, 10) && is(rumble.At(8, start), 160, 40) && is(rumble.At(0, start), 0, 0), "a change counts at once, also when the game says nothing new");
  rumble.Try(start);
  Check(is(rumble.At(4, start + 299ms), 100, 100) && is(rumble.At(8, start + 299ms), 200, 200) && is(rumble.At(0, start + 1ms), 0, 0), "a sample in place of it, as strong as chosen");
  Check(is(rumble.At(4, start + 300ms), 80, 20), "which ends");
  rumble.Try(start + 1s), rumble.Game({0, 7});
  Check(is(rumble.At(4, start + 1100ms), 100, 100) && is(rumble.At(4, start + 1300ms), 0, 7), "then what the game asked for in the meantime");
  rumble.Try(start + 2s), rumble.StopTrying();
  Check(is(rumble.At(4, start + 2001ms), 0, 7), "closing the overlay ends it");
  std::puts("rumble: all good");
}

// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <algorithm>
#include <array>
#include <atomic>
#include <cstdint>

struct ScreenReport {
  std::atomic<unsigned> blanks;                 // that set the game's pace
  std::array<std::atomic<unsigned>, 5> stayed;  // pictures by the refreshes that they stayed on the screen: 1, 2, 3, 4, more
};
extern ScreenReport screen_report;

/// Call before ReXGlue starts.
void LetScreenSetPace();

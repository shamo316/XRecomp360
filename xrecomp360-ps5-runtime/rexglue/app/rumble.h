// SPDX-License-Identifier: GPL-3.0-or-later
// How strongly the pad's two motors follow the game. It has nothing to do with the triggers: their buzz goes by what the game asks for, whatever is chosen here.
#pragma once
#include <algorithm>
#include <chrono>
#include <cstdint>

#include "console.h"

inline constexpr uint8_t kGameRumble = 4;  // of 8. The motors get exactly what the game asks for

/// The game's value for a motor at a strength from 0 to 8. Only 0 turns off a motor that the game wants to run.
constexpr uint8_t ScaleRumble(uint8_t value, uint8_t strength) {
  return !value || !strength ? 0 : uint8_t(std::clamp((value * strength + 2) / 4, 1, 255));
}

class Rumble {
 public:
  using Clock = std::chrono::steady_clock;

  /// What the game asks for. It goes on until the game asks for something else.
  void Game(console::Vibration speeds) { game_ = speeds; }

  /// A short sample in place of the game's rumble, to feel how strong it is now.
  void Try(Clock::time_point now) { try_until_ = now + kSample; }
  void StopTrying() { try_until_ = {}; }

  /// What the motors should do at this moment.
  console::Vibration At(uint8_t strength, Clock::time_point now) const {
    const console::Vibration from = now < try_until_ ? console::Vibration{kMedium, kMedium} : game_;
    return {ScaleRumble(from.large, strength), ScaleRumble(from.small, strength)};
  }

 private:
  static constexpr std::chrono::milliseconds kSample{300};
  static constexpr uint8_t kMedium = 100;
  console::Vibration game_{};
  Clock::time_point try_until_{};
};

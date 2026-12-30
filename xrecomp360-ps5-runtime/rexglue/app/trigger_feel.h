// SPDX-License-Identifier: GPL-3.0-or-later
// How the triggers of the pad feel. An Xbox 360 game only knows two motors, so the feel is chosen here and the game never hears of it:
// L2 pushes back like a brake, R2 like a throttle, and a sudden jump of the motors is a short buzz in every trigger that is held.
#pragma once
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <optional>
#include <string_view>

#include "console.h"

/// How strong each effect is, 1 to 8. An effect with 0 does not exist, and with three of them nothing is ever sent to the pad.
struct TriggerStrengths {
  uint8_t brake = 0, throttle = 0, buzz = 0;
  bool Any() const { return brake || throttle || buzz; }
};

/// What stands behind "triggers=" in settings.txt: off, or pedals.B.T.Z with a digit from 0 to 8 for brake, throttle and buzz. Nothing if it is anything else.
inline std::optional<TriggerStrengths> ReadTriggers(std::string_view text) {
  if (text == "off") return TriggerStrengths{};
  constexpr std::string_view kStart = "pedals";
  if (text.size() != kStart.size() + 6 || !text.starts_with(kStart)) return std::nullopt;
  uint8_t numbers[3];
  for (int i = 0; i < 3; ++i) {
    const char dot = text[kStart.size() + 2 * i], digit = text[kStart.size() + 2 * i + 1];
    if (dot != '.' || digit < '0' || digit > '8') return std::nullopt;
    numbers[i] = uint8_t(digit - '0');
  }
  return TriggerStrengths{numbers[0], numbers[1], numbers[2]};
}

class TriggerFeel {
 public:
  using Clock = std::chrono::steady_clock;

  /// What the game sets its motors to, 0 to 255. A jump between two readings of the pad counts too.
  void Motors(uint8_t large, uint8_t small) {
    level_ = std::max(large, small);
    peak_ = std::max(peak_, level_);
  }

  /// The effects for this moment. `l2` and `r2` are how far the triggers are pressed, 0 to 255.
  console::TriggerEffects At(const TriggerStrengths& strengths, uint8_t l2, uint8_t r2, Clock::time_point now) {
    const float peak = peak_;
    peak_ = level_;
    console::TriggerEffects effects{};
    effects.triggers = console::kBothTriggers;
    if (!strengths.Any()) return effects;
    // An engine shakes the pad all the time, so only what stands out from the last two seconds counts.
    const float passed = started_ ? std::min(std::chrono::duration<float>(now - last_).count(), 1.0f) : 0;
    if (peak - usual_ >= kJump && now >= next_buzz_) {
      buzz_until_ = now + kBuzz;
      next_buzz_ = buzz_until_ + kRest;
    }
    usual_ += (level_ - usual_) * std::min(passed / 2.0f, 1.0f);
    last_ = now;
    started_ = true;
    const bool buzzes = strengths.buzz && now < buzz_until_;
    effects.effect[0] = buzzes && l2 >= kHeld ? Buzz(strengths.buzz) : Resistance(strengths.brake);
    effects.effect[1] = buzzes && r2 >= kHeld ? Buzz(strengths.buzz) : Resistance(strengths.throttle);
    return effects;
  }

 private:
  static constexpr float kJump = 90;
  static constexpr uint8_t kHeld = 40;
  static constexpr std::chrono::milliseconds kBuzz{150}, kRest{600};

  static console::TriggerEffect Resistance(uint8_t strength) {
    console::TriggerEffect effect{};
    if (!strength) return effect;  // the trigger is free
    effect.mode = console::kTriggerResists;
    effect.values[0] = 2;  // from this place of its way on, 0 to 9
    effect.values[1] = strength;
    return effect;
  }
  static console::TriggerEffect Buzz(uint8_t strength) {
    console::TriggerEffect effect{};
    effect.mode = console::kTriggerShakes;
    effect.values[0] = 0;   // from this place on
    effect.values[1] = strength;
    effect.values[2] = 30;  // times a second
    return effect;
  }

  uint8_t level_ = 0, peak_ = 0;
  float usual_ = 0;
  bool started_ = false;
  Clock::time_point last_{}, buzz_until_{}, next_buzz_{};
};

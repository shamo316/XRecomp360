// SPDX-License-Identifier: GPL-3.0-or-later
// How the triggers of the pad feel. An Xbox 360 game only knows two motors, so the feel is chosen here and the game never hears of it.
// There are two feels, and a sudden jump of the motors is a short buzz in every trigger that is held in both:
// Racing pedals: L2 pushes back like a brake, R2 like a throttle.
// Gun trigger: L2 pushes back lightly for aiming, R2 resists in the middle of its way and then gives way.
#pragma once
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <iterator>
#include <optional>
#include <string>
#include <string_view>

#include "console.h"

/// How strong each effect is, 1 to 8. An effect with 0 does not exist.
struct TriggerStrengths {
  uint8_t l2 = 0, r2 = 0, buzz = 0;
  bool operator==(const TriggerStrengths&) const = default;
};

enum class TriggerKind : uint8_t { kOff, kPedals, kGun };

/// What there is besides off, in the order of TriggerKind. Another feel gets a line here, its own effects in TriggerFeel, and nothing else.
struct TriggerFeelName {
  const char *word, *name, *l2, *r2;  // word stands in settings.txt and in the saved file
  TriggerStrengths first;             // what it begins with in the overlay
};
inline constexpr TriggerFeelName kTriggerFeels[] = {
    {"pedals", "Racing pedals", "Brake (L2)", "Throttle (R2)", {2, 1, 3}},
    {"gun", "Gun trigger", "Aim (L2)", "Trigger (R2)", {2, 4, 3}},
};
inline constexpr int kTriggerFeelCount = std::size(kTriggerFeels);

/// One feel with its strengths. Without any effect nothing is ever sent to the pad.
struct TriggerChoice {
  TriggerKind kind = TriggerKind::kOff;
  TriggerStrengths strengths;
  bool Any() const { return kind != TriggerKind::kOff && (strengths.l2 || strengths.r2 || strengths.buzz); }
  bool operator==(const TriggerChoice&) const = default;
};

/// What stands behind "triggers=" in settings.txt: off, or pedals.B.T.Z or gun.A.T.Z with a digit from 0 to 8 for L2, R2 and the buzz. Nothing if it is anything else.
inline std::optional<TriggerChoice> ReadTriggers(std::string_view text) {
  if (text == "off") return TriggerChoice{};
  for (int feel = 0; feel < kTriggerFeelCount; ++feel) {
    const std::string_view word = kTriggerFeels[feel].word;
    if (text.size() != word.size() + 6 || !text.starts_with(word)) continue;
    uint8_t numbers[3];
    for (int i = 0; i < 3; ++i) {
      const char dot = text[word.size() + 2 * i], digit = text[word.size() + 2 * i + 1];
      if (dot != '.' || digit < '0' || digit > '8') return std::nullopt;
      numbers[i] = uint8_t(digit - '0');
    }
    return TriggerChoice{TriggerKind(feel + 1), {numbers[0], numbers[1], numbers[2]}};
  }
  return std::nullopt;
}

inline std::string WriteTriggers(const TriggerChoice& choice) {
  if (choice.kind == TriggerKind::kOff) return "off";
  std::string text = kTriggerFeels[int(choice.kind) - 1].word;
  for (const uint8_t number : {choice.strengths.l2, choice.strengths.r2, choice.strengths.buzz}) text += '.', text += char('0' + number);
  return text;
}

class TriggerFeel {
 public:
  using Clock = std::chrono::steady_clock;

  /// What the game sets its motors to, 0 to 255. A jump between two readings of the pad counts too.
  void Motors(uint8_t large, uint8_t small) {
    level_ = std::max(large, small);
    peak_ = std::max(peak_, level_);
  }

  /// One buzz in both triggers, held or not, to try how strong it is.
  void Try(Clock::time_point now) { try_until_ = now + kBuzz; }

  /// The effects for this moment. `l2` and `r2` are how far the triggers are pressed, 0 to 255.
  console::TriggerEffects At(const TriggerChoice& choice, uint8_t l2, uint8_t r2, Clock::time_point now) {
    const float peak = peak_;
    peak_ = level_;
    console::TriggerEffects effects{};
    effects.triggers = console::kBothTriggers;
    if (!choice.Any()) return effects;
    const TriggerStrengths& strengths = choice.strengths;
    // An engine shakes the pad all the time, so only what stands out from the last two seconds counts.
    const float passed = started_ ? std::min(std::chrono::duration<float>(now - last_).count(), 1.0f) : 0;
    if (peak - usual_ >= kJump && now >= next_buzz_) {
      buzz_until_ = now + kBuzz;
      next_buzz_ = buzz_until_ + kRest;
    }
    usual_ += (level_ - usual_) * std::min(passed / 2.0f, 1.0f);
    last_ = now;
    started_ = true;
    const bool buzzes = strengths.buzz && now < buzz_until_, tries = strengths.buzz && now < try_until_;
    effects.effect[0] = tries || (buzzes && l2 >= kHeld) ? Buzz(strengths.buzz) : Resistance(strengths.l2);
    effects.effect[1] = tries || (buzzes && r2 >= kHeld) ? Buzz(strengths.buzz) : choice.kind == TriggerKind::kGun ? Weapon(strengths.r2) : Resistance(strengths.r2);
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
  static console::TriggerEffect Weapon(uint8_t strength) {
    console::TriggerEffect effect{};
    if (!strength) return effect;
    effect.mode = console::kTriggerGivesWay;
    effect.values[0] = 4;  // from this place of its way
    effect.values[1] = 6;  // to this one
    effect.values[2] = strength;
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
  Clock::time_point last_{}, buzz_until_{}, next_buzz_{}, try_until_{};
};

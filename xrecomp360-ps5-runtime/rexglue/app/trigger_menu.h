// SPDX-License-Identifier: GPL-3.0-or-later
// The overlay in which the feel of the triggers and the strength of the rumble are changed while a game runs. L1, R1 and the pressed touch pad together open and close it.
// Here is what the buttons do. console_drivers.cpp gives it every reading of a pad, trigger_overlay.cpp draws it, and saved_triggers.h keeps what was chosen.
//
// It has a second page for the picture, see picture_choice.h. L1 and R1 go from one to the other.
//
// While it is open the game sees a pad with nothing pressed, and also after that until every button is up. Otherwise the last press would reach it.
#pragma once
#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <utility>

#include "picture_choice.h"
#include "rumble.h"
#include "trigger_feel.h"

/// Which feel is on, and the strengths of each one, so that changing the feel does not forget those of the other.
struct TriggerSetting {
  TriggerKind kind = TriggerKind::kOff;
  std::array<TriggerStrengths, kTriggerFeelCount> strengths = [] {
    std::array<TriggerStrengths, kTriggerFeelCount> first;
    for (int i = 0; i < kTriggerFeelCount; ++i) first[i] = kTriggerFeels[i].first;
    return first;
  }();

  TriggerSetting() = default;
  explicit TriggerSetting(const TriggerChoice& choice) : kind(choice.kind) {
    if (kind != TriggerKind::kOff) Strengths() = choice.strengths;
  }
  TriggerStrengths& Strengths() { return strengths[int(kind) - 1]; }  // not when it is off
  TriggerChoice Now() const { return kind == TriggerKind::kOff ? TriggerChoice{} : TriggerChoice{kind, strengths[int(kind) - 1]}; }
  bool operator==(const TriggerSetting&) const = default;
};

/// The top line of the overlay. made_with is APP_VERSION, which each program has of the app that made it, so in an update it is that of the update.
inline std::string OverlayTitle(std::string_view made_with) {
  return made_with.empty() || made_with == "unknown" ? "XRecomp360" : "XRecomp360 v" + std::string(made_with);
}

class TriggerMenu {
 public:
  using Clock = std::chrono::steady_clock;
  static constexpr uint32_t kL1 = 0x400, kR1 = 0x800, kTouchPad = 0x100000, kCircle = 0x2000, kCross = 0x4000, kUp = 0x10, kRight = 0x20, kDown = 0x40, kLeft = 0x80;
  static constexpr uint32_t kCombo = kL1 | kR1 | kTouchPad;
  static constexpr uint32_t kEveryButton = 0x10FFFE;  // the other bits are not known to be buttons
  static constexpr uint8_t kPressed = 30;             // from here on a trigger counts as pressed, as in the Xbox 360's own library
  static constexpr int kRows = 5, kRumbleRow = kRows - 1, kPads = 4, kPictureRows = int(kPictureRowsAll.size());
  static constexpr std::chrono::milliseconds kFirstWait{400}, kNextWait{120};
  static constexpr std::chrono::milliseconds kTouchWait{120}, kTouchTap{70};

  struct Answer {
    bool hidden = false;  // the game gets a pad with nothing pressed
    bool try_buzz = false;
    bool try_rumble = false;
    bool touch = false;  // whether the game may see the touch pad as pressed, which is Back for it
  };

  void Set(const TriggerSetting& setting) {
    std::lock_guard guard(mutex_);
    setting_ = setting;
  }
  void SetRumble(uint8_t strength) {
    std::lock_guard guard(mutex_);
    rumble_ = strength;
  }
  TriggerChoice Now() const {
    std::lock_guard guard(mutex_);
    return setting_.Now();
  }
  void SetPicture(const PictureChoice& picture) {
    std::lock_guard guard(mutex_);
    picture_ = picture;
  }
  /// 0 to 8, the same for every feel of the triggers and without one.
  uint8_t Rumble() const {
    std::lock_guard guard(mutex_);
    return rumble_;
  }

  /// One reading of a pad. Only the pad that opened the overlay is used in it, and the game goes on seeing the others.
  Answer Read(int pad, uint32_t buttons, uint8_t l2, uint8_t r2, Clock::time_point now) {
    buttons &= kEveryButton;
    Pad& one = pads_[pad];
    const uint32_t pressed = buttons & ~one.buttons;
    one.buttons = buttons;
    if (!(buttons & kCombo)) one.may_open = true;
    const bool combo = one.may_open && (buttons & kCombo) == kCombo;
    if (combo) one.may_open = false;
    if (owner_ != pad) {
      if (combo && owner_ < 0) {
        Open(pad);
        return {.hidden = true};
      }
      if (one.waits && !buttons && l2 < kPressed && r2 < kPressed) one.waits = false;
      if (one.waits) return {.hidden = true};
      return {.touch = Touch(one, buttons & kTouchPad, now)};
    }
    Answer answer{.hidden = true};
    if (combo || pressed & kCircle) Close();
    else Move(buttons, pressed, now, answer);
    return answer;
  }

  /// The system's own menu has the pad, or the pad is gone. What was held does not go on.
  void Pause() {
    direction_ = 0;
    for (Pad& one : pads_) one.touch = Pad::Touch::kUp;
  }
  void Gone(int pad) {
    if (owner_ == pad) Close();
    pads_[pad] = {};
  }

  // ---- For the threads that draw and save

  struct View {
    int row;
    TriggerSetting setting;
    uint8_t rumble;
    bool on_picture = false;  // the second page
    PictureChoice picture{};
  };
  bool is_open() const { return open_.load(std::memory_order_relaxed); }
  std::optional<View> Look() const {
    std::lock_guard guard(mutex_);
    if (!open_) return std::nullopt;
    return View{row_, setting_, rumble_, on_picture_, picture_};
  }
  /// How often it was opened and closed, and what is chosen now.
  struct News {
    unsigned opened = 0, closed = 0;
    TriggerSetting setting;
    uint8_t rumble = kGameRumble;
    PictureChoice picture{};
  };
  News Ask() const {
    std::lock_guard guard(mutex_);
    return {opened_, closed_, setting_, rumble_, picture_};
  }

 private:
  struct Pad {
    uint32_t buttons = 0;
    bool may_open = true;  // the three buttons were all up since the last time
    bool waits = false;    // until everything is up
    enum class Touch { kUp, kNew, kPassed, kTap } touch = Touch::kUp;
    Clock::time_point touch_since{};
  };

  /// Nobody presses the three buttons at exactly the same time. If the touch pad comes first, the game would get Back and could open a menu just before
  /// the overlay. So a press waits a moment for the other two. A shorter one reaches the game when it ends, for long enough to be seen.
  static bool Touch(Pad& one, bool down, Clock::time_point now) {
    using State = Pad::Touch;
    const auto to = [&](State state) { one.touch = state, one.touch_since = now; };
    if (one.touch == State::kTap && now - one.touch_since >= kTouchTap) to(State::kUp);
    if (one.touch == State::kUp && down) to(State::kNew);
    if (one.touch == State::kNew && !down) to(State::kTap);
    if (one.touch == State::kNew && now - one.touch_since >= kTouchWait) to(State::kPassed);
    if (one.touch == State::kPassed && !down) to(State::kUp);
    return one.touch == State::kPassed || one.touch == State::kTap;
  }

  void Open(int pad) {
    std::lock_guard guard(mutex_);
    owner_ = pad;
    pads_[pad].waits = true;
    pads_[pad].touch = Pad::Touch::kUp;
    direction_ = 0;
    row_ = 0;
    ++opened_;
    open_ = true;
  }
  void Close() {
    std::lock_guard guard(mutex_);
    owner_ = -1;
    ++closed_;
    open_ = false;
  }

  /// Says in answer if the strength of the buzz or of the rumble changed.
  void Move(uint32_t buttons, uint32_t pressed, Clock::time_point now, Answer& answer) {
    // The one that is still held from opening it is not news.
    if (pressed & (kL1 | kR1)) {
      std::lock_guard guard(mutex_);
      const bool picture = pressed & kR1;
      if (picture != std::exchange(on_picture_, picture)) row_ = 0, direction_ = 0;
      return;
    }
    if (on_picture_ && pressed & kCross) {
      std::lock_guard guard(mutex_);
      picture_.Next(size_t(row_));
      return;
    }
    constexpr uint32_t kDirections[] = {kUp, kDown, kLeft, kRight};
    uint32_t go = 0;
    for (const uint32_t direction : kDirections) {
      if (pressed & direction) go = direction;
    }
    if (go) {
      direction_ = go;
      next_ = now + kFirstWait;
    } else if (direction_ && !(buttons & direction_)) {
      direction_ = 0;
    } else if (direction_ && now >= next_) {
      // The feel, and what is chosen for the picture, do not run through while the button is held.
      if (on_picture_ ? direction_ == kUp || direction_ == kDown : row_ != 0 || direction_ == kDown) go = direction_;
      next_ = now + kNextWait;
    }
    if (!go) return;
    std::lock_guard guard(mutex_);
    const int step = go == kDown || go == kRight ? 1 : -1;
    if (on_picture_) {
      if (go == kUp || go == kDown) row_ = std::clamp(row_ + step, 0, kPictureRows - 1);
      else picture_.Step(size_t(row_), step);
      return;
    }
    if (go == kUp || go == kDown) {
      // While the triggers are off there is nothing to change in their rows.
      row_ = setting_.kind == TriggerKind::kOff ? (step > 0 ? kRumbleRow : 0) : std::clamp(row_ + step, 0, kRows - 1);
      return;
    }
    if (row_ == 0) {
      setting_.kind = TriggerKind(std::clamp(int(setting_.kind) + step, 0, kTriggerFeelCount));
      return;
    }
    const auto change = [&](uint8_t& strength) { return std::exchange(strength, uint8_t(std::clamp(strength + step, 0, 8))) != strength; };
    if (row_ == kRumbleRow) {
      answer.try_rumble = change(rumble_);
      return;
    }
    TriggerStrengths& strengths = setting_.Strengths();
    const bool changed = change(row_ == 1 ? strengths.l2 : row_ == 2 ? strengths.r2 : strengths.buzz);
    answer.try_buzz = row_ == 3 && changed;
  }

  // Only the thread that reads the pads uses these. ReXGlue makes one such call at a time.
  std::array<Pad, kPads> pads_;
  int owner_ = -1;
  uint32_t direction_ = 0;
  Clock::time_point next_{};

  mutable std::mutex mutex_;  // for what the other threads look at
  TriggerSetting setting_;
  uint8_t rumble_ = kGameRumble;
  PictureChoice picture_;
  bool on_picture_ = false;  // stays for the next time
  int row_ = 0;
  unsigned opened_ = 0, closed_ = 0;
  std::atomic<bool> open_ = false;
};

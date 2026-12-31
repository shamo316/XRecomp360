// SPDX-License-Identifier: GPL-3.0-or-later
// Decides how many pictures frame generation makes between two of the game, and when it leaves one out. The rate of the game is found by Crux2's Pacer.
//
// The console shows each picture that it gets for at least one refresh, one after the other. So a game with 30 pictures a second gets one made picture
// before each of its own, and the screen takes both by itself in even steps. What is left to do here is to never let them pile up: each one that waits is
// one more refresh between a button and the picture.
#pragma once
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <mutex>
#include <utility>
#include <vector>

#include "ps5_framegen_pacer.h"

/// Counts the refreshes of the screen. One thread says when there was one, another asks.
class RefreshClock {
 public:
  using Clock = std::chrono::steady_clock;
  static constexpr std::chrono::nanoseconds kRefresh{16683333};  // 59.94 a second

  void Tick(Clock::time_point now = Clock::now()) {
    std::lock_guard guard(mutex_);
    count_ = std::max(count_ + 1, last_told_);  // never back
    last_ = now;
  }
  /// The number of the refresh that is on the screen at that time. Without news it goes on by itself.
  int64_t At(Clock::time_point now) {
    std::lock_guard guard(mutex_);
    if (last_ == Clock::time_point{}) last_ = now;
    return last_told_ = std::max(last_told_, count_ + std::max<int64_t>(0, (now - last_) / kRefresh));
  }

 private:
  std::mutex mutex_;
  int64_t count_ = 0, last_told_ = 0;
  Clock::time_point last_{};
};

class FramePace {
 public:
  using Clock = std::chrono::steady_clock;
  static constexpr int kLookBack = 120;  // pictures, 4 seconds of a game with 30 a second

  /// Call it for each new picture of the game. finished is when the game had it ready, and refresh the number of the refresh now.
  /// Returns the times of the pictures to make, between the game's last one (0) and the new one (1). The new one itself is shown after them.
  std::vector<float> Next(Clock::time_point finished, int64_t refresh, bool can_make) {
    using Pacer = PS5FrameGen::Pacer;
    const bool first = last_ == Clock::time_point{};
    const auto between = finished - std::exchange(last_, finished);
    const int64_t refreshes = first ? 1000 : std::clamp<int64_t>((between + RefreshClock::kRefresh / 2) / RefreshClock::kRefresh, 1, 1000);
    for (int64_t i = 1; i < std::min<int64_t>(refreshes, Pacer::LONGEST + 2); ++i) pacer_.Vsync(false);
    pacer_.Vsync(true);
    int make = can_make && refreshes <= Pacer::LONGEST ? int(pacer_.period) - 1 : 0;
    // How many refreshes later than possible the next picture comes to the screen, because others are still to be shown.
    const int64_t late = std::max<int64_t>(free_from_ - (refresh + 1), 0);
    least_late_ = seen_++ ? std::min(least_late_, late) : late;
    int leave_out = 0;
    // One that waits evens out a picture that comes a little late. If one always waits, it is only a delay.
    if (late >= 2) leave_out = int(std::min<int64_t>(late - 1, make));
    else if (seen_ >= kLookBack) leave_out = std::min(int(least_late_), make), seen_ = 0;
    if (leave_out) seen_ = 0;
    make -= leave_out;
    left_out += unsigned(leave_out);
    free_from_ = refresh + 1 + late + make + 1;
    std::vector<float> times;
    for (int i = 1; i <= make; ++i) times.push_back(float(i) / float(make + 1));
    return times;
  }
  void Reset() { *this = {}; }
  /// Whether the game's pictures come evenly and more than one refresh apart.
  bool Makes() const { return pacer_.period > 1; }

  unsigned left_out = 0;

 private:
  PS5FrameGen::Pacer pacer_;
  Clock::time_point last_{};
  int64_t free_from_ = 0, least_late_ = 0;
  int seen_ = 0;
};

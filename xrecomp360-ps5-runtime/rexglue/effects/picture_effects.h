// SPDX-License-Identifier: GPL-3.0-or-later
// Works on each finished picture of the game before it is enlarged for the screen: SMAA smooths its edges, and frame generation shows pictures between two
// of the game. Both can be turned on and off while the game runs. What is from others is in NOTICE.txt.
#pragma once
#include <array>
#include <atomic>
#include <cstdint>
#include <functional>
#include <string>

#include "frame_pace.h"

/// How the pictures between two of the game are made.
enum class FrameMethod : uint8_t {
  kOff,
  kBlend,  // the two are only mixed, nothing moves
  kCrux2,  // Crux2's own motion search
  kFlow,  // the optical flow of FSR 3, and Crux2 makes the picture from it
  kMihawkGen,  // a small neural network
};
inline constexpr size_t kFrameMethods = 5;
inline constexpr const char* kFrameMethodNames[kFrameMethods] = {"Off", "Mihawk blend", "Crux2", "FSR 3 optical flow", "MihawkGen"};

struct EffectSwitches {
  std::atomic<bool> smaa = false;
  std::atomic<FrameMethod> frame_generation = FrameMethod::kOff;
};
inline EffectSwitches effect_switches;

/// Counted since the start, except for what is set back to 0 by the one who reads it.
struct EffectReport {
  std::atomic<unsigned> game = 0;  // pictures of the game, also those that nobody saw
  std::atomic<unsigned> shown = 0;  // pictures on the screen that differ from the one before
  std::atomic<unsigned> made = 0, left_out = 0;  // by frame generation
  std::atomic<unsigned> graphics_us = 0, longest_us = 0, measured = 0;  // time of the graphics processor for a picture on the screen
  std::atomic<bool> smaa_works = true;
  std::array<std::atomic<bool>, kFrameMethods> works{true, true, true, true, true};
};
inline EffectReport effect_report;
inline RefreshClock refresh_clock;

/// From now on ReXGlue gives every picture to the effects. Call it before the game starts. report gets a line for the log now and then.
void StartPictureEffects(std::function<void(const std::string&)> report);

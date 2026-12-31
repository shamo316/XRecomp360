// SPDX-License-Identifier: GPL-3.0-or-later
// What the sound and pad drivers of console_drivers.cpp have seen, for the test's report.
#pragma once
#include <atomic>
#include <cstdint>

#include "trigger_menu.h"

struct ConsoleReport {
  std::atomic<unsigned> blocks, left_only, right_only, both;  // of 256 samples that the console accepted, the last three with sound in them
  std::atomic<uint32_t> buttons;                              // the console's own bits of every button that was pressed
  std::atomic<unsigned> readings, bad_readings;
  std::atomic<int> low[4] = {255, 255, 255, 255}, high[4];    // left x and y, right x and y
  std::atomic<int> trigger[2];                                // the hardest press of L2 and R2
  std::atomic<unsigned> vibrations, bad_vibrations;           // how often the motors were set to another speed
  std::atomic<unsigned> trigger_effects, bad_trigger_effects, buzzes;  // how often the triggers got another feel, and how often that was a buzz
};
extern ConsoleReport console_report;
/// How L2 and R2 push back, how strong the rumble is, and the overlay that changes both. At first the triggers are off and the rumble is the game's own. Set it before the game starts.
extern TriggerMenu trigger_menu;

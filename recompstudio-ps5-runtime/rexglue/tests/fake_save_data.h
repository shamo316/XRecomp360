// SPDX-License-Identifier: GPL-3.0-or-later
// Settings of fake_save_data.cpp for save_copies.cpp and of the pretended folder there.
#pragma once
#include <atomic>
#include <cstdint>
#include <string>

namespace fake {
inline std::string folder = "/tmp/recompforge-save-data";  // stands for the console's storage
inline std::atomic<int> calls = 0;                         // counts all calls
inline int die_at = 0;                                     // the program ends at this call, as when the console loses power
inline int refuse_from = 0, refuse_to = 0;                 // these calls fail
inline std::atomic<int> console_calls = 0;                 // without the steps in the folder
inline std::atomic<int> hang_at = 0;                              // this one of them never returns
inline uint32_t refuse_mount = 0;                          // every mount fails with this error
inline bool full = false;                                 // the console has no room for saves
inline bool only_plain_writes = false;                     // a console that knows no transactions

/// Counts a step and answers whether it fails.
bool Refused();
/// The app is started again. What was open is not any more.
void Restart();
}  // namespace fake

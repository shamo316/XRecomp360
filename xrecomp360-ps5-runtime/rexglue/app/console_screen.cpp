// SPDX-License-Identifier: GPL-3.0-or-later
// The screen sets the game's pace: ReXGlue gets the console's own vertical blanks instead of a timer. Also counts how long each picture stayed
// on the screen. On Linux a timer with the same rate stands in for the screen.
#include "console_screen.h"

#include <chrono>
#include <thread>

#include "effects/picture_effects.h"
#include "gpu/xenos/host/screen_blanks.h"

ScreenReport screen_report;

#ifdef __PROSPERO__
extern "C" int sceVideoOutWaitVblank(int32_t handle);
extern "C" int sceVideoOutGetFlipStatus(int32_t handle, uint64_t status[16]);
extern "C" int __real_sceVideoOutOpen(int32_t user, int32_t bus, int32_t index, const void* parameter);
static std::atomic<int> screen = -1;

/// The driver opens the screen. ../build.sh links its call to this function.
extern "C" int __wrap_sceVideoOutOpen(int32_t user, int32_t bus, int32_t index, const void* parameter) {
  const int handle = __real_sceVideoOutOpen(user, bus, index, parameter);
  if (handle >= 0) screen = handle;
  return handle;
}

/// Called after every blank by one thread.
static void CountShown(int handle) {
  static int64_t last = 0;
  static size_t refreshes = 0;
  uint64_t status[16] = {};
  if (sceVideoOutGetFlipStatus(handle, status) != 0) return;
  const auto shown = static_cast<int64_t>(status[3]);  // the number that the driver gave to the picture on the screen
  ++refreshes;
  if (shown == last) return;
  if (last > 0) ++screen_report.stayed[std::min(refreshes, screen_report.stayed.size()) - 1];
  last = shown;
  refreshes = 0;
}
#endif

static bool WaitForBlank() {
  using Clock = std::chrono::steady_clock;
#ifdef __PROSPERO__
  static int too_fast = 0;
  const int handle = screen;
  if (handle < 0 || too_fast >= 50) return false;
  const auto from = Clock::now();
  if (sceVideoOutWaitVblank(handle) != 0) return false;
  // A wait that does not wait would let the game run away. Then ReXGlue's timer is used again.
  too_fast = Clock::now() - from < std::chrono::microseconds(500) ? too_fast + 1 : 0;
  CountShown(handle);
#else
  static auto next = Clock::now();
  next += std::chrono::nanoseconds(16683333);
  if (next < Clock::now()) next = Clock::now();
  std::this_thread::sleep_until(next);
#endif
  ++screen_report.blanks;
  refresh_clock.Tick();
  return true;
}

void LetScreenSetPace() { rex::gpu::wait_for_screen_blank = WaitForBlank; }

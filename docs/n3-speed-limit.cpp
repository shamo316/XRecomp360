// N3: Ninety-Nine Nights (4D5307DB, 0.0.0.3): keeps the game at its own speed. Put this below the first include in src/<project>_hooks.cpp.
// The game moves forward one fixed step per pass of its main loop, so more than 30 passes a second would make it run too fast.
#include <chrono>
#include <thread>

#include <rex/ppc/hook.h>

REX_EXTERN(__imp__sub_8223FE70);
REX_HOOK_RAW(sub_8223FE70) {  // the body of the loop in sub_8223D770
  using Clock = std::chrono::steady_clock;
  static Clock::time_point next = Clock::now();
  constexpr auto step = std::chrono::microseconds(33'333);
  next += step;
  const auto now = Clock::now();
  if (next + step < now) next = now;  // a slow picture is not caught up
  std::this_thread::sleep_until(next);
  __imp__sub_8223FE70(ctx, base);
}

// SPDX-License-Identifier: GPL-3.0-or-later
// Checks ../app/trigger_feel.h with a made-up clock.
#include "../app/trigger_feel.h"

#include <cstdio>
#include <cstdlib>

using namespace std::chrono_literals;

constexpr TriggerChoice kPedals{TriggerKind::kPedals, {.l2 = 2, .r2 = 1, .buzz = 3}};  // what the test version began with

static void Check(bool good, const char* what) {
  if (good) return;
  std::fprintf(stderr, "FAILED: %s\n", what);
  std::exit(1);
}

int main() {
  const TriggerFeel::Clock::time_point start{100s};
  const auto shakes = [](const console::TriggerEffect& effect) { return effect.mode == console::kTriggerShakes; };
  const auto resists = [](const console::TriggerEffect& effect, int from, int strength) {
    return effect.mode == console::kTriggerResists && effect.values[0] == from && effect.values[1] == strength;
  };
  {
    TriggerFeel feel;
    const auto still = feel.At(kPedals, 0, 0, start);
    Check(still.triggers == 3 && resists(still.effect[0], 2, 2) && resists(still.effect[1], 2, 1), "a light brake and an even lighter throttle");
    const auto off = feel.At({}, 255, 255, start + 10ms);
    Check(off.triggers == 3 && !off.effect[0].mode && !off.effect[1].mode, "off frees both");
  }
  {
    TriggerFeel feel;
    feel.At(kPedals, 0, 255, start);
    feel.Motors(200, 0);
    feel.Motors(0, 0);  // over before the pad is read again
    auto effects = feel.At(kPedals, 0, 255, start + 16ms);
    Check(shakes(effects.effect[1]) && resists(effects.effect[0], 2, 2), "a hit is a buzz only in the trigger that is held");
    effects = feel.At(kPedals, 0, 255, start + 200ms);
    Check(resists(effects.effect[1], 2, 1), "the buzz ends");
    feel.Motors(255, 0);
    Check(!shakes(feel.At(kPedals, 0, 255, start + 400ms).effect[1]), "a rest between two of them");
  }
  {
    TriggerFeel feel;  // the engine: always the same shaking
    int buzzes = 0;
    bool before = false;
    for (int i = 0; i < 1200; ++i) {
      feel.Motors(120, 60);
      const bool now = shakes(feel.At(kPedals, 255, 255, start + i * 16ms).effect[0]);
      if (now && !before) ++buzzes;
      before = now;
    }
    Check(buzzes >= 1 && buzzes <= 2, "steady shaking stops being a buzz");
    feel.Motors(255, 60);
    Check(shakes(feel.At(kPedals, 255, 255, start + 1200 * 16ms).effect[0]), "a hit still stands out from it");
  }
  {
    // Each strength reaches its own effect, and 0 takes only that one away.
    const auto at = [&](TriggerStrengths strengths) {
      TriggerFeel feel;
      feel.At({TriggerKind::kPedals, strengths}, 255, 0, start);
      feel.Motors(255, 0);
      return feel.At({TriggerKind::kPedals, strengths}, 255, 0, start + 16ms);  // a hit while L2 is held
    };
    auto effects = at({8, 7, 6});
    Check(shakes(effects.effect[0]) && effects.effect[0].values[1] == 6 && resists(effects.effect[1], 2, 7), "every strength in its own place");
    effects = at({8, 7, 0});
    Check(resists(effects.effect[0], 2, 8) && resists(effects.effect[1], 2, 7), "no buzz");
    effects = at({0, 7, 0});
    Check(!effects.effect[0].mode && !effects.effect[0].values[0] && resists(effects.effect[1], 2, 7), "a free brake");
    effects = at({8, 0, 0});
    Check(resists(effects.effect[0], 2, 8) && !effects.effect[1].mode, "a free throttle");
    effects = at({0, 0, 6});
    Check(shakes(effects.effect[0]) && !effects.effect[1].mode, "only the buzz");
    effects = at({});
    Check(!effects.effect[0].mode && !effects.effect[1].mode, "nothing at all");
  }
  {
    const TriggerChoice gun{TriggerKind::kGun, {2, 4, 3}};
    TriggerFeel feel;
    auto effects = feel.At(gun, 0, 0, start);
    Check(resists(effects.effect[0], 2, 2), "aiming");
    Check(effects.effect[1].mode == console::kTriggerGivesWay && effects.effect[1].values[0] == 4 && effects.effect[1].values[1] == 6 && effects.effect[1].values[2] == 4, "a trigger that gives way");
    feel.Motors(255, 0);
    effects = feel.At(gun, 0, 255, start + 16ms);
    Check(resists(effects.effect[0], 2, 2) && shakes(effects.effect[1]), "a shot");
    effects = TriggerFeel().At({TriggerKind::kGun, {0, 0, 3}}, 255, 255, start);
    Check(!effects.effect[0].mode && !effects.effect[1].mode, "0 leaves out each one");
  }
  {
    TriggerFeel feel;
    feel.Try(start);
    auto effects = feel.At(kPedals, 0, 0, start + 1ms);
    Check(shakes(effects.effect[0]) && shakes(effects.effect[1]) && effects.effect[0].values[1] == 3, "a buzz to try, without holding anything");
    effects = feel.At(kPedals, 0, 0, start + 160ms);
    Check(resists(effects.effect[0], 2, 2) && resists(effects.effect[1], 2, 1), "which is short");
    feel.Try(start + 1s);
    Check(!shakes(feel.At({TriggerKind::kPedals, {2, 1, 0}}, 0, 0, start + 1s).effect[0]), "and not there with 0");
    feel.Try(start + 2s);
    Check(!feel.At({}, 0, 0, start + 2s).effect[0].mode, "nor when it is off");
  }
  {
    const auto reads = [](std::string_view text, int brake, int throttle, int buzz) {
      const auto read = ReadTriggers(text);
      return read && read->strengths.l2 == brake && read->strengths.r2 == throttle && read->strengths.buzz == buzz && WriteTriggers(*read) == text;
    };
    Check(reads("pedals.2.1.3", 2, 1, 3) && reads("pedals.8.0.8", 8, 0, 8) && reads("pedals.0.8.0", 0, 8, 0), "three numbers");
    Check(reads("off", 0, 0, 0) && reads("pedals.0.0.0", 0, 0, 0) && reads("gun.2.4.3", 2, 4, 3) && ReadTriggers("gun.2.4.3")->kind == TriggerKind::kGun && ReadTriggers("pedals.2.4.3")->kind == TriggerKind::kPedals && !ReadTriggers("off")->Any() && !ReadTriggers("pedals.0.0.0")->Any() && ReadTriggers("pedals.0.0.1")->Any(), "off");
    for (const char* bad : {"", "pedals", "pedals.", "pedals.2.1", "pedals.2.1.", "pedals.2.1.3.", "pedals.2.1.3.4", "pedals.9.1.3", "pedals.2.9.3", "pedals.2.1.9", "pedals.10.1.3", "pedals.02.1.3", "pedals.-1.1.3",
                            "pedals.2..3", "pedals.a.1.3", "pedals 2 1 3", "pedals,2,1,3", "pedals.2.1.3 ", " pedals.2.1.3", "Pedals.2.1.3", "OFF", "on", "off.2.1.3", "pedalsX2.1.3", "gun", "gun.2.4", "gun.2.4.9", "gun.2.4.3.1", "rifle.2.4.3"})
      Check(!ReadTriggers(bad), bad);
  }
  std::puts("trigger feel: all good");
}

// SPDX-License-Identifier: GPL-3.0-or-later
// Two lines for game.log about ReXGlue's graphics thread: whether it gets a processor core, and what it does for textures.
#pragma once
#include "gpu/xenos/host/picture_counts.h"
#include "gpu/xenos/host/texture_counts.h"
#include "gpu/xenos/host/thread_place.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <string>

class GraphicsLines {
 public:
  /// Since the last call. Call it before the counts of pictures are set back to 0, because it reads them too.
  std::string Place() {
    const auto& counts = rex::gpu::vulkan::picture_counts;
    auto& report = rex::gpu::thread_report;
    const auto now = std::chrono::steady_clock::now();
    const double all = std::chrono::duration<double>(now - before_).count();
    before_ = now;
    // The wait for results is mostly also one for the graphics processor, so only the longer of the two counts.
    const double known = (double(counts.computed_us) + counts.had_no_work_us + counts.waited_for_title_us + counts.waited_for_shaders_us +
                          std::max(counts.waited_us.load(), counts.waited_for_results_us.load())) / 1e6;
    std::string text = Text("Graphics thread's place: priority %d (answer %X), neither computed nor waited for anything known for %.1f of %.1f s", report.priority.load(),
                            unsigned(report.error.load()), std::max(all - known, 0.0), all);
    if (report.has_switches) text += Text(", pushed aside %u times, gave its core back %u times", report.pushed_aside.exchange(0), report.waits.exchange(0));
    std::string cores;
    for (size_t i = 0; i < report.cores.size(); ++i) {
      if (const unsigned n = report.cores[i].exchange(0)) cores += Text("%s%zu: %u", cores.empty() ? "" : ", ", i, n);
    }
    if (!cores.empty()) text += Text(", moved %u times, pictures on core ", report.moves.exchange(0)) + cores;
    return text;
  }

  std::string Textures() {
    auto& counts = rex::gpu::texture_counts;
    unsigned pictures = 0;
    for (const auto& n : rex::gpu::vulkan::picture_counts.times) pictures += n;
    pictures = std::max(pictures, 1u);
    const unsigned compared = counts.compared.exchange(0), spared = counts.spared.exchange(0), looks = counts.button_looks.exchange(0);
    return Text("Textures: per picture %.1f loaded with %.2f MB and %.1f passes. The game wrote next to %u, and %u of them were the same (compared for %.2f s). "
                "Told %u times to look at a page that is not watched, and spared %u times when something was drawn next to it. "
                "Search for buttons: %u times, %.2f s, longest %.0f ms",
                double(rex::gpu::vulkan::picture_counts.textures_loaded) / pictures, counts.loaded_bytes.exchange(0) / 1e6 / pictures, double(counts.passes.exchange(0)) / pictures,
                compared, spared, counts.compared_us.exchange(0) / 1e6, counts.told.exchange(0), counts.not_drawn.exchange(0), looks, counts.button_us.exchange(0) / 1e6, counts.longest_button_us.exchange(0) / 1e3);
  }

 private:
  template <typename... T>
  static std::string Text(const char* format, T... values) {
    char text[500];
    std::snprintf(text, sizeof text, format, values...);
    return text;
  }

  std::chrono::steady_clock::time_point before_ = std::chrono::steady_clock::now();
};

// SPDX-License-Identifier: GPL-3.0-or-later
// What the threads of the game and the graphics thread do, and what the search for buttons saw, as lines for game.log.
// A thread looks at them about 100 times a second and counts. The threads themselves only mark what they begin.
#pragma once
#include "gpu/xenos/host/picture_counts.h"
#include "gpu/xenos/pipeline/texture/button_icons.h"

#include <rex/kernel/thread_activity.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cstdio>
#include <string>
#include <thread>
#include <vector>

class WhatRuns {
 public:
  WhatRuns() : thread_([this] {
      unsigned uneven = 1;
      while (!ended_) {
        // Uneven, because an even step could always meet the same part of a picture.
        uneven = uneven * 1103515245 + 12345;
        std::this_thread::sleep_for(std::chrono::microseconds(7000 + (uneven >> 16) % 6000));
        Look();
      }
    }) {}
  ~WhatRuns() { ended_ = true, thread_.join(); }

  /// Since the last call. Every line is shorter than Say's limit.
  std::vector<std::string> Lines(unsigned pictures) {
    std::vector<std::string> lines;
    if (std::string text = GraphicsLine(); !text.empty()) lines.push_back(std::move(text));
    const auto now = std::chrono::steady_clock::now();
    const double rate = pictures / std::max(std::chrono::duration<double>(now - before_).count(), 0.001);
    before_ = now;
    most_ = std::max(most_, rate);
    if (most_ > 0) lines.push_back(Text("Speed: %.1f pictures a second, the most so far %.1f. A game that counts pictures instead of time runs at %.0f %% of that speed", rate, most_, 100 * rate / most_));
    GameLines(lines);
    return lines;
  }

  /// What is missing in the pictures since the last call, and why. Empty when nothing is.
  static std::string MissingLine(unsigned pictures) {
    auto& counts = rex::gpu::vulkan::picture_counts;
    std::string text;
    const auto add = [&](std::atomic<unsigned>& count, const char* what) {
      const unsigned n = count.exchange(0);
      if (n) text += Text("%s%u %s", text.empty() ? "" : ", ", n, what);
      return n != 0;
    };
    add(counts.draws_not_ready, "draws without their shader");
    add(counts.draws_late, "draws that got their shader late");
    if (add(counts.draws_failed, "draws that failed")) text += Text(" (the last at %s)", counts.draw_failed_at.load());
    add(counts.copies_failed, "parts of pictures not copied");
    if (add(counts.textures_failed, "textures that failed")) {
      const auto t = counts.GetFailedTexture();
      text += Text(" (the last %s: %ux%ux%u %s at %08X)", t.step, t.width, t.height, t.depth, t.format, t.address);
    }
    return text.empty() ? text : Text("Missing in %u pictures: ", pictures) + text;
  }

  /// What the game leaves out itself, because of what it was told. Empty when it asks for nothing.
  static std::string VisibleLine(unsigned pictures) {
    auto& counts = rex::gpu::vulkan::picture_counts;
    const unsigned tests = counts.visibility_tests.exchange(0), nothing = counts.nothing_visible.exchange(0);
    const unsigned extents = counts.extents_asked.exchange(0), out = counts.draws_out_of_tile.exchange(0);
    if (!tests && !extents && !out) return {};
    const double all = std::max(pictures, 1u);
    // Measured answers let the game leave draws out. The graphics thread waits for them once per picture.
    const unsigned measured = counts.extents_measured.exchange(0), late = counts.extents_late.exchange(0), waited_us = counts.waited_for_extents_us.exchange(0);
    return Text("Visible: per picture %.1f tests, %.1f of them saw nothing. The game asked %.1f times where something is, and left %.0f draws out of parts of the picture. %.1f answers were measured, waited %.2f s for them, %u times too long", tests / all, nothing / all, extents / all, out / all,
                measured / all, waited_us / 1e6, late);
  }

  /// For a crash: the graphics thread's step, and the place of each thread. It takes no lock and no memory. The names of the threads are left
  /// out, because the game gives them and they can be anything.
  static void SayNow(void (*write)(const char* text, int length)) {
    char text[400];
    const auto end = [&](int size) { write(text, std::min<int>(size, sizeof text - 1)); };
    const size_t step = size_t(rex::gpu::vulkan::graphics_step.load(std::memory_order_relaxed));
    end(std::snprintf(text, sizeof text, "The graphics thread was at: %s\n", step < kSteps ? kStepNames[step] : "?"));
    // The thread that crashed first, because reading the others can fail.
    for (const bool caller : {true, false}) {
      for (size_t i = 0; i < rex::kernel::ThreadActivity::kMostThreads; ++i) {
        rex::kernel::ThreadNow now;
        if (!rex::kernel::thread_activity.GetNow(i, now) || now.is_caller != caller) continue;
        if (!caller && !now.start) continue;  // a thread of ReXGlue, which only marks what the log counts
        const size_t doing = size_t(now.doing);
        // The first call is a register of the thread and can hold anything. A game's code lies in this range.
        const auto is_code = [](unsigned address) { return address >= 0x82000000 && address < 0xA0000000 && !(address & 3); };
        int size = std::snprintf(text, sizeof text, "%s %u from %08X: %s", caller ? "Crashed in thread" : "  thread", now.id, is_code(now.start) ? now.start : 0, doing < kDoings ? kDoingNames[doing] : "?");
        for (size_t n = 0; n < now.calls.size() && now.calls[n] && size < 380; ++n) {
          size += std::snprintf(text + size, sizeof text - size_t(size), is_code(now.calls[n]) ? "%s%08X" : "%s?", n ? "<" : " in ", now.calls[n]);
        }
        if (size < 399) size += std::snprintf(text + size, sizeof text - size_t(size), "\n");
        end(size);
      }
    }
  }

  /// Empty when nothing new was seen since the last call.
  std::string ButtonLine() {
    rex::gpu::ButtonSearch s;
    {
      std::lock_guard lock(rex::gpu::button_search.mutex);
      s = rex::gpu::button_search.search;
    }
    std::string text = Text("PS5 buttons: %u changed. Looked at %u small pictures and %u larger ones, %u more have no clear parts", s.changed, s.small, s.sheets, s.full_sheets);
    if (s.miss.letter) text += Text(". Most like a button and not taken: %c in %ux%u with %.2f of 0.79", s.miss.letter, s.miss.width, s.miss.height, s.miss.score);
    if (!s.waiting.letters.empty()) text += Text(". Too few of one kind: %s in %ux%u", s.waiting.letters.c_str(), s.waiting.width, s.waiting.height);
    if (s.sheet.round) text += Text(". Larger one with the most round things and no set: %u in %ux%u at %08X, in the colours of A %u, B %u, X %u, Y %u", s.sheet.round, s.sheet.width, s.sheet.height, s.sheet.address, s.sheet.coloured[0], s.sheet.coloured[1], s.sheet.coloured[2], s.sheet.coloured[3]);
    if (!s.passed.empty()) {
      std::vector<std::pair<std::array<rex::u32, 3>, rex::u32>> passed(s.passed.begin(), s.passed.end());
      std::ranges::sort(passed, [](const auto& a, const auto& b) { return a.second > b.second; });
      text += Text(". Not looked at for their size or format: %zu kinds, such as", passed.size());
      for (size_t i = 0; i < std::min<size_t>(passed.size(), 6); ++i) text += Text("%s %ux%u format %u", i ? "," : "", passed[i].first[0], passed[i].first[1], passed[i].first[2]);
    }
    // How often something was loaded changes the order all the time, so only the numbers of new things count.
    const std::array<size_t, 6> state{s.changed, s.small, s.sheets, s.full_sheets, s.passed.size(), s.waiting.letters.size()};
    if (state == said_) return {};
    said_ = state;
    return text;
  }

 private:
  using Doing = rex::kernel::Doing;
  using Step = rex::gpu::vulkan::Step;
  static constexpr size_t kDoings = size_t(Doing::kCount), kSteps = size_t(Step::kCount);
  static constexpr std::array<const char*, kDoings> kDoingNames = {
      "works", "event", "semaphore", "mutant", "timer", "end of a thread", "other wait", "one of several", "critical section", "spin lock",
      "sleep", "steps aside", "suspended", "file", "write to watched memory", "lock of the memory", "protects memory"};
  static constexpr std::array<const char*, kSteps> kStepNames = {
      "commands", "draws", "indices", "shaders", "textures", "targets", "pipelines", "constants", "memory", "copies of pictures", "results", "submit", "show",
      "waits for work", "waits for the pace or a value", "waits for the graphics processor", "waits for the second thread", "waits for new shaders"};

  template <typename... T>
  static std::string Text(const char* format, T... values) {
    char text[600];
    std::snprintf(text, sizeof text, format, values...);
    return text;
  }

  void Look() {
    const Doing doing = rex::kernel::thread_activity.Look();
    const Step step = rex::gpu::vulkan::graphics_step.load(std::memory_order_relaxed);
    if (doing == Doing::kMemoryLock) ++locked_;
    else if (doing == Doing::kProtect) ++protects_;
    else ++steps_[size_t(step)];
  }

  std::string GraphicsLine() {
    std::vector<std::pair<unsigned, const char*>> parts;
    unsigned all = 0;
    const auto add = [&](std::atomic<unsigned>& count, const char* name) {
      const unsigned n = count.exchange(0);
      all += n;
      if (n) parts.emplace_back(n, name);
    };
    for (size_t i = 0; i < kSteps; ++i) add(steps_[i], kStepNames[i]);
    add(locked_, kDoingNames[size_t(Doing::kMemoryLock)]);
    add(protects_, kDoingNames[size_t(Doing::kProtect)]);
    if (!all) return {};
    return "Graphics steps: " + Shares(parts, all, 12);
  }

  /// The largest first, without those below half of one in a hundred.
  static std::string Shares(std::vector<std::pair<unsigned, const char*>>& parts, unsigned all, size_t most) {
    std::ranges::stable_sort(parts, [](const auto& a, const auto& b) { return a.first > b.first; });
    std::string text;
    for (size_t i = 0; i < std::min(parts.size(), most) && parts[i].first * 200 >= all; ++i) text += Text("%s%s %.0f %%", i ? ", " : "", parts[i].second, 100.0 * parts[i].first / all);
    return text;
  }

  static std::string Place(const rex::kernel::ThreadPlace& place, unsigned looks) {
    std::string text = Text("%08X", place.calls[0]);
    for (size_t i = 1; i < place.calls.size() && place.calls[i]; ++i) text += Text("<%08X", place.calls[i]);
    return text + Text(" %.0f %%", 100.0 * place.seen / looks);
  }

  void GameLines(std::vector<std::string>& lines) {
    auto threads = rex::kernel::thread_activity.Take();
    std::erase_if(threads, [](const auto& thread) { return thread.start == 0; });
    const auto works = [](const auto& thread) { return double(thread.seen[0]) / thread.looks; };
    // The one that finishes the pictures decides the speed, so it is always there.
    std::ranges::stable_sort(threads, [&](const auto& a, const auto& b) { return a.ends_pictures != b.ends_pictures ? a.ends_pictures : works(a) > works(b); });
    double others = 0;
    size_t said = 0;
    for (const auto& thread : threads) {
      if (!thread.ends_pictures && (said >= 5 || works(thread) < 0.03)) {
        others += works(thread);
        continue;
      }
      ++said;
      std::string name;
      for (const char c : thread.name) name += c >= ' ' && c <= '~' ? c : '?';
      std::vector<std::pair<unsigned, const char*>> parts;
      for (size_t i = 0; i < kDoings; ++i) parts.emplace_back(thread.seen[i], kDoingNames[i]);
      std::string text = Text("Game thread %u from %08X%s%s%s: ", thread.id, thread.start, name.empty() ? "" : " ", name.c_str(), thread.ends_pictures ? ", finishes the pictures" : "");
      text += Shares(parts, thread.looks, 5) + Text(", computed %.1f s", thread.processor_ms / 1e3);
      std::string busy, waits;
      int busy_places = 0, wait_places = 0;
      for (const auto& place : thread.places) {
        if (place.seen * 50 < thread.looks) break;  // they are sorted
        const bool is_work = place.doing == Doing::kWork;
        if ((is_work ? busy_places : wait_places)++ >= 3) continue;
        std::string& to = is_work ? busy : waits;
        to += (to.empty() ? " " : ", ") + Place(place, thread.looks);
      }
      if (!busy.empty()) text += ", works in" + busy;
      if (!waits.empty()) text += ", waits in" + waits;
      lines.push_back(std::move(text));
    }
    if (threads.size() > said) lines.push_back(Text("Other game threads: %zu, together they work %.0f %% of one processor", threads.size() - said, 100 * others));
  }

  std::array<std::atomic<unsigned>, kSteps> steps_{};
  std::atomic<unsigned> locked_ = 0, protects_ = 0;
  std::chrono::steady_clock::time_point before_ = std::chrono::steady_clock::now();
  double most_ = 0;
  std::array<size_t, 6> said_{};
  std::atomic<bool> ended_ = false;
  std::thread thread_;  // last, so that everything it uses is there
};

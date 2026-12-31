// SPDX-License-Identifier: GPL-3.0-or-later
// XRecomp360: a recompiled game as an installed app. It runs until the game or the console ends it, and writes game.log.
#include "gpu/xenos/host/picture_counts.h"
#include "gpu/xenos/host/picture_limit.h"
#include "gpu/xenos/host/picture_switches.h"
#include "gpu/xenos/host/title_picture.h"

#include "effects/picture_effects.h"

#include "console_drivers.h"
#include "console_screen.h"
#include "graphics_lines.h"
#define KEEP_LOGS 4  // game1.log is the run before
#include "saved_triggers.h"
#include "shader_copies.h"
#include "shell.h"
#include "trigger_overlay.h"
#include "update_notes.h"
#include "what_runs.h"

#include <rex/kernel/fault_counts.h>
#include <rex/kernel/sleep_counts.h>
#include <rex/kernel/title_sound.h>

#include <algorithm>
#include <cmath>

#ifdef __PROSPERO__
extern "C" int wsi_videoout_set_flip_rate(int rate);
#endif
/// The switch of button icons made for this game by hand. Such a fix defines it, and it stays null in every other game.
extern "C" {
[[gnu::weak]] bool* ps5_button_icons = nullptr;
}

namespace {

std::atomic<bool> ps5_button_search = false;
const std::chrono::steady_clock::time_point log_start = std::chrono::steady_clock::now();

/// Copies ReXGlue's own messages into the log, up to a limit so that a message in every picture cannot fill the storage.
class LogCopy final : public rex::log::ILogSink {
 public:
  void Write(const rex::log::Message& message) override {
    if (message.level < rex::log::Level::kInfo) return;
    if (message.level == rex::log::Level::kCritical) std::snprintf(last_words, sizeof last_words, "%.*s", int(std::min<size_t>(message.text.size(), 190)), message.text.data());
    const int number = ++lines_;
    if (number == kMost) Say("From here on only errors are written.");
    if (number >= kMost && (message.level < rex::log::Level::kError || number >= 2 * kMost)) return;
    const double time = std::chrono::duration<double>(std::chrono::steady_clock::now() - log_start).count();
    Say("%8.2f %d %.*s: %.*s", time, int(message.level), int(message.category.size()), message.category.data(), int(std::min<size_t>(message.text.size(), 500)), message.text.data());
  }
  void Flush() override {}

 private:
  static constexpr int kMost = 20000;
  std::atomic<int> lines_ = 0;
};
LogCopy log_copy;

#ifndef __PROSPERO__
/// Linux only: PICTURES=<folder> writes the game's picture there every 10 seconds.
void WritePicture(int seconds) {
  const char* folder = std::getenv("PICTURES");
  rex::gpu::vulkan::TitlePicture picture;
  if (!folder || !rex::gpu::vulkan::CopyTitlePicture(picture)) return;
  char path[300];
  std::snprintf(path, sizeof path, "%s/%04d.ppm", folder, seconds);
  FILE* file = std::fopen(path, "wb");
  if (!file) return;
  std::fprintf(file, "P6 %u %u 255\n", picture.width, picture.height);
  for (const uint32_t pixel : picture.pixels) {
    for (int i = 0; i < 3; ++i) std::fputc(int(pixel >> (10 * i) & 1023) >> 2, file);
  }
  std::fclose(file);
}
#endif

/// Why the longest gaps between two pictures were there. Nothing sent means that the game itself was busy or waited, such as while it loads.
void SayPauses() {
  for (const auto& pause : rex::gpu::vulkan::picture_counts.TakePauses()) {
    // The parts can overlap: the wait for results is mostly also one for the graphics processor.
    Say("Pause: %.0f ms until %.2f, the game sent nothing for %.0f ms and waited for a value for %.0f ms, new shaders %.0f ms and %.0f ms to translate them, graphics processor %.0f ms, results %.0f ms, %.1f MB loaded, %.1f MB stored, longest file access %.0f ms. The graphics thread computed for %.0f ms, copied memory for %.0f ms, loaded %u textures in %.0f ms and looked for buttons for %.0f ms",
        pause.all_us / 1e3, std::chrono::duration<double>(pause.end - log_start).count(), pause.had_no_work_us / 1e3, pause.waited_for_title_us / 1e3, pause.waited_for_shaders_us / 1e3,
        pause.translated_us / 1e3, pause.waited_us / 1e3, pause.waited_for_results_us / 1e3, pause.loaded_bytes / 1e6, pause.stored_bytes / 1e6, pause.longest_file_us / 1e3,
        pause.computed_us / 1e3, pause.copied_us / 1e3, pause.textures, pause.textures_us / 1e3, pause.buttons_us / 1e3);
  }
}

/// What the graphics processor's own clock says. Without this line the "Graphics thread" can seem to be the limit when it is not.
/// The last step, which enlarges the picture for the screen, is not in it, and the effects have a line of their own.
void SayGraphicsLoad() {
  auto& counts = rex::gpu::vulkan::picture_counts;
  static auto before = log_start;
  const auto now = std::chrono::steady_clock::now();
  const double time_us = std::chrono::duration<double, std::micro>(now - std::exchange(before, now)).count();
  const unsigned busy_us = counts.graphics_busy_us.exchange(0), pictures = counts.pictures_measured.exchange(0), longest_us = counts.longest_graphics_us.exchange(0);
  const unsigned missing = counts.submissions_unmeasured.exchange(0);
  const uint64_t pictures_us = counts.measured_pictures_us.exchange(0);
  if (counts.is_graphics_measured) {
    Say("Graphics processor: busy %.0f %% of the time, per picture %.1f ms on average and %.1f ms at most, %u pictures measured, %u parts without a time", 100 * busy_us / time_us,
        double(pictures_us) / 1e3 / std::max(pictures, 1u), longest_us / 1e3, pictures, missing);
  }
  static unsigned game_before = 0, shown_before = 0, made_before = 0, left_out_before = 0;
  auto& effects = effect_report;
  const auto since = [](std::atomic<unsigned>& count, unsigned& last) { const unsigned now = count; return now - std::exchange(last, now); };
  const unsigned game = since(effects.game, game_before), shown = since(effects.shown, shown_before), made = since(effects.made, made_before), left_out = since(effects.left_out, left_out_before);
  const unsigned effect_us = effects.graphics_us.exchange(0), measured = effects.measured.exchange(0), longest = effects.longest_us.exchange(0);
  Say("Effects: the game made %.1f pictures a second and the screen got %.1f, %u made by frame generation, %u left out so that none waits long. The graphics processor needed %.2f ms for each on average and %.2f ms at most. %s",
      game * 1e6 / time_us, shown * 1e6 / time_us, made, left_out, effect_us / 1e3 / std::max(measured, 1u), longest / 1e3, DescribePicture(trigger_menu.Ask().picture).c_str());
}

/// How evenly the game finished its pictures since the last call.
void SayPictures(WhatRuns& what_runs) {
  auto& counts = rex::gpu::vulkan::picture_counts;
  SayPauses();
  static GraphicsLines graphics_lines;  // only the thread that writes these lines uses it
  Say("%s", graphics_lines.Place().c_str());
  Say("%s", graphics_lines.Textures().c_str());
  unsigned n[6], all = 0;
  for (size_t i = 0; i < counts.times.size(); ++i) all += n[i] = counts.times[i].exchange(0);
  Say("Pictures: %u (to 20 ms: %u, 28: %u, 38: %u, 55: %u, 100: %u, longer: %u), longest %.0f ms, held back %u, waited %.1f s for the graphics processor", all, n[0], n[1],
      n[2], n[3], n[4], n[5], counts.longest_us.exchange(0) / 1e3, counts.held_back.exchange(0), counts.waited_us.exchange(0) / 1e6);
  SayGraphicsLoad();
  const unsigned draws = counts.draws.exchange(0);
  Say("Graphics thread: computed %.1f s, had no work for %.1f s, %u draws per picture, waited %u times and %.1f s for results, second thread %.1f s",
      counts.computed_us.exchange(0) / 1e6, counts.had_no_work_us.exchange(0) / 1e6, all ? draws / all : 0, counts.waits_for_results.exchange(0),
      counts.waited_for_results_us.exchange(0) / 1e6, counts.recorded_us.exchange(0) / 1e6);
  // Every write noticed costs a fault on a thread of the game, and every copy a protection of the memory on the graphics thread.
  const unsigned pictures = std::max(all, 1u);
  Say("Memory: per picture %u writes of the game noticed, %u copies of %u pages and %u textures loaded, the graphics thread copied for %.1f s",
      counts.writes_noticed.exchange(0) / pictures, counts.copies.exchange(0) / pictures, counts.pages_copied.exchange(0) / pictures,
      counts.textures_loaded.exchange(0) / pictures, counts.copied_us.exchange(0) / 1e6);
  // Memory that the game writes all the time is compared in place of protected. Copying itself is what is left of the time above.
  Say("Open memory: per picture %u pages compared and %u changed, after new commands %u times, the graphics thread compared for %.2f s, %u of 1536 places taken, %u given to other pages",
      counts.pages_compared.exchange(0) / pictures, counts.pages_changed.exchange(0) / pictures, counts.new_commands.exchange(0) / pictures,
      counts.compared_us.exchange(0) / 1e6, counts.places_taken.load(), counts.places_freed.exchange(0));
  auto& faults = rex::kernel::fault_counts;
  const unsigned noticed = faults.faults.exchange(0);
  Say("Protected memory: the graphics thread protected it %u times in %.2f s and waited %.2f s for threads of the game. These had %u faults in %.2f s, %.2f s of it waiting, longest %.1f ms",
      counts.times_watched.exchange(0), counts.watched_us.exchange(0) / 1e6, counts.waited_for_lock_us.exchange(0) / 1e6, noticed, faults.all_us.exchange(0) / 1e6,
      faults.waited_us.exchange(0) / 1e6, faults.longest_us.exchange(0) / 1e3);
  const unsigned made = counts.shaders_made.exchange(0), made_us = counts.all_shaders_us.exchange(0);
  const unsigned longest_us = counts.longest_shader_us.exchange(0), waited_us = counts.waited_for_shaders_us.exchange(0);
  Say("Shaders: %u made (longest %.0f ms, all %.0f ms), pictures waited %.0f ms for them, %u improved later, %u halves made, %u known", made, longest_us / 1e3, made_us / 1e3,
      waited_us / 1e3, counts.shaders_improved.exchange(0), counts.halves_made.exchange(0), counts.halves_known.exchange(0));
  // A shader that was looked for in the game's memory and translated before its first draw saves the picture the wait.
  Say("Shaders ahead: %u found, %u translated in %.0f ms, looked for %.0f ms, %.0f MB wait. Draws needed %u that were ready, %u not found, %u too late, %u guessed wrong", counts.shaders_found.exchange(0),
      counts.shaders_ahead.exchange(0), counts.shaders_ahead_us.exchange(0) / 1e3, counts.looked_us.exchange(0) / 1e3, counts.shaders_ahead_bytes / 1e6, counts.shaders_ready.exchange(0),
      counts.shaders_not_found.exchange(0), counts.shaders_found_late.exchange(0), counts.shaders_guessed_wrong.exchange(0));
  Say("Waits: %.1f s for the pace or a value of the game, %u late pictures went on at once, %.1f s for what is visible", counts.waited_for_title_us.exchange(0) / 1e6,
      counts.blanks_early.exchange(0), counts.waited_for_queries_us.exchange(0) / 1e6);
  // On a console these sleeps would have cost nothing. All of the yields slept until V0.5.5.
  auto& sleeps = rex::kernel::sleep_counts;
  Say("Short sleeps: a background thread of the game stepped aside %u times and slept %u times, for %.2f s", sleeps.yields.exchange(0), sleeps.sleeps.exchange(0),
      sleeps.slept_us.exchange(0) / 1e6);
  unsigned stayed[5];
  for (size_t i = 0; i < screen_report.stayed.size(); ++i) stayed[i] = screen_report.stayed[i].exchange(0);
  Say("Screen: %u refreshes set the pace, pictures shown for 1: %u, 2: %u, 3: %u, 4: %u, more: %u", screen_report.blanks.exchange(0), stayed[0], stayed[1], stayed[2],
      stayed[3], stayed[4]);
  for (const std::string& line : {WhatRuns::MissingLine(all), WhatRuns::VisibleLine(all)}) if (!line.empty()) Say("%s", line.c_str());
  for (const std::string& line : what_runs.Lines(all)) Say("%s", line.c_str());
}

/// A game can copy gigabytes from its disc to the hard disk of the Xbox 360. In memory they left Skyrim's graphics almost nothing.
/// /download0 has room for 1 GB, so the file goes next to the copies of the saves. It has no name while the game runs and is gone afterwards.
/// Skyrim copies its whole disc as fast as it can, and the console's drive takes about 1 MB a second after the first gigabyte. The game then
/// waited for its copy. With a full hard disk it reads from the disc, which is quick here. How other games take a full hard disk is not known.
void KeepCacheInFile(uint32_t title) {
  if (title == 0x425307E6) {
    rex::filesystem::cache_full_at_limit = true;
    return;
  }
  const std::filesystem::path place = std::filesystem::path(COPIES_FOLDER).parent_path() / "cache.bin";
  std::error_code error;
  std::filesystem::create_directories(place.parent_path(), error);
  rex::filesystem::cache_file_path = place.string();
}

void SayLargeUses() {
  const auto& cache = rex::filesystem::cache_counts;
  const auto& pictures = rex::gpu::vulkan::picture_counts;
  const auto mb = [](uint64_t bytes) { return unsigned(bytes >> 20); };
  Say("Memory of the game's pictures: %u MB to draw into, %u MB of textures. Its hard disk cache: %u MB in memory, %u MB in a file%s", mb(pictures.target_bytes), mb(pictures.texture_bytes),
      mb(cache.memory_bytes), mb(cache.file_bytes), cache.file_error ? (", which stopped with error " + std::to_string(cache.file_error)).c_str() : "");
}

std::string DescribeTriggers(const TriggerChoice& choice) {
  if (choice.kind == TriggerKind::kOff) return "off";
  const TriggerFeelName& feel = kTriggerFeels[int(choice.kind) - 1];
  std::string text = feel.name;
  for (const auto& [name, strength] : {std::pair{feel.l2, choice.strengths.l2}, {feel.r2, choice.strengths.r2}, {"Buzz", choice.strengths.buzz}}) text += std::string(", ") + name + " " + std::to_string(strength);
  return text;
}

std::string DescribeRumble(uint8_t strength) {
  return !strength ? "off" : std::to_string(strength) + " of 8" + (strength == kGameRumble ? ", as strong as the game wants it" : "");
}

/// Shows the overlay for the triggers and the rumble while it is open and keeps what was chosen there. The threads that read the pads and draw never wait for a file.
class TriggerKeeper {
 public:
  /// setting is what stands behind "triggers=" in settings.txt, or empty. Without it and without a choice from before, the triggers are off.
  TriggerKeeper(const std::string& setting, uint32_t title)
      : saved_(FileOf(title), setting, [](const std::string& text) { Say("%s", text.c_str()); }) {
    is_new_ = saved_.IsNew();
    if (!is_new_) saved_.Remember();
    const auto read = ReadTriggers(setting.empty() ? "off" : setting);
    if (!read) Say("Triggers: their line in settings.txt is not understood");
    trigger_menu.Set(saved_.Load(TriggerSetting(read.value_or(TriggerChoice{}))));
    Say("Triggers: %s. L1, R1 and the touch pad together change them in the game", DescribeTriggers(trigger_menu.Now()).c_str());
    trigger_menu.SetRumble(saved_.LoadRumble());
    Say("Rumble: %s", DescribeRumble(trigger_menu.Rumble()).c_str());
  }

  /// Call it ten times a second, and with last after the game has ended.
  /// has_pictures is whether the game has shown one by now.
  void Look(bool has_pictures, bool last = false) {
    if (trigger_menu.is_open() && !IsTriggerOverlayShown() && !last) {
      std::lock_guard guard(screen_lock);
      if (screen) {
        screen->PostTask([] {  // ReXGlue's window thread, the only one that may add it
          std::lock_guard guard(screen_lock);
          if (screen && trigger_menu.is_open() && !IsTriggerOverlayShown()) screen->AddDialog(MakeTriggerOverlay(trigger_menu, OverlayTitle(APP_VERSION)));
        });
      }
    }
    const auto news = trigger_menu.Ask();
    if (news.opened != opened_) Say("Triggers: the overlay was opened");
    // Once for each game, unless somebody has found it already.
    if (is_new_ && news.opened) {
      is_new_ = false;
      saved_.Remember();
    } else if (is_new_ && !last && hint_time_.Look(has_pictures, NowMs() - last_message_ms)) {
      is_new_ = false;
      Notify("Hold L1 + R1 and press the touchpad for trigger, rumble and picture settings");
      Say("Triggers: the message about the overlay was shown");
      saved_.Remember();
    }
    const bool save = news.closed != closed_ || (last && news.opened != news.closed);
    opened_ = news.opened, closed_ = news.closed;
    if (!save) return;
    Say("Triggers: %s", DescribeTriggers(news.setting.Now()).c_str());
    const auto result = saved_.Save(news.setting);
    Say("Triggers: %s", result == SavedTriggers::Result::kSame ? "nothing was changed" : result == SavedTriggers::Result::kSaved ? "saved for the next start" : "not saved, they count until the game ends");
    const auto rumble = saved_.SaveRumble(news.rumble);
    if (rumble != SavedTriggers::Result::kSame) Say("Rumble: %s, %s", DescribeRumble(news.rumble).c_str(), rumble == SavedTriggers::Result::kSaved ? "saved for the next start" : "not saved, it counts until the game ends");
    if (result == SavedTriggers::Result::kFailed) Notify("the triggers could not be saved, they stay like this until the game ends, see game.log");
    else if (rumble == SavedTriggers::Result::kFailed) Notify("the rumble could not be saved, it stays like this until the game ends, see game.log");
  }

 private:
  static std::filesystem::path FileOf(uint32_t title) {
    char name[16];
    std::snprintf(name, sizeof name, "%08X.txt", unsigned(title));
    return std::filesystem::path(COPIES_FOLDER).parent_path() / "triggers" / (title ? name : APP_ID ".txt");
  }

  SavedTriggers saved_;
  HintTime hint_time_;
  bool is_new_ = false;
  unsigned opened_ = 0, closed_ = 0;
};

/// settings.txt lies next to the game's folder. The app writes it when it makes the package, so a change needs no new build. An update brings one of its
/// own, which takes the place of the whole file: a line that is missing there is off, whatever the package says.
/// Besides hold_at_30 and triggers it holds settings of ReXGlue, such as runtime.protect_zero=false. They are returned as words for its command line, and
/// what stands behind triggers= in triggers.
std::vector<std::string> ReadSettings(const std::filesystem::path& folder, std::string& triggers) {
  std::vector<std::string> words = {"--gpu.xenos.readback_resolve=auto",  // gives back what the game reads, and nothing else
                                    "--gpu.xenos.readback_memexport_late=true",  // the same for results of shaders, and one wait for all of a picture
                                    "--gpu.vulkan.graphics_threads_first=true",  // a game's thread that never waits took half of their core
                                    "--gpu.vulkan.recording_thread=true",  // the driver's part of a draw on another core
                                    "--gpu.vulkan.recorder_writes_descriptors=true",  // the lists of textures and constants there too
                                    "--gpu.vulkan.recorder_begins_commands=true",
                                    "--gpu.vulkan.quick_pipelines=true",  // the driver needs half the time without its optimizations, and a picture waits for it
                                    "--gpu.vulkan.pipeline_halves=true",  // vertex and pixel shader at the same time, and each only once
                                    "--gpu.vulkan.find_shaders_early=true",  // translates the shaders in the game's memory while it loads, before a picture waits for them
                                    // Rectangles, points and quads without geometry shaders, for which the driver needs extra steps on the graphics processor.
                                    "--gpu.vulkan.force_expand_rectangle_lists_in_vs=true", "--gpu.vulkan.force_expand_point_sprites_in_vs=true",
                                    "--gpu.vulkan.force_convert_quad_lists_to_triangle_lists=true",
                                    "--gpu.xenos.ps5_button_icons=true", "--gpu.xenos.ps5_button_icons_file=" DATA_FOLDER "/ps5-buttons.txt"};
  FILE* file = std::fopen(update_settings_file ? update_settings_file : (folder / "settings.txt").c_str(), "r");
  triggers.clear();
  char text[200];
  while (file && std::fgets(text, sizeof text, file)) {
    std::string line = text;
    line.erase(line.find_last_not_of(" \r\n") + 1);
    if (line.starts_with("triggers=")) triggers = line.substr(9);
    const size_t equals = line.find('=');
    if (equals == std::string::npos || line.find_first_not_of("abcdefghijklmnopqrstuvwxyz0123456789_.=") != std::string::npos) continue;
    if (line == "hold_at_30=1") {
      rex::gpu::refreshes_per_picture = 2;
#ifdef __PROSPERO__
      wsi_videoout_set_flip_rate(1);  // each picture stays for at least two refreshes
#endif
      Say("Held at 30 pictures a second");
    } else if (line.starts_with("gpu.") || line.starts_with("runtime.")) {
      const std::string name = "--" + line.substr(0, equals + 1);
      std::erase_if(words, [&](const std::string& word) { return word.starts_with(name); });
      words.push_back("--" + line);
      Say("Setting: %s", line.c_str());
    }
  }
  if (file) std::fclose(file);
  return words;
}

/// Turns on and off what the second page of the overlay switches, and keeps it for the next start.
class PictureKeeper {
 public:
  /// words are the settings for ReXGlue. "Sharper picture" was a switch in older versions of the app, and its line counts until something is chosen in the game.
  PictureKeeper(const std::vector<std::string>& words, uint32_t title) {
    char name[24];
    std::snprintf(name, sizeof name, "%08X.picture", unsigned(title));
    file_ = std::filesystem::path(COPIES_FOLDER).parent_path() / "triggers" / name;
    const auto has = [&](std::string_view word) { return std::find(words.begin(), words.end(), word) != words.end(); };
    kept_.value[kEdges] = kFxaa;  // on until something else is chosen in the game
    kept_.value[kSharp] = has("--gpu.xenos.present_sharp=true");
    std::string text(200, 0);
    if (FILE* file = std::fopen(file_.c_str(), "rb")) {
      text.resize(std::fread(text.data(), 1, text.size(), file));
      std::fclose(file);
      if (const auto choice = ReadPictureFile(text, kept_)) kept_ = *choice;
      else Say("Picture: what was chosen in the game before is damaged");
    }
    trigger_menu.SetPicture(kept_);
    Say("Picture: %s", DescribePicture(kept_).c_str());
    Use(kept_);
    StartPictureEffects([](const std::string& line) { Say("%s", line.c_str()); });
  }

  /// Call it ten times a second, and with last after the game has ended.
  void Look(bool last = false) {
    const auto news = trigger_menu.Ask();
    if (news.picture != used_) Use(news.picture), Say("Picture: %s", DescribePicture(used_).c_str());
    if (used_ != kept_ && (last || news.opened == news.closed)) {
      kept_ = used_;
      if (Save()) Say("Picture: saved for the next start");
      else Say("Picture: %s is not written, %s", file_.c_str(), std::strerror(errno));
    }
    if (++tenths_ % 10) return;
    const auto now = std::chrono::steady_clock::now();
    const double seconds = std::chrono::duration<double>(now - std::exchange(before_, now)).count();
    const unsigned game = effect_report.game, shown = effect_report.shown;
    picture_rates.game = unsigned(std::lround((game - std::exchange(game_, game)) / seconds));
    picture_rates.shown = unsigned(std::lround((shown - std::exchange(shown_, shown)) / seconds));
  }

 private:
  void Use(const PictureChoice& choice) {
    used_ = choice;
    static_assert(std::size(kFrameValues) == kFrameMethods);
    effect_switches.smaa = choice.value[kEdges] == kSmaa;
    effect_switches.frame_generation = FrameMethod(choice.value[kFrames]);
    rex::gpu::picture_switches.sharp = choice.value[kSharp];
    rex::gpu::picture_switches.smooth_edges = choice.value[kEdges] == kFxaa;
#ifdef __PROSPERO__
    // A game that is held at 30 has each picture for two refreshes, and then there would be no room for those between them.
    if (rex::gpu::refreshes_per_picture == 2) wsi_videoout_set_flip_rate(choice.value[kFrames] ? 0 : 1);
#endif
  }
  bool Save() const {
    std::error_code error;
    std::filesystem::create_directories(file_.parent_path(), error);
    const std::string text = WritePictureFile(kept_);
    FILE* file = std::fopen(file_.c_str(), "wb");
    if (!file) return false;
    const bool good = std::fwrite(text.data(), 1, text.size(), file) == text.size();
    if (std::fclose(file) != 0 || !good) return false;
    std::filesystem::permissions(file_, std::filesystem::perms(0666), error);
    return true;
  }

  std::filesystem::path file_;
  PictureChoice kept_, used_;
  int tenths_ = 0;
  unsigned game_ = 0, shown_ = 0;
  std::chrono::steady_clock::time_point before_ = std::chrono::steady_clock::now();
};

/// A game with button icons made for it by hand does not need the search for them in its textures. One setting turns off both.
void ChooseButtonIcons(std::vector<std::string>& words) {
  const std::string name = "--gpu.xenos.ps5_button_icons=";
  const bool on = std::find(words.begin(), words.end(), name + "true") != words.end();
  if (ps5_button_icons) {
    *ps5_button_icons = on;
    std::erase_if(words, [&](const std::string& word) { return word.starts_with(name); });
    words.push_back(name + "false");
  }
  ps5_button_search = on && !ps5_button_icons;
  // Titles that draw them in Flash movies often have those of the PS5 too.
  if (ps5_button_search) words.push_back("--runtime.ps5_movie_buttons=true");
  Say("PS5 buttons: %s", !on ? "off" : ps5_button_icons ? "made for this game" : "looked for in textures and Flash movies");
}

/// Keeps copies of the saves until the game ends. The game never waits for this, except for putting saves back before it starts.
class SaveKeeper {
 public:
  explicit SaveKeeper(const std::filesystem::path& folder) : copies_(MakeSaveCopies(folder, [](const std::string& text) { Say("%s", text.c_str()); })) {
    using Start = SaveCopies::Start;
    const Start start = copies_.Begin();
    if (start == Start::kRestored) Notify("your saves from before are back");
    if (start == Start::kFailed) Notify("earlier saves could not be put back, see game.log");
    if (start == Start::kOff) {
      Notify(kNotCopied);
      return;
    }
    if (copies_.Failing(0)) Notify(kNotListed);
    thread_ = std::thread([this, listed = !copies_.Failing(0)]() mutable {
      bool told = false;
      for (int tenths = 1; !ended_; ++tenths) {
        std::this_thread::sleep_for(100ms);
        if (tenths % 20) continue;
        if (copies_.Update() == SaveCopies::Result::kFailed) {
          if (!told) Notify(kNotCopied);
          told = true;
        } else if (listed && !told && copies_.Failing(0)) {
          Notify(kNotListed);
          listed = false;
        }
      }
    });
  }
  ~SaveKeeper() {
    ended_ = true;
    if (thread_.joinable()) thread_.join(), copies_.Update(true);
  }

 private:
  static constexpr const char* kNotCopied = "saves work, but they would be gone when the game is deleted, see game.log";
  static constexpr const char* kNotListed = "saves are kept, but not in the PS5's list of saved games, see game.log";
  SaveCopies copies_;
  std::atomic<bool> ended_ = false;
  std::thread thread_;
};

void RunGame(const char* argument) {
  const std::filesystem::path folder = FindProgramFolder(argument);
  if (folder.empty()) {
    Say("The file game/default.xex was not found.");
    Notify("the game's files are missing, copy the whole folder again");
    return;
  }
  if (MakeUpdateFolder(UPDATE_FOLDER, APP_ID)) Say("Updates for this game go into " UPDATE_FOLDER "/" APP_ID);
  else Say("The folder for updates cannot be made: " UPDATE_FOLDER "/" APP_ID);
  std::atomic<bool> ended = false;
  const std::filesystem::path kept_shaders = std::filesystem::path(COPIES_FOLDER).parent_path() / "shaders";
  ShaderCopies shaders(DATA_FOLDER "/user/cache/shaders/shareable", kept_shaders, FindTitleId(folder), [](const std::string& text) { Say("%s", text.c_str()); });
  shaders.Begin();
  if (shaders.IsLongStart()) Notify("this first start prepares the effects and takes up to a minute, the next ones should be shorter");
  std::string trigger_line;
  std::vector<std::string> settings = ReadSettings(folder, trigger_line);
  TriggerKeeper triggers(trigger_line, FindTitleId(folder));
  settings.push_back("--gpu.vulkan.measure_graphics=true");
  PictureKeeper picture(settings, FindTitleId(folder));
  WhatRuns what_runs;
  PictureWatch picture_watch;
  std::thread pulse([&] {  // shows later whether the program still ran, and what it had left
    for (int tenths = 1; !ended; ++tenths) {
      std::this_thread::sleep_for(100ms);
      unsigned pictures = 0;
      for (const auto& some : rex::gpu::vulkan::picture_counts.times) pictures += some;
      triggers.Look(pictures > 0);
      picture.Look();
      if (picture_watch.Look(pictures) && update_report.result == kUpdateRuns) update_worked(), Say("Update %u has shown pictures for five seconds, so it counts as good", update_build);
#ifdef __PROSPERO__
      // Until the shaders from before are made the screen would only be black. That can take most of a minute after an update of the driver.
      if (static bool hidden = false; !hidden && (rex::gpu::vulkan::picture_counts.storage_is_ready || tenths >= 1200)) {
        hidden = true;
        Say("Hiding the start picture after %.1f s: 0x%08x", tenths / 10.0, unsigned(sceSystemServiceHideSplashScreen()));
      }
#else
      if (tenths % 100 == 0) WritePicture(tenths / 10);
#endif
      if (tenths % 100 == 0) SayPictures(what_runs), shaders.Update();
      if (tenths % 300) continue;
      Say("Running for %d s, %u sound blocks, %u pad readings", tenths / 10, console_report.blocks.load(), console_report.readings.load());
      if (trigger_menu.Now().Any()) Say("Triggers: changed %u times, %u of them a buzz, %u refused", console_report.trigger_effects.load(), console_report.buzzes.load(), console_report.bad_trigger_effects.load());
      SayMemory();
      SayLargeUses();
      if (ps5_button_search) {
        if (const std::string line = what_runs.ButtonLine(); !line.empty()) Say("%s", line.c_str());
      }
    }
  });
  // Without this each start makes all of them anew. Any line for it in settings.txt turns it off.
  const std::string results = "--gpu.vulkan.driver_results_folder=";
  if (!std::erase_if(settings, [&](const std::string& word) { return word.starts_with(results); })) settings.push_back(results + kept_shaders.string());
  ChooseButtonIcons(settings);
  LetScreenSetPace();
  const uint32_t title = FindTitleId(folder);
  KeepCacheInFile(title);
  // Need for Speed: Carbon hangs at the start of each race without this, see github.com/rexglue/rexglue-sdk/issues/771.
  rex::kernel::empty_sound_buffer_ends = title == 0x454107EC;
  int code = -1;
  {
    const SaveKeeper keeper(folder);
    const auto guard = rex::GetLogger().AddSink(log_copy);
    code = RunReXGlue(folder, "info", settings);
  }
  ended = true;
  pulse.join();
  triggers.Look(false, true);
  picture.Look(true);
  shaders.Update(true);
  Say("RESULT the game ended (reason %d, code %d)", exit_reason.load(), code);
  if (exit_reason < 0) Notify("the game did not start, see game.log");
}

/// What runs for each of the thousands of draws of a picture must not look at the clock if this is much.
void SayCostOfClock() {
  constexpr int kLooks = 2000;
  const auto from = std::chrono::steady_clock::now();
  auto to = from;
  for (int i = 0; i < kLooks; ++i) to = std::chrono::steady_clock::now();
  Say("A look at the clock takes %.0f ns", std::chrono::duration<double, std::nano>(to - from).count() / kLooks);
}

}  // namespace

int main(int argc, char** argv) {
  OpenLog("game.log");
  Say("XRecomp360, " GAME_NAME ", build " BUILD_ID ", ReXGlue 0.16.1");  // the apps read this line
  static const std::string game = GameLine(LOG_TITLE, update_title_id);
  Say("%s", game.c_str());
#ifndef APP_PLATFORM
#define APP_PLATFORM "Mac"
#endif
  Say("Program made with version " APP_VERSION " of the " APP_PLATFORM " app");
  Say("%s", UpdateLine(update_report, update_build).c_str());
  if (const std::string why = WhyNoUpdate(update_report); !why.empty() && update_report.result != kUpdateOlder) Notify(("the update was not used: " + why).c_str());
  WatchForCrashes();
  crash_setup.game = game.c_str(), crash_setup.title_id = update_title_id;
  crash_setup.say_threads = WhatRuns::SayNow;
  Say("Processor cores: %u", std::thread::hardware_concurrency());
  SayCostOfClock();
  SayMemory();
  static const char* const argument = argc > 0 && argv ? argv[0] : nullptr;
  if (!RunOnDeepStack([](void*) -> void* { return RunGame(argument), nullptr; })) Say("The main thread could not be started.");
  CloseApp();
  return 0;
}

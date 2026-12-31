// SPDX-License-Identifier: GPL-3.0-or-later
// Keeps what was chosen in the overlay for the triggers, one small file for each game. It lies in /data like the copies of the saves, so it stays when the
// game is deleted and installed again.
//
// The file also has the line of settings.txt that counted when it was written. If the .pkg or an update brings another line, that one is newer and the file goes.
// The app writes no such line since v0.6.1, so a missing one says nothing: what was chosen in the game goes on counting.
//
// The strength of the rumble is in a second small file, and a third one says that the message about the overlay was shown for this game.
#pragma once
#include <unistd.h>

#include <cerrno>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <functional>
#include <optional>
#include <string>
#include <vector>

#include "trigger_menu.h"

inline std::string WriteTriggerFile(const TriggerSetting& setting, const std::string& line) {
  std::string text = "XRecomp360 triggers 1\nline " + line + "\nnow " + (setting.kind == TriggerKind::kOff ? "off" : kTriggerFeels[int(setting.kind) - 1].word) + "\n";
  for (int i = 0; i < kTriggerFeelCount; ++i) text += "feel " + WriteTriggers({TriggerKind(i + 1), setting.strengths[i]}) + "\n";
  return text + "end\n";
}

struct TriggerFile {
  std::string line;
  TriggerSetting setting;
};
/// Nothing if any part is missing, wrong or not known here. A feel that the file does not have yet keeps its first strengths.
inline std::optional<TriggerFile> ReadTriggerFile(std::string_view text) {
  std::vector<std::string_view> lines;
  for (size_t end; (end = text.find('\n')) != text.npos; text.remove_prefix(end + 1)) lines.push_back(text.substr(0, end));
  if (!text.empty() || lines.size() < 4 || lines[0] != "XRecomp360 triggers 1" || !lines[1].starts_with("line ") || !lines[2].starts_with("now ") || lines.back() != "end") return std::nullopt;
  TriggerFile file{std::string(lines[1].substr(5)), {}};
  const std::string_view word = lines[2].substr(4);
  bool known = word == "off";
  for (int i = 0; i < kTriggerFeelCount; ++i) {
    if (word == kTriggerFeels[i].word) file.setting.kind = TriggerKind(i + 1), known = true;
  }
  if (!known) return std::nullopt;
  for (size_t i = 3; i + 1 < lines.size(); ++i) {
    if (!lines[i].starts_with("feel ")) return std::nullopt;
    const auto feel = ReadTriggers(lines[i].substr(5));
    if (!feel || feel->kind == TriggerKind::kOff) return std::nullopt;
    file.setting.strengths[int(feel->kind) - 1] = feel->strengths;
  }
  return file;
}

inline std::string WriteRumbleFile(uint8_t strength) { return std::string("XRecomp360 rumble 1\nstrength ") + char('0' + strength) + "\nend\n"; }
/// Nothing if it is not exactly such a file.
inline std::optional<uint8_t> ReadRumbleFile(std::string_view text) {
  for (uint8_t strength = 0; strength <= 8; ++strength) {
    if (text == WriteRumbleFile(strength)) return strength;
  }
  return std::nullopt;
}

class SavedTriggers {
 public:
  using Report = std::function<void(const std::string&)>;

  /// line is what stands behind "triggers=" in settings.txt, whether it is understood or not. Empty if there is no such line.
  SavedTriggers(std::filesystem::path file, std::string line, Report report)
      : file_(std::move(file)), has_line_(!line.empty()), line_(has_line_ ? std::move(line) : "off"), report_(std::move(report)) {}

  /// What counts at this start: the file, or first if there is none for this line.
  TriggerSetting Load(const TriggerSetting& first) {
    saved_ = first;
    std::string text;
    // The new one is all there is if the program ended just before it got its place.
    if (!Get(file_, text) && !(errno == ENOENT && Get(file_.string() + ".new", text) && ReadTriggerFile(text))) {
      if (errno != ENOENT) report_("Triggers: " + file_.string() + " cannot be read, " + std::strerror(errno));
      return first;
    }
    const auto file = ReadTriggerFile(text);
    if (!file) {
      report_("Triggers: what was changed in the game before is damaged, so settings.txt counts");
      return first;
    }
    if (!has_line_) line_ = file->line;  // so that it is no news if it comes back
    if (file->line != line_) {
      report_("Triggers: settings.txt was changed since they were last changed in the game, so it counts");
      // Otherwise the old choice would come back with the old line.
      if (std::remove(file_.c_str()) != 0 && !Put(file_, "")) report_("Triggers: " + file_.string() + " cannot be removed, " + std::strerror(errno));
      return first;
    }
    report_("Triggers: as last changed in the game");
    return saved_ = file->setting;
  }

  enum class Result { kSame, kSaved, kFailed };
  Result Save(const TriggerSetting& setting) {
    if (setting == saved_) return Result::kSame;
    if (!Write(file_, WriteTriggerFile(setting, line_), "Triggers: ")) return Result::kFailed;
    saved_ = setting;
    return Result::kSaved;
  }

  /// The strength of the rumble has a file of its own. Programs from before it was there refuse a file for the triggers with a line that they do not know.
  /// It does not go by the line in settings.txt, which is only about the triggers.
  uint8_t LoadRumble() {
    const std::string file = RumbleFile();
    std::string text;
    saved_rumble_ = kGameRumble;
    if (!Get(file, text) && !(errno == ENOENT && Get(file + ".new", text) && ReadRumbleFile(text))) {
      if (errno != ENOENT) report_("Rumble: " + file + " cannot be read, " + std::strerror(errno));
      return saved_rumble_;
    }
    const auto strength = ReadRumbleFile(text);
    if (!strength) report_("Rumble: what was changed in the game before is damaged, so it is as strong as the game wants it");
    return saved_rumble_ = strength.value_or(kGameRumble);
  }
  Result SaveRumble(uint8_t strength) {
    if (strength == saved_rumble_) return Result::kSame;
    if (!Write(RumbleFile(), WriteRumbleFile(strength), "Rumble: ")) return Result::kFailed;
    saved_rumble_ = strength;
    return Result::kSaved;
  }

  /// Whether nobody has seen the message about the overlay yet, nor used it, in this game. Ask before Load, which can remove what was chosen.
  bool IsNew() const {
    std::error_code error;
    for (const std::string& path : {Hint(), file_.string(), file_.string() + ".new"}) {
      if (std::filesystem::exists(path, error)) return false;
    }
    return true;
  }
  /// From now on it is not new.
  bool Remember() {
    std::error_code error;
    if (std::filesystem::exists(Hint(), error)) return true;
    MakeFolder();
    if (!Put(Hint(), "The message about the triggers was shown, or is not needed\n")) {
      report_("Triggers: " + Hint() + " is not written, " + std::strerror(errno) + ". The message about them comes again at the next start");
      return false;
    }
    std::filesystem::permissions(Hint(), std::filesystem::perms(0666), error);
    return true;
  }

  /// For the test: takes the place of rename.
  static inline int (*rename_file)(const char*, const char*) = nullptr;

 private:
  std::string RumbleFile() const { return std::filesystem::path(file_).replace_extension(".rumble").string(); }
  std::string Hint() const { return std::filesystem::path(file_).replace_extension(".hint").string(); }
  /// Puts a whole new file in the place of the old one. The report begins with what.
  bool Write(const std::filesystem::path& file, const std::string& text, const std::string& what) {
    MakeFolder();
    const std::filesystem::path next = file.string() + ".new";
    std::string step = "written";
    bool good = Put(next, text);
    if (good) {
      step = "put in its place";
      good = Rename(next, file);
      // The console can refuse to put a file in the place of another one.
      if (!good) std::remove(file.c_str()), good = Rename(next, file);
      if (!good) good = Put(file, text);
    }
    const int why = errno;
    std::remove(next.c_str());
    if (!good) {
      report_(what + file.string() + " is not " + step + ", " + std::strerror(why));
      return false;
    }
    std::error_code error;
    std::filesystem::permissions(file, std::filesystem::perms(0666), error);
    return true;
  }
  void MakeFolder() const {
    std::error_code error;
    const auto folder = file_.parent_path();
    std::filesystem::create_directories(folder, error);
    if (!error) std::filesystem::permissions(folder, std::filesystem::perms(0777), error);  // so that a program for files can delete it
  }
  static bool Rename(const std::filesystem::path& from, const std::filesystem::path& to) { return (rename_file ? rename_file : ::rename)(from.c_str(), to.c_str()) == 0; }

  static bool Get(const std::filesystem::path& path, std::string& text) {
    errno = 0;
    FILE* file = std::fopen(path.c_str(), "rb");
    if (!file) return false;
    char part[4096];
    const size_t size = std::fread(part, 1, sizeof part, file);
    const bool good = !std::ferror(file);
    std::fclose(file);
    text.assign(part, size);
    return good;
  }
  /// Writes it and reads it again.
  static bool Put(const std::filesystem::path& path, const std::string& text) {
    errno = 0;
    FILE* file = std::fopen(path.c_str(), "wb");
    if (!file) return false;
    bool good = std::fwrite(text.data(), 1, text.size(), file) == text.size() && std::fflush(file) == 0 && (fsync(fileno(file)) == 0 || errno == EINVAL || errno == ENOTSUP);
    good = std::fclose(file) == 0 && good;
    std::string found;
    return good && Get(path, found) && found == text;
  }

  std::filesystem::path file_;
  bool has_line_;
  std::string line_;
  Report report_;
  TriggerSetting saved_;
  uint8_t saved_rumble_ = kGameRumble;
};

/// When the message about the overlay may come: ten seconds after the game's pictures have begun, and not close to another message. Ask ten times a second.
class HintTime {
 public:
  /// has_pictures is whether the game has shown one by now, and quiet_ms how long ago the last other message was.
  bool Look(bool has_pictures, int64_t quiet_ms) {
    if (done_ || (tenths_ += tenths_ || has_pictures) <= 100 || quiet_ms < 8000) return false;
    return done_ = true;
  }

 private:
  int tenths_ = 0;
  bool done_ = false;
};

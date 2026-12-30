// SPDX-License-Identifier: GPL-3.0-or-later
// What a game says about small updates (update.h), in game.log and in the corner of the screen.
#pragma once
#include "update.h"

#include <cstdio>
#include <filesystem>
#include <string>
#include <string_view>
#include <utility>

#include <sys/stat.h>

// Weak, so that a console without it is noticed: a missing function has the address 0 there.
extern "C" [[gnu::weak]] int chmod(const char*, mode_t);

inline std::string UpdateFileName(const UpdateReport& report) {
  constexpr const char* kNames[] = UPDATE_FILES;
  return report.file < 3 ? kNames[report.file] : "a file";
}

/// The message at the start. It names which of the two programs this is, the one in the .pkg or a newer one from the console's storage, and the version of
/// XRecomp360 that made it. `made_with` is compiled into each program, so it is never the other one's.
inline std::string StartText(const UpdateReport& report, uint32_t own_number, const char* build, std::string_view made_with, bool has_log) {
  std::string text = (report.result == kUpdateRuns ? "update " + std::to_string(own_number) : "installed program") + " started, build " + build;
  if (!made_with.empty() && made_with != "unknown") text.append(", v").append(made_with);
  return has_log ? text : text + ", but it cannot write a log";
}

/// The console does not load a file that its permissions do not let run.
inline bool NeedsPermission(const UpdateReport& report) { return report.result == kUpdateRefused && report.code == UPDATE_NOT_PERMITTED && !(report.mode & 1); }

/// Why an update that is there does not run, for a person. Empty when there is none or it runs.
inline std::string WhyNoUpdate(const UpdateReport& report) {
  switch (report.result) {
    case kUpdateNone:
    case kUpdateRuns: return "";
    case kUpdateBadInfo: return "info.bin is damaged or not copied completely";
    case kUpdateOtherApp: return "it is for another app";
    case kUpdateOtherGame: return "it is for another game, or another version of this game";
    case kUpdateOtherBase: return "it needs a newer .pkg of this game";
    case kUpdateOlder: return "it is not newer than the installed program";
    case kUpdateNoFile: return UpdateFileName(report) + " is missing or cannot be read, copy the whole folder again";
    case kUpdateWrongSize:
    case kUpdateDamaged: return UpdateFileName(report) + " is damaged or not copied completely, copy the whole folder again";
    case kUpdateOtherMaker: return "it was made on another computer than the .pkg";
    case kUpdateFailedBefore: return "it ended early " + std::to_string(report.code) + " times, copy it again to try once more";
    case kUpdateNoMark: return "the game could not write a note about it";
    case kUpdateRefused: return NeedsPermission(report) ? "update.prx has no permission to run, set its permissions to 777" : "the console refused to load it";
    case kUpdateNoTable:
    case kUpdateNoImports:
    case kUpdateWrongPlace: return "it does not work on this console";
    default: return "unknown reason";
  }
}

/// Lines for game.log. The first says which of the two programs runs.
inline std::string UpdateLine(const UpdateReport& report, uint32_t own_number) {
  char text[400];
  const auto mb = [](uint64_t bytes) { return unsigned(bytes >> 20); };
  if (report.result == kUpdateRuns) {
    std::snprintf(text, sizeof text, "Which program runs: UPDATE %u, try %u. Checked in %u ms and loaded in %u ms, permissions %o. Memory for programs: %u MB free before and %u MB after", own_number,
                  report.tries, report.check_ms, report.load_ms, report.mode, mb(report.memory_before), mb(report.memory_after));
  } else if (report.result == kUpdateNone) {
    std::snprintf(text, sizeof text, "Which program runs: the INSTALLED PROGRAM, number %u. There is no update", own_number);
  } else {
    std::snprintf(text, sizeof text, "Which program runs: the INSTALLED PROGRAM, number %u. Update %u is there but not used: %s (result %u, code 0x%x, permissions %o, checked in %u ms)", own_number, report.version,
                  WhyNoUpdate(report).c_str(), report.result, report.code, report.mode, report.check_ms);
  }
  return text;
}

/// Makes the folder for an update of this game, in which every program may write. The mode given to mkdir is not enough: with it, an FTP server
/// could not delete what a game had made. A folder that somebody else made may refuse all this, and that does no harm.
inline bool MakeUpdateFolder(const std::filesystem::path& all, const char* app_id) {
  std::error_code error;
  std::filesystem::create_directories(all / app_id, error);
  // Not the folder above, which also holds the copies of the saves.
  int (*volatile change)(const char*, mode_t) = chmod;
  if (change) change(all.c_str(), 0777), change((all / app_id).c_str(), 0777);
  return std::filesystem::is_directory(all / app_id, error);
}

/// Sees whether pictures were shown for five seconds. The caller looks ten times a second and gives the number of pictures since it was last set to 0.
class PictureWatch {
 public:
  bool Look(unsigned pictures) {
    ticks_ += pictures != last_ && pictures != 0;
    last_ = pictures;
    return ticks_ == 50 && !std::exchange(said_, true);
  }

 private:
  unsigned last_ = 0, ticks_ = 0;
  bool said_ = false;
};

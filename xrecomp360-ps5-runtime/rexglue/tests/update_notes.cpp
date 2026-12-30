// SPDX-License-Identifier: GPL-3.0-or-later
// Checks what a game says about small updates, and the folder that it makes for them. Part of update/run.sh. usage: update_notes <new folder>
#include "../app/update_notes.h"

#include <cstdlib>

static int bad = 0;
static void Check(bool good, const char* what) {
  std::printf("%s %s\n", good ? "ok   " : "FAIL ", what);
  bad += !good;
}
static bool Has(const std::string& text, const char* part) { return text.find(part) != std::string::npos; }
static mode_t Mode(const std::filesystem::path& path) {
  struct stat about {};
  return stat(path.c_str(), &about) == 0 ? about.st_mode & 07777 : 0;
}

int main(int, char** arguments) {
  UpdateReport report{};
  Check(UpdateLine(report, 3).starts_with("Which program runs: the INSTALLED PROGRAM, number 3. There is no update"), "no update");
  Check(WhyNoUpdate(report).empty(), "no update needs no message");
  report.result = kUpdateRuns, report.tries = 2, report.mode = 0755, report.memory_before = uint64_t(404) << 20;
  Check(Has(UpdateLine(report, 4), "UPDATE 4, try 2") && Has(UpdateLine(report, 4), "permissions 755") && Has(UpdateLine(report, 4), "404 MB"), "an update");
  Check(WhyNoUpdate(report).empty(), "a good update needs no message");
  for (int result = 1; result <= kUpdateOtherMaker; ++result) {
    if (result == kUpdateRuns) continue;
    report.result = result, report.code = 2, report.version = 9;
    Check(!WhyNoUpdate(report).empty() && WhyNoUpdate(report) != "unknown reason" && Has(UpdateLine(report, 3), "INSTALLED PROGRAM, number 3. Update 9 is there but not used"), ("words for result " + std::to_string(result)).c_str());
  }

  report.result = kUpdateDamaged, report.file = kUpdateSettings;
  Check(WhyNoUpdate(report).starts_with("settings.txt is damaged"), "the wrong file is named");

  report = {}, report.result = kUpdateRefused, report.code = 0x8002000d, report.mode = 0666;
  Check(Has(WhyNoUpdate(report), "set its permissions to 777") && Has(UpdateLine(report, 3), "permissions 666"), "no permission to run");
  report.mode = 0777;
  Check(WhyNoUpdate(report) == "the console refused to load it", "refused for another reason");

  UpdateReport installed{}, runs{};
  runs.result = kUpdateRuns, runs.version = 2;
  Check(StartText(installed, 1, "e1c92c9d", "0.6.1", true) == "installed program started, build e1c92c9d, v0.6.1", "the start of the installed program");
  Check(StartText(report, 1, "e1c92c9d", "0.6.1", true) == "installed program started, build e1c92c9d, v0.6.1", "and with an update that was refused");
  Check(StartText(runs, 2, "e1c92c9d", "0.6.2", true) == "update 2 started, build e1c92c9d, v0.6.2", "the start of an update");
  for (const char* none : {"", "unknown"}) Check(StartText(runs, 2, "e1c92c9d", none, true) == "update 2 started, build e1c92c9d", "without a version");
  Check(StartText(installed, 1, "e1c92c9d", "0.6.1", false) == "installed program started, build e1c92c9d, v0.6.1, but it cannot write a log", "without a log");

  // As a console may have it: new folders get fewer permissions than asked for.
  umask(0077);
  const std::filesystem::path updates = std::filesystem::path(arguments[1]) / "test" / "updates", own = updates / "PPSA99999";
  Check(MakeUpdateFolder(updates, "PPSA99999") && Mode(own) == 0777 && Mode(updates) == 0777 && Mode(updates.parent_path()) == 0700, "every program may use the new folders, and the one with the saves stays as it is");
  std::filesystem::permissions(own, std::filesystem::perms(0755));
  Check(MakeUpdateFolder(updates, "PPSA99999") && Mode(own) == 0777, "and folders that were there");
  std::filesystem::remove_all(own);
  if (std::FILE* file = std::fopen(own.c_str(), "w")) std::fclose(file);
  Check(!MakeUpdateFolder(updates, "PPSA99999"), "a file in its place is noticed");

  PictureWatch watch;
  bool said = false;
  for (int i = 0; i < 200; ++i) said |= watch.Look(0) || watch.Look(7);
  Check(said, "changing counts are pictures");
  PictureWatch still;
  said = false;
  for (int i = 0; i < 200; ++i) said |= still.Look(7);
  Check(!said, "a picture that stands still is not enough");
  PictureWatch playing;
  int times = 0, first = 0;
  for (int i = 1; i <= 200; ++i) if (playing.Look(unsigned(i) * 3)) ++times, first = i;
  Check(times == 1 && first == 50, "five seconds of pictures, said once");
  return bad != 0;
}

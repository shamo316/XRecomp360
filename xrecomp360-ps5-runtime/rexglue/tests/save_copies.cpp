// SPDX-License-Identifier: GPL-3.0-or-later
// Tests app/save_copies.cpp and app/saved_data_place.cpp on a Mac or on Linux with a pretended console: a game is deleted and installed again, calls fail, and the
// program ends at every possible moment.
#include "../app/save_copies.h"
#include "../app/saved_data_place.h"
#include "fake_save_data.h"

#include <cstdio>
#include <fstream>
#include <map>
#include <sstream>
#include <string>

#include <sys/wait.h>
#include <thread>
#include <unistd.h>

namespace fs = std::filesystem;
using Start = SaveCopies::Start;
using Result = SaveCopies::Result;

static int failed, checks;
static std::string messages;
static void Check(bool good, const std::string& what) {
  ++checks;
  if (!good) std::printf("FAIL %s\n%s", what.c_str(), messages.c_str()), ++failed;
}

static const fs::path root = fs::temp_directory_path() / ("save_copies_" + std::to_string(getpid()));
static const fs::path app = root / "app";
static const std::string kProfile = "user/B13EBABEBABEBABE/4D5307DB/";
using Files = std::map<std::string, std::string>;

static void Put(const std::string& name, const std::string& text) {
  fs::create_directories((app / name).parent_path());
  std::ofstream(app / name, std::ios::binary) << text;
}
/// All files that count as saves.
static Files Saves() {
  Files files;
  if (!fs::exists(app / "user")) return files;
  for (const auto& entry : fs::recursive_directory_iterator(app / "user")) {
    const std::string name = fs::relative(entry.path(), app).generic_string();
    if (!entry.is_regular_file() || name.starts_with("user/cache") || name.find("/00000002/") != std::string::npos) continue;
    std::ostringstream text;
    text << std::ifstream(entry.path(), std::ios::binary).rdbuf();
    files[name] = text.str();
  }
  return files;
}
/// Everything is tested with the folder alone, with the saved data alone and with both, as in a game.
enum Kind { kFolder, kSavedData, kBoth };
static Kind kind;
static const fs::path data = root / "data";
static fs::path own = data / "4D5307DB/PPSA90001";
static std::vector<fs::path> older;
static SaveCopies Make() {
  messages.clear(), fake::Restart();
  const SaveReport report = [](const std::string& text) { messages += "  " + text + "\n"; };
  std::vector<std::shared_ptr<SavePlace>> places;
  if (kind != kFolder) places.push_back(std::make_shared<SavedDataPlace>("Test", report));
  if (kind != kSavedData) places.push_back(std::make_shared<FolderPlace>(own, report));
  return SaveCopies(app, places, older, report);
}
/// The files of a copy, counted from 1, in all places.
static std::vector<fs::path> CopyFiles(int copy) {
  std::vector<fs::path> files;
  const std::string number = std::to_string(copy);
  if (kind != kFolder) files.push_back(fs::path(fake::folder) / ("SAVES" + number) / "saves.bin");
  if (kind != kSavedData) files.push_back(own / ("copy" + number + ".sav"));
  return files;
}
static bool HasCopy(int copy) {
  for (const fs::path& file : CopyFiles(copy)) {
    if (!fs::exists(file)) return false;
  }
  return true;
}
static void DeleteApp() {
  fs::remove_all(app);
  fs::create_directories(app);
}
static void NewConsole() {
  fs::remove_all(fake::folder), fs::remove_all(data);
  own = data / "4D5307DB/PPSA90001", older.clear();
  fake::hang_at = 0, fake::refuse_mount = 0, fake::full = false;
  fake::calls = 0, fake::die_at = fake::refuse_from = fake::refuse_to = 0;
  DeleteApp();
}
static void PutFirstSaves() {
  Put(kProfile + "00000001/ONE/save.dat", std::string("first\0save", 10));
  Put(kProfile + "00000001/TWO/save.dat", std::string(300000, 'x'));
  Put(kProfile + "Headers/00000001/ONE.header", "header");
  Put("user/achievements/4D5307DB.toml", "");
  Put("user/cache/shaders/big.bin", std::string(1000, 'c'));
  Put("user/0000000000000000/4D5307DB/00000002/DLC/data", "from the disc");
}

static void TestPlaces() {
  NewConsole();
  {
    SaveCopies copies = Make();
    Check(copies.Begin() == Start::kNothing, "a new game has nothing to put back");
    Check(copies.Update() == Result::kWaiting && copies.Update() == Result::kUnchanged && copies.number() == 0, "without saves no copy is written");
    PutFirstSaves();
    Check(copies.Update() == Result::kWaiting, "saves that just changed are left alone at first");
    Check(copies.Update() == Result::kWritten && copies.number() == 1, "then a copy is written");
    Check(copies.Update() == Result::kUnchanged, "and only once");
    Put(kProfile + "00000001/ONE/save.dat", "second save");
    Check(copies.Update() == Result::kWaiting && copies.Update() == Result::kWritten && copies.number() == 2, "a changed save is copied");
  }
  const Files second = Saves();
  {
    SaveCopies copies = Make();
    Check(copies.Begin() == Start::kKept && Saves() == second, "a restart keeps the saves in the folder");
    Check(copies.Update() == Result::kWaiting && copies.Update() == Result::kUnchanged && copies.number() == 2, "and writes no copy of the same saves");
  }
  DeleteApp();
  {
    SaveCopies copies = Make();
    Check(copies.Begin() == Start::kRestored && Saves() == second && second.size() == 4, "after deleting and installing the game the newest saves are back");
    Check(!fs::exists(app / "user/cache") && !fs::exists(app / "saves-unfinished"), "without the shaders, and finished");
    Put(kProfile + "00000001/THREE/save.dat", "third");
    Check(copies.Update(true) == Result::kWritten && copies.number() == 3, "and the copies go on");
  }
  const Files third = Saves();

  // Every save is gone from the folder while the game runs.
  {
    SaveCopies copies = Make();
    copies.Begin();
    fs::remove_all(app / "user");
    Check(copies.Update(true) == Result::kUnchanged, "an empty folder never replaces a copy");
  }
  DeleteApp();
  Check(Make().Begin() == Start::kRestored && Saves() == third, "so the saves are still there");

  // Putting back was interrupted.
  DeleteApp();
  Put(kProfile + "00000001/ONE/save.dat", "sec");
  Put("saves-unfinished", "");
  Check(Make().Begin() == Start::kRestored && Saves() == third, "an interrupted return is done again");

  // The newest copy is damaged.
  std::vector<fs::path> pair = CopyFiles(1);
  for (const fs::path& path : CopyFiles(2)) pair.push_back(path);
  for (const fs::path& path : pair) {
    std::fstream file(path, std::ios::in | std::ios::out | std::ios::binary);
    char number = 0;
    file.seekg(24), file.get(number);
    if (number == 3) file.seekp(200), file.put('!');
  }
  DeleteApp();
  Check(Make().Begin() == Start::kRestored && Saves() == second, "a damaged copy is noticed and the one before is used");

  // A version without copies was played before.
  NewConsole();
  PutFirstSaves();
  const Files old = Saves();
  {
    SaveCopies copies = Make();
    Check(copies.Begin() == Start::kKept && copies.Update(true) == Result::kWritten, "saves from an older version are copied without a new save");
  }
  DeleteApp();
  Check(Make().Begin() == Start::kRestored && Saves() == old, "and come back");

  // The copies cannot be opened at the start, and the player begins a new game.
  DeleteApp();
  fake::refuse_from = fake::calls + (kind == kBoth ? 3 : 2), fake::refuse_to = 1000000;  // all but opening the places
  {
    SaveCopies copies = Make();
    Check(copies.Begin() == Start::kFailed, "copies that cannot be opened are reported");
    fake::refuse_from = fake::refuse_to = 0;
    Put(kProfile + "00000001/ONE/save.dat", "new game");
    Check(copies.Update(true) != Result::kWritten, "and nothing is written in that run");
  }
  const Files new_game = Saves();
  {
    SaveCopies copies = Make();
    Check(copies.Begin() == Start::kKept && Saves() == new_game, "the new game stays");
    Check(copies.Update(true) == Result::kWritten && HasCopy(1) && HasCopy(3),
          "its copy goes to another place, and the old one stays");
  }

  // The saves grow.
  NewConsole();
  {
    SaveCopies copies = Make();
    copies.Begin();
    for (const int size : {1000, 1001, 30 << 20, (30 << 20) + 1}) {
      Put(kProfile + "00000001/ONE/save.dat", std::string(size_t(size), 'g'));
      Check(copies.Update(true) == Result::kWritten, "a save of " + std::to_string(size) + " bytes");
    }
  }
  const Files grown = Saves();
  DeleteApp();
  Check(Make().Begin() == Start::kRestored && Saves() == grown, "grown saves come back");

  // Nothing works at all.
  NewConsole();
  fake::refuse_from = 1, fake::refuse_to = 1000000;
  PutFirstSaves();
  Check(Make().Begin() == Start::kOff && Saves() == old, "a console that refuses everything leaves the saves alone");

  // The program ends, or a call fails, at every single step of writing the third copy. The second or the third must come back.
  int deaths = 0, refusals = 0, returns = 0;
  for (const bool die : {true, false}) {
    for (int step = 1; step < 400; ++step) {
      NewConsole();
      PutFirstSaves();
      Files before, after;
      const auto play = [&](bool last) {
        SaveCopies copies = Make();
        copies.Begin();
        copies.Update(true);
        Put(kProfile + "00000001/ONE/save.dat", "second save");
        copies.Update(true);
        before = Saves();
        Put(kProfile + "00000001/ONE/save.dat", "the third save");
        after = Saves();
        if (last && die) fake::die_at = fake::calls + step;
        if (last && !die) fake::refuse_from = fake::calls + step, fake::refuse_to = fake::refuse_from + 1;
        const int start = fake::calls;
        copies.Update(true);
        return fake::calls - start;
      };
      if (die) {
        const pid_t child = fork();
        if (child == 0) play(true), _exit(0);
        int status = 0;
        waitpid(child, &status, 0);
        if (WEXITSTATUS(status) == 0) break;
        ++deaths;
        before = after = Files();
        Check(WEXITSTATUS(status) == 9, "the program ended at step " + std::to_string(step));
        after = Saves();
        before = after;
        before[kProfile + "00000001/ONE/save.dat"] = "second save";
      } else {
        if (play(true) < step) break;
        ++refusals;
        fake::refuse_from = fake::refuse_to = 0;
      }
      DeleteApp();
      const Start start = Make().Begin();
      const Files found = Saves();
      Check(start == Start::kRestored && (found == before || found == after), (die ? "saves after an end at step " : "saves after a refusal at step ") + std::to_string(step));
    }
  }

  // One call fails while the copies are put back. Whatever the player does then, the old saves came back or are still in the console.
  for (int step = 1; step < 400; ++step) {
    NewConsole();
    PutFirstSaves();
    {
      SaveCopies copies = Make();
      copies.Begin();
      copies.Update(true);
    }
    DeleteApp();
    fake::refuse_from = fake::calls + step, fake::refuse_to = fake::refuse_from + 1;
    const int start = fake::calls;
    bool back = false;
    {
      SaveCopies copies = Make();
      copies.Begin();
      if (fake::calls - start < step) break;
      ++returns;
      fake::refuse_from = fake::refuse_to = 0;
      back = Saves() == old;
      Put(kProfile + "00000001/ONE/save.dat", "new game");
      copies.Update(true);
    }
    for (int i = 0; i < 3; ++i) {
      SaveCopies copies = Make();
      copies.Begin();
      Put(kProfile + "00000001/ONE/save.dat", "new game " + std::to_string(i));
      copies.Update(true);
    }
    bool kept = back;
    for (const fs::path& file : CopyFiles(1)) {
      std::ostringstream first;
      first << std::ifstream(file, std::ios::binary).rdbuf();
      kept |= first.str().find(std::string("first\0save", 10)) != std::string::npos;
    }
    Check(kept, "old saves after a refusal at step " + std::to_string(step) + " of putting back");
  }
  Check(deaths >= 4 && refusals >= 4 && returns >= 8, "enough steps");
  std::printf("%s: ended at %d steps, refused at %d and %d\n", kind == kFolder ? "folder" : kind == kSavedData ? "saved data" : "both", deaths, refusals, returns);
}

static void Play(const std::string& text) {
  SaveCopies copies = Make();
  copies.Begin();
  Put(kProfile + "00000001/ONE/save.dat", text);
  copies.Update(true);
}

/// What only happens with two places, as in a game.
static void TestBoth() {
  kind = kBoth;
  // A PS5 that refuses its saved data: the folder does it all, and nothing is lost later.
  NewConsole();
  fake::refuse_mount = 0x809F0000;
  PutFirstSaves();
  {
    SaveCopies copies = Make();
    Check(copies.Begin() == Start::kKept && copies.Update(true) == Result::kWritten && copies.Failing(0) && !copies.Failing(1), "without saved data the folder has the copy");
  }
  const Files old = Saves();
  DeleteApp();
  Check(Make().Begin() == Start::kRestored && Saves() == old, "and it comes back from there");
  fake::refuse_mount = 0;
  {
    SaveCopies copies = Make();
    Check(copies.Begin() == Start::kKept && copies.Update(true) == Result::kWritten && !copies.Failing(0) && HasCopy(1), "when the saved data works later, it gets the saves without a new save");
  }

  // Saves only in /data, from the version before, in its folder without the title id.
  NewConsole();
  kind = kFolder, own = data / "PPSA90001";
  Play("old place");
  DeleteApp();
  kind = kBoth, older = {own}, own = data / "4D5307DB/PPSA90001";
  Check(Make().Begin() == Start::kRestored && Saves()[kProfile + "00000001/ONE/save.dat"] == "old place", "saves from the old folder come back");
  Play("goes on");
  Check(HasCopy(1), "and go into both new places");

  // The console has no room, then a call hangs. The newest saves come back from the folder, not older ones from the saved data.
  NewConsole();
  Play("one"), Play("two");
  fake::full = true;
  Play("three");
  DeleteApp();
  Check(Make().Begin() == Start::kRestored && Saves()[kProfile + "00000001/ONE/save.dat"] == "three", "the place with the newest saves counts");
  fake::full = false;
  Play("four");
  fs::remove_all(data), DeleteApp();
  Check(Make().Begin() == Start::kRestored && Saves()[kProfile + "00000001/ONE/save.dat"] == "four", "the saved data alone is enough");
  Play("five");
  fs::remove_all(fake::folder), DeleteApp();
  Check(Make().Begin() == Start::kRestored && Saves()[kProfile + "00000001/ONE/save.dat"] == "five", "the folder alone is enough");

  // The saved data does not answer any more, at every one of its calls.
  SavedDataPlace::patience_ms = 200;
  int hangs = 0;
  for (int call = 1;; ++call) {
    NewConsole();
    PutFirstSaves();
    fake::hang_at = call;
    {
      SaveCopies copies = Make();
      copies.Begin();
      const Result result = copies.Update(true);
      if (fake::console_calls < call) break;
      ++hangs;
      Check(result == Result::kWritten && copies.Failing(0) && !copies.Failing(1), "the folder has the copy when call " + std::to_string(call) + " hangs");
    }
    fake::hang_at = 0;
    DeleteApp();
    kind = kFolder;
    Check(Make().Begin() == Start::kRestored && Saves() == old, "and it comes back");
    kind = kBoth;
  }
  SavedDataPlace::patience_ms = 30000, fake::hang_at = 0;
  Check(hangs >= 18, "enough calls that hang");

  // The same game again with another app id: it finds the saves, and the two stay apart after that.
  NewConsole();
  Play("first project");
  const fs::path first = own;
  const auto other_console = root / "console2";  // the console's saved data belongs to one app id
  const std::string first_console = fake::folder;
  DeleteApp();
  fake::folder = other_console.string(), older = {first}, own = data / "4D5307DB/PPSA90002";
  Check(Make().Begin() == Start::kRestored && Saves()[kProfile + "00000001/ONE/save.dat"] == "first project", "another app id finds the saves of the same game");
  Play("second project");
  DeleteApp();
  Check(Make().Begin() == Start::kRestored && Saves()[kProfile + "00000001/ONE/save.dat"] == "second project", "then it has its own");
  fake::folder = first_console, older = {own}, own = first;
  DeleteApp();
  Check(Make().Begin() == Start::kRestored && Saves()[kProfile + "00000001/ONE/save.dat"] == "first project", "and the first one keeps its own");
  fs::remove_all(other_console);

  // The title id.
  std::string xex(0x60, '\0');
  const auto put = [&](size_t at, uint32_t number) {
    for (int i = 0; i < 4; ++i) xex[at + size_t(i)] = char(number >> (24 - 8 * i));
  };
  put(0, 0x58455832), put(0x14, 2), put(0x18, 0x00010100), put(0x1C, 5), put(0x20, 0x00040006), put(0x24, 0x40), put(0x4C, 0x4D5307E6);
  const fs::path file = root / "default.xex";
  std::ofstream(file, std::ios::binary) << xex;
  Check(ReadTitleId(file) == 0x4D5307E6, "the title id is found");
  std::ofstream(file, std::ios::binary) << xex.substr(0, 0x44);
  Check(ReadTitleId(file) == 0 && ReadTitleId(root / "none") == 0, "a cut or missing program has none");
}

int main() {
  std::setvbuf(stdout, nullptr, _IOLBF, 0);
  fake::folder = (root / "console").string();
  FolderPlace::test_step = [] { return !fake::Refused(); };
  for (const Kind one : {kFolder, kSavedData, kBoth}) kind = one, TestPlaces();
  TestBoth();
  fs::remove_all(root);
  std::printf("save_copies: %d checks, %d failed\n", checks, failed);
  return failed != 0;
}

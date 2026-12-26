// SPDX-License-Identifier: GPL-3.0-or-later
// Tests app/save_copies.cpp on a Mac or on Linux with a pretended console: a game is deleted and installed again, calls fail, and the
// program ends at every possible moment.
#include "../app/save_copies.h"

#include <cstdio>
#include <fstream>
#include <map>
#include <sstream>
#include <string>

#include <sys/wait.h>
#include <unistd.h>

/// Stands between the program and the folder of the copies.
namespace fake {
static std::string folder;
static int calls, die_at;           // the program ends at this step, as when the console loses power
static int refuse_from, refuse_to;  // these steps fail
static bool Step() {
  ++calls;
  if (die_at && calls == die_at) _exit(9);
  return calls < refuse_from || calls >= refuse_to;
}
}  // namespace fake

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
static SaveCopies Make() {
  messages.clear();
  return SaveCopies(app, fake::folder, [](const std::string& text) { messages += "  " + text + "\n"; });
}
static void DeleteApp() {
  fs::remove_all(app);
  fs::create_directories(app);
}
static void NewConsole() {
  fs::remove_all(fake::folder);
  fake::calls = fake::die_at = fake::refuse_from = fake::refuse_to = 0;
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

int main() {
  fake::folder = (root / "console").string();
  SaveCopies::test_step = fake::Step;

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
  for (const char* name : {"copy1.sav", "copy2.sav"}) {
    std::fstream file(fs::path(fake::folder) / name, std::ios::in | std::ios::out | std::ios::binary);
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
  fake::refuse_from = fake::calls + 2, fake::refuse_to = fake::refuse_from + 8;  // all but the folder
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
    Check(copies.Update(true) == Result::kWritten && fs::exists(fs::path(fake::folder) / "copy1.sav") && fs::exists(fs::path(fake::folder) / "copy3.sav"),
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
  Check(Make().Begin() == Start::kOff && Saves() == old, "a console with a closed folder leaves the saves alone");

  // The program ends, or a call fails, at every single step of writing the third copy. The second or the third must come back.
  int deaths = 0, refusals = 0, returns = 0;
  for (const bool die : {true, false}) {
    for (int step = 1; step < 200; ++step) {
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
  for (int step = 1; step < 200; ++step) {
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
    std::ostringstream first;
    first << std::ifstream(fs::path(fake::folder) / "copy1.sav", std::ios::binary).rdbuf();
    Check(back || first.str().find(std::string("first\0save", 10)) != std::string::npos, "old saves after a refusal at step " + std::to_string(step) + " of putting back");
  }
  Check(deaths >= 5 && refusals >= 5 && returns >= 8, "enough steps");

  fs::remove_all(root);
  std::printf("save_copies: %d checks, %d failed, ended at %d steps, refused at %d and %d\n", checks, failed, deaths, refusals, returns);
  return failed != 0;
}

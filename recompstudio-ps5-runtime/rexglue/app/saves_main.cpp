// SPDX-License-Identifier: GPL-3.0-or-later
// Saves test: checks save_copies.cpp on a console, without a game. The person starts it, deletes the app, installs the same .pkg and starts it
// again. Messages on the screen say what to do and what came out, and test.log has the steps.
#include "save_copies.h"
#include "shell.h"

#include <fstream>
#include <sstream>

namespace {

const std::string kSave = DATA_FOLDER "/user/B13EBABEBABEBABE/00000000/00000001/TEST/save.dat";

/// A made-up save of 3 MB that can be recognized. It starts with its number.
std::string MakeSave(int number) {
  std::string text = std::to_string(number) + "\n";
  for (uint32_t value = static_cast<uint32_t>(number); text.size() < (3u << 20);) text += static_cast<char>((value = value * 1664525 + 1013904223) >> 24);
  return text;
}
std::string ReadSave() {
  std::ostringstream text;
  text << std::ifstream(kSave, std::ios::binary).rdbuf();
  return text.str();
}
bool WriteSave(int number) {
  std::error_code error;
  std::filesystem::create_directories(std::filesystem::path(kSave).parent_path(), error);
  std::ofstream file(kSave, std::ios::binary);
  file << MakeSave(number);
  file.close();
  return !file.fail();
}

void Tell(const char* text) {
  Say("RESULT %s", text);
  Notify(text);
}

std::string last_message;

/// With the last message, because the log goes away with the app.
void Fail(const char* text) { Tell(("FAILED: " + std::string(text) + ". " + last_message).c_str()); }

/// Other folders that could keep a copy. Each gets a small file, and after installing again the message says which ones are still there.
const char* const kPlaces[] = {"/data", "/data/homebrew", "/user/data", "/mnt/usb0", "/mnt/usb1", "/mnt/ext0", "/mnt/ext1"};
const std::string kMark = "/xrecomp360-saves-test.txt";
std::string OtherPlaces(std::string& open) {
  std::string kept;
  for (const std::string folder : kPlaces) {
    const std::string path = folder + kMark;
    const bool there = std::ifstream(path).good();
    std::ofstream file(path);
    file << "This file is from the saves test of XRecomp360 and can be deleted.\n";
    file.close();
    Say("Place %s: %s, %s", folder.c_str(), there ? "kept the file" : "no file from before", file.fail() ? "closed to this app" : "open to this app");
    if (!file.fail()) open += " " + folder;
    if (there) kept += (kept.empty() ? "" : ", ") + folder;
  }
  return kept;
}

void Test() {
  using Start = SaveCopies::Start;
  SaveCopies copies(DATA_FOLDER, COPIES_FOLDER, [](const std::string& text) { Say("%s", text.c_str()), last_message = text; });
  const bool installed_again = !std::filesystem::exists(kSave);
  std::string open;
  const std::string kept = OtherPlaces(open);
  const Start start = copies.Begin();
  const std::string found = ReadSave();
  const int number = std::atoi(found.c_str());
  const bool whole = number > 0 && found == MakeSave(number);
  Say("Start %d, save number %d, %s", int(start), number, whole ? "complete" : "not complete");
  if (start == Start::kOff) return Fail(("the folder for the copies is closed. Open to this app:" + open + ". Kept their file: " + kept).c_str());
  if (start == Start::kFailed) return Fail("there is a copy, but it could not be put back");
  if (start != Start::kNothing && !whole) return Fail("the save came back damaged");
  if (start == Start::kNothing && installed_again && !kept.empty()) return Fail(("the copy is gone. These places kept their file: " + kept).c_str());
  if (!WriteSave(number + 1)) return Fail("the app cannot write in its own folder");
  if (copies.Update(true) != SaveCopies::Result::kWritten) return Fail("the copy could not be written");
  if (start == Start::kRestored) {
    for (const std::string folder : kPlaces) unlink((folder + kMark).c_str());
    return Tell("PASSED: the save came back after installing again");
  }
  Tell("Part 1 passed. Now delete this app, install the same .pkg and start it again");
  Tell("If Part 1 comes again after installing again, nothing was kept");
}

}  // namespace

int main() {
  OpenLog("test.log");
  Say("XRecomp360 saves test, build " BUILD_ID);
  WatchForCrashes();
  if (!RunOnDeepStack([](void*) -> void* { return Test(), nullptr; })) Say("The test could not be started.");
  std::this_thread::sleep_for(5s);
  if (log_file) std::fclose(log_file);
  log_file = nullptr;
  return 0;
}

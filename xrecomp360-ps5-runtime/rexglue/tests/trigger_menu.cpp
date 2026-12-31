// SPDX-License-Identifier: GPL-3.0-or-later
// Checks ../app/trigger_menu.h with a made-up clock and pad, and ../app/saved_triggers.h in a new folder. usage: trigger_menu <folder>
#include "../app/saved_triggers.h"

#include <cstdlib>
#include <sys/stat.h>

using namespace std::chrono_literals;
using Menu = TriggerMenu;
namespace fs = std::filesystem;

static void Check(bool good, const std::string& what) {
  if (good) return;
  std::fprintf(stderr, "FAILED: %s\n", what.c_str());
  std::exit(1);
}

/// A pad that is read every 16 ms.
struct Player {
  Menu menu;
  Menu::Clock::time_point now{100s};
  int buzzes = 0, samples = 0;

  /// Returns whether the game saw it.
  bool Hold(uint32_t buttons, std::chrono::milliseconds time = 16ms, int pad = 0, uint8_t l2 = 0, uint8_t r2 = 0) {
    bool seen = false;
    for (const auto end = now + time; now < end; now += 16ms) {
      const auto answer = menu.Read(pad, buttons, l2, r2, now);
      buzzes += answer.try_buzz, samples += answer.try_rumble;
      seen |= !answer.hidden;
    }
    return seen;
  }
  void Tap(uint32_t buttons) { Hold(buttons), Hold(0); }
  void Open() { Tap(Menu::kCombo), Check(menu.is_open(), "opened"); }
  TriggerStrengths Now() { return menu.Now().strengths; }
  int Row() { return menu.Look()->row; }
};

static void CheckCombo() {
  const uint32_t three[] = {Menu::kL1, Menu::kR1, Menu::kTouchPad};
  for (int a = 0; a < 3; ++a) {
    for (int b = 0; b < 3; ++b) {
      if (a == b) continue;
      Player player;
      Check(player.Hold(three[a], 1s) && player.Hold(three[a] | three[b], 5s) && !player.menu.is_open(), "two of them belong to the game, however long");
      Check(!player.Hold(Menu::kCombo) && player.menu.is_open(), "the third opens it in every order, and the game does not see that");
      Check(!player.Hold(Menu::kCombo, 5s) && player.menu.is_open(), "holding them does nothing more");
      Check(!player.Hold(three[b]) && !player.Hold(Menu::kCombo) && player.menu.is_open(), "nor one that is let go and pressed again");
      Check(!player.Hold(0) && !player.Hold(three[a]) && !player.Hold(Menu::kCombo) && !player.menu.is_open(), "the same three close it");
      Check(!player.Hold(Menu::kCombo, 1s) && !player.Hold(three[a], 1s), "the game sees nothing until all are up");
      Check(player.Hold(0) && player.Hold(three[a]), "and then everything again");
      Check(player.Hold(0) && !player.Hold(Menu::kCombo) && player.menu.is_open(), "opened once more");
    }
  }
  Player more;
  Check(!more.Hold(Menu::kCombo | 0x4000 | Menu::kUp) && more.menu.is_open() && more.Row() == 0, "others may be down too");
  Player system;
  Check(system.Hold(0x80000001) && !system.Hold(Menu::kCombo | 1) && system.Hold(0x80000001) == false && system.menu.is_open(), "bits that are no buttons do not matter");
  system.Hold(Menu::kCombo | 1);
  Check(!system.menu.is_open() && system.Hold(1), "nor for letting go");
}

static void CheckHidden() {
  Player player;
  player.Open();
  for (int bit = 0; bit < 32; ++bit) {
    if ((1u << bit) != Menu::kCircle) Check(!player.Hold(1u << bit, 100ms) && player.menu.is_open(), "the game sees no button while it is open");
  }
  Check(!player.Hold(0, 1s, 0, 255, 255), "nor the triggers");
  Check(player.Hold(0x4000, 1s, 1) && player.Hold(Menu::kCombo, 1s, 1) && player.menu.is_open(), "but it sees the other players");
  Check(!player.Hold(Menu::kCircle, 1s, 0, 200, 0) && !player.menu.is_open(), "Circle closes it, and the game does not see that");
  Check(!player.Hold(0, 1s, 0, 200, 0), "a held trigger is still hidden");
  Check(!player.Hold(0x4000, 1s, 0, 0, 0) && player.Hold(0) && player.Hold(0x4000, 16ms, 0, 200, 0), "until all is up");
  Player held;
  held.Hold(Menu::kCombo | Menu::kCircle);
  Check(held.menu.is_open(), "Circle that was held before does not close it");
  Player second;
  second.Hold(Menu::kCombo, 16ms, 2), second.Hold(0, 16ms, 2);
  second.Hold(Menu::kDown | Menu::kRight, 16ms, 0);
  Check(second.menu.is_open() && second.menu.Now().kind == TriggerKind::kOff, "only the pad that opened it is used");
  second.menu.Gone(1);
  Check(second.menu.is_open(), "another pad may go");
  second.menu.Gone(2);
  Check(!second.menu.is_open() && second.menu.Ask().closed == 1 && second.Hold(0x4000, 16ms, 2), "it closes when its pad is gone, which starts anew");
}

static void CheckMoves() {
  Player player;
  player.Open();
  Check(player.menu.Now().kind == TriggerKind::kOff, "off");
  player.Hold(Menu::kDown, 3s);
  Check(player.Row() == 4, "only the rumble is below while it is off");
  player.Tap(Menu::kRight);
  Check(player.menu.Rumble() == 5 && player.menu.Look()->rumble == 5 && player.menu.Ask().rumble == 5 && player.samples == 1 && player.buzzes == 0 && player.menu.Now().kind == TriggerKind::kOff, "and can be changed and felt");
  player.Hold(Menu::kRight, 5s), player.Hold(0);
  Check(player.menu.Rumble() == 8 && player.samples == 4, "up to 8, and no sample without a change");
  player.Hold(Menu::kLeft, 5s), player.Hold(0);
  Check(player.menu.Rumble() == 0 && player.samples == 12, "down to 0");
  player.Tap(Menu::kRight), player.Tap(Menu::kUp), player.Tap(Menu::kLeft);
  Check(player.Row() == 0 && player.menu.Rumble() == 1 && player.menu.Now().kind == TriggerKind::kOff, "and up again");
  player.Hold(Menu::kRight, 3s), player.Hold(0);
  Check(player.menu.Now() == TriggerChoice{TriggerKind::kPedals, {2, 2, 5}}, "on, with its first strengths, and only one step however long");
  player.Tap(Menu::kDown), player.Tap(Menu::kRight);
  Check(player.Row() == 1 && player.Now() == TriggerStrengths{3, 2, 5}, "the brake");
  player.Tap(Menu::kDown), player.Tap(Menu::kLeft);
  Check(player.Row() == 2 && player.Now() == TriggerStrengths{3, 1, 5} && player.buzzes == 0, "the throttle");
  player.Tap(Menu::kDown), player.Tap(Menu::kRight);
  Check(player.Row() == 3 && player.Now() == TriggerStrengths{3, 1, 6} && player.buzzes == 1, "the buzz, to be felt at once");
  player.Tap(Menu::kDown), player.Tap(Menu::kRight), player.Tap(Menu::kDown);
  Check(player.Row() == 4 && player.menu.Rumble() == 2 && player.buzzes == 1 && player.Now() == TriggerStrengths{3, 1, 6}, "the last row is the rumble, and the triggers do not mind");
  player.Tap(Menu::kUp);
  player.Hold(Menu::kRight, 390ms);
  Check(player.Now().buzz == 7, "one step at first");
  player.Hold(Menu::kRight, 100ms);
  Check(player.Now().buzz == 8, "then more while it is held");
  player.Hold(Menu::kRight, 5s);
  Check(player.Now().buzz == 8 && player.buzzes == 3, "up to 8, and no buzz without a change");
  player.Hold(0), player.Hold(Menu::kLeft, 5s);
  Check(player.Now().buzz == 0 && player.buzzes == 11, "down to 0");
  player.Hold(0, 2s);
  Check(player.Now().buzz == 0, "nothing more when it is up");
  player.Hold(Menu::kUp, 5s), player.Hold(0);
  Check(player.Row() == 0, "back to the first row");
  player.Tap(Menu::kRight);
  Check(player.menu.Now() == TriggerChoice{TriggerKind::kGun, {1, 1, 5}}, "the other feel has its own");
  player.Tap(Menu::kDown), player.Tap(Menu::kRight), player.Tap(Menu::kUp), player.Tap(Menu::kLeft);
  Check(player.menu.Now() == TriggerChoice{TriggerKind::kPedals, {3, 1, 0}}, "and the first one keeps its own");
  player.Tap(Menu::kLeft), player.Tap(Menu::kLeft);
  Check(!player.menu.Now().Any(), "off");
  player.Tap(Menu::kRight);
  Check(player.Now() == TriggerStrengths{3, 1, 0}, "and on again as before");
  Check(player.menu.Rumble() == 2, "the rumble is the same for all of them");
  player.Tap(Menu::kDown), player.Hold(Menu::kRight, 300ms);
  player.menu.Pause(), player.now += 5s;
  player.Hold(Menu::kRight, 1s);
  Check(player.Now().l2 == 4, "the system's menu ends a held button");
  player.Tap(Menu::kCombo);
  const auto news = player.menu.Ask();
  Check(!player.menu.Look() && news.opened == 1 && news.closed == 1 && news.setting.Now() == TriggerChoice{TriggerKind::kPedals, {4, 1, 0}}, "closed, with what was chosen");
  player.Open();
  Check(player.Row() == 0, "it begins at the top");
}

static void CheckFile(const fs::path& folder) {
  fs::remove_all(folder);
  const fs::path path = folder / "triggers" / "4D530910.txt";
  std::vector<std::string> said;
  const auto keeper = [&](std::string line) { return SavedTriggers(path, line, [&](const std::string& text) { said.push_back(text); }); };
  const auto write = [&](const std::string& text) { std::ofstream(path, std::ios::binary) << text; };
  const auto read = [&] {
    std::ifstream in(path, std::ios::binary);
    return std::string(std::istreambuf_iterator<char>(in), {});
  };
  using Result = SavedTriggers::Result;
  const TriggerSetting first(*ReadTriggers("pedals.2.1.3"));
  TriggerSetting other = first;
  other.kind = TriggerKind::kGun, other.strengths = {TriggerStrengths{8, 0, 5}, TriggerStrengths{1, 7, 0}};
  {
    auto keep = keeper("pedals.2.1.3");
    Check(keep.Load(first) == first && said.empty() && !fs::exists(folder), "no file, and none is made");
    Check(keep.Save(first) == Result::kSame && !fs::exists(folder), "nothing to save");
    Check(keep.Save(other) == Result::kSaved && keep.Save(other) == Result::kSame && said.empty(), "saved once");
    Check(read() == "XRecomp360 triggers 1\nline pedals.2.1.3\nnow gun\nfeel pedals.8.0.5\nfeel gun.1.7.0\nend\n", "what it holds");
    Check(std::distance(fs::directory_iterator(path.parent_path()), {}) == 1, "nothing else is left there");
    Check(keep.Save(first) == Result::kSaved && keeper("pedals.2.1.3").Load(first) == first && keep.Save(other) == Result::kSaved, "changed back is a change too");
  }
  const std::string good = read();
  Check(keeper("pedals.2.1.3").Load(first) == other && said.size() == 2, "the same line: what was chosen counts");
  TriggerSetting off = other;
  off.kind = TriggerKind::kOff;
  Check(ReadTriggerFile(WriteTriggerFile(off, "off"))->setting == off, "off keeps the strengths");
  Check(ReadTriggerFile(WriteTriggerFile(off, "something = else"))->line == "something = else", "any line");
  // Another line of a new .pkg or an update. Then the old choice is gone for good.
  Check(keeper("pedals.2.1.4").Load(TriggerSetting(*ReadTriggers("pedals.2.1.4"))).Now().strengths == TriggerStrengths{2, 1, 4} && !fs::exists(path), "another line is newer");
  Check(keeper("pedals.2.1.3").Load(first) == first, "and the old choice does not come back");
  for (size_t size = 0; size < good.size(); ++size) {
    write(good.substr(0, size));
    Check(keeper("pedals.2.1.3").Load(first) == first, "half a file");
  }
  for (const auto& [from, to] : {std::pair{"triggers 1", "triggers 2"}, {"now gun", "now rifle"}, {"now gun", "now "}, {"feel gun.1.7.0", "feel gun.1.9.0"}, {"feel gun.1.7.0", "feel rifle.1.7.0"}, {"feel gun", "feet gun"}, {"end\n", "end\nend"}, {"feel gun.1.7.0", "feel off"}, {"now gun\n", ""}}) {
    std::string bad = good;
    bad.replace(bad.find(from), std::strlen(from), to);
    write(bad);
    Check(!ReadTriggerFile(bad) && keeper("pedals.2.1.3").Load(first) == first, std::string("a file with ") + to);
  }
  write(std::string(10000, 'x')), Check(keeper("pedals.2.1.3").Load(first) == first, "a long file");
  auto after = keeper("pedals.2.1.3");
  Check(after.Load(first) == first && after.Save(other) == Result::kSaved && read() == good, "a damaged file is replaced");
  // The console can refuse to put a file in the place of another one, or to give one another name at all.
  SavedTriggers::rename_file = [](const char* from, const char* to) { return fs::exists(to) ? (errno = EPERM, -1) : ::rename(from, to); };
  Check(after.Save(first) == Result::kSaved && ReadTriggerFile(read())->setting == first, "not in the place of another file");
  SavedTriggers::rename_file = [](const char*, const char*) { return errno = EPERM, -1; };
  Check(after.Save(other) == Result::kSaved && read() == good, "no renaming at all");
  SavedTriggers::rename_file = nullptr;
  Check(std::distance(fs::directory_iterator(path.parent_path()), {}) == 1, "nothing else is left there");
  fs::rename(path, path.string() + ".new");
  Check(keeper("pedals.2.1.3").Load(first) == other, "the program ended just before the new file got its place");
  fs::remove_all(folder);
  std::ofstream(folder) << "a file where the folder should be";
  said.clear();
  Check(after.Save(first) == Result::kFailed && said.size() == 1, "it cannot be written, and says so");
  fs::remove(folder);
  Check(after.Save(first) == Result::kSaved, "the next time it is tried again");
  fs::remove_all(folder);
}

/// Without a line in settings.txt, and the message at the first start.
static void CheckWithoutLine(const fs::path& folder) {
  fs::remove_all(folder);
  const fs::path path = folder / "triggers" / "4D530910.txt", hint = folder / "triggers" / "4D530910.hint";
  std::vector<std::string> said;
  const auto keeper = [&](std::string line) { return SavedTriggers(path, line, [&](const std::string& text) { said.push_back(text); }); };
  using Result = SavedTriggers::Result;
  TriggerSetting on;
  on.kind = TriggerKind::kPedals;
  Check(on.Now().strengths == TriggerStrengths{2, 2, 5}, "the first strengths");
  auto none = keeper("");
  Check(none.IsNew() && none.Load({}).kind == TriggerKind::kOff && said.empty() && !fs::exists(folder), "no line and no file: off, and new");
  Check(none.Remember() && fs::exists(hint) && !keeper("").IsNew() && none.Remember() && said.empty(), "the message comes once");
  Check(none.Save(on) == Result::kSaved && keeper("").Load({}) == on, "what was chosen counts at the next start");
  fs::remove(hint);
  Check(!keeper("").IsNew(), "who has used the overlay needs no message");
  // An older app wrote the line. A new one leaves it, but a project made anew has none.
  const TriggerSetting line(*ReadTriggers("pedals.2.1.3"));
  Check(keeper("pedals.2.1.3").Load(line) == line && !fs::exists(path), "a line that is new counts");
  TriggerSetting gun = line;
  gun.kind = TriggerKind::kGun;
  auto old = keeper("pedals.2.1.3");
  Check(old.Load(line) == line && old.Save(gun) == Result::kSaved && keeper("pedals.2.1.3").Load(line) == gun, "the last change counts");
  auto without = keeper("");
  Check(without.Load({}) == gun, "it still does when the line is gone");
  Check(without.Save(on) == Result::kSaved && keeper("").Load({}) == on && keeper("pedals.2.1.3").Load(line) == on, "and when it comes back");
  Check(keeper("off").Load({}).kind == TriggerKind::kOff, "written by hand it is a change");
  fs::remove_all(folder);
  std::ofstream(folder) << "a file where the folder should be";
  said.clear();
  Check(none.IsNew() && !none.Remember() && said.size() == 1 && none.IsNew(), "it cannot be written, and says so");
  fs::remove(folder);

  HintTime time;
  for (int i = 0; i < 500; ++i) Check(!time.Look(false, 60000), "no picture yet");
  int first = 0, shown = 0;
  for (int i = 1; i < 2000; ++i) {
    // The count of pictures goes back to 0 now and then, and another message comes after nine seconds.
    if (time.Look(i % 7 != 0, i < 90 ? 60000 : (i - 90) * 100)) ++shown, first = first ? first : i;
  }
  Check(shown == 1 && first == 170, "ten seconds after the first picture, eight after another message, and once");
}

static void CheckTitle() {
  Check(OverlayTitle("0.6.1") == "XRecomp360 v0.6.1" && OverlayTitle("0.10.12") == "XRecomp360 v0.10.12", "the version stands after the name");
  for (const char* none : {"", "unknown"}) Check(OverlayTitle(none) == "XRecomp360", "without a version only the name");
}

/// The second page: L1 and R1 go from one to the other, and nothing there changes the triggers.
static void CheckPicture() {
  Player player;
  player.menu.SetPicture({{0, kFxaa, 0}});
  const auto before = player.menu.Ask().setting;
  const auto value = [&](size_t row) { return int(player.menu.Ask().picture.value[row]); };
  player.Open();
  Check(!player.menu.Look()->on_picture, "the triggers come first");
  player.Tap(Menu::kDown), player.Tap(Menu::kR1);
  Check(player.menu.Look()->on_picture && player.Row() == 0, "R1 goes to the picture, at its top");
  player.Tap(Menu::kR1);
  Check(player.menu.Look()->on_picture, "and stays there");
  player.Tap(Menu::kLeft);
  Check(value(kFrames) == 0 && value(kEdges) == kFxaa, "there is nothing before the first");
  for (int i = 1; i < 8; ++i) player.Tap(Menu::kRight), Check(value(kFrames) == std::min(i, 4), "right goes on, and stops at the last");
  player.Tap(Menu::kLeft);
  Check(value(kFrames) == 3, "left goes back");
  player.Tap(Menu::kCross), Check(value(kFrames) == 4, "cross goes on"), player.Tap(Menu::kCross), Check(value(kFrames) == 0, "and from the last to the first");
  for (int i = 0; i < 6; ++i) player.Tap(Menu::kDown);
  Check(player.Row() == Menu::kPictureRows - 1, "down stops at the last row");
  player.Tap(Menu::kCross);
  Check(value(kSharp) == 1 && value(kEdges) == kFxaa && value(kFrames) == 0, "each row is its own");
  Check(player.menu.Ask().setting == before && player.buzzes == 0 && player.samples == 0, "the triggers and the rumble stay as they are");
  player.Tap(Menu::kCircle);
  Check(!player.menu.is_open() && player.menu.Ask().closed == 1 && value(kSharp) == 1, "circle closes it");
  player.Open();
  Check(player.menu.Look()->on_picture && player.Row() == 0, "the page is the same the next time, although L1 opened it");
  player.Tap(Menu::kL1);
  Check(!player.menu.Look()->on_picture, "L1 goes back");
  player.Tap(Menu::kCross);
  Check(player.menu.Ask().picture == PictureChoice{{0, kFxaa, 1}}, "cross does nothing there");
  for (uint8_t frames = 0; frames < 5; ++frames) for (uint8_t edges = 0; edges < 3; ++edges) for (uint8_t sharp = 0; sharp < 2; ++sharp) {
    const PictureChoice choice{{frames, edges, sharp}};
    const std::string text = WritePictureFile(choice);
    Check(ReadPictureFile(text) == choice, "the file comes back");
    for (size_t size = 0; size < text.size(); ++size) Check(!ReadPictureFile(text.substr(0, size)), "half a file is none");
  }
  Check(ReadPictureFile("XRecomp360 picture 1\nsmaa on\nframes on\nsharp on\nedges off\nend\n", {{0, kFxaa, 0}}) == PictureChoice{{0, kFxaa, 1}}, "the first test's file leaves frame generation off");
  // What build 39 of version 0.6.1 wrote, when the blend was the last and not the first.
  for (const auto& [word, name] : {std::pair{"off", "Off"}, {"crux2", "Crux2"}, {"fsr3", "FSR 3 optical flow"}, {"mihawkgen", "MihawkGen"}, {"blend", "Mihawk blend"}}) {
    const auto choice = ReadPictureFile(std::string("XRecomp360 picture 1\ngeneration ") + word + "\nsmoothing fxaa\nsharp off\nend\n");
    Check(choice && std::string_view(kFrameValues[choice->value[kFrames]].name) == name, "a choice stays the same kind in another order");
  }
  Check(std::string_view(kFrameValues[0].word) == "off" && std::string_view(kFrameValues[1].word) == "blend", "the blend comes first after off");
  Check(ReadPictureFile("XRecomp360 picture 1\ngeneration later\nend\n", {{2, 1, 0}}) == PictureChoice{{2, 1, 0}}, "a value of another version");
  Check(!ReadPictureFile("XRecomp360 picture 2\nsharp on\nend\n"), "another kind of file");
}

/// Which readings of the touch pad reach the game as Back.
static void CheckTouch() {
  Player player;
  const auto touches = [&](uint32_t buttons, std::chrono::milliseconds time) {
    int seen = 0;
    for (const auto end = player.now + time; player.now < end; player.now += 16ms) {
      const auto answer = player.menu.Read(0, buttons, 0, 0, player.now);
      Check(!answer.hidden || !answer.touch, "hidden is hidden");
      seen += answer.touch;
    }
    return seen;
  };
  for (const uint32_t second : {Menu::kL1, Menu::kR1}) {
    Check(touches(Menu::kTouchPad, 48ms) == 0 && touches(Menu::kTouchPad | second, 48ms) == 0, "the touch pad first: it waits for the others");
    Check(touches(Menu::kCombo, 1s) == 0 && player.menu.is_open() && touches(0, 1s) == 0, "and the game never gets it");
    Check(touches(Menu::kCombo, 1s) == 0 && !player.menu.is_open(), "closed with the three");
    Check(touches(Menu::kTouchPad, 1s) == 0 && touches(0, 1s) == 0, "whichever is let go last");
  }
  Check(touches(Menu::kL1 | Menu::kR1, 1s) == 0 && touches(Menu::kCombo, 1s) == 0 && touches(0, 1s) == 0, "the touch pad last");
  Check(touches(Menu::kCircle, 1s) == 0 && touches(0, 1s) == 0 && !player.menu.is_open(), "closed with Circle");
  const int held = touches(Menu::kTouchPad, 992ms);
  Check(held == 62 - 8 && touches(0, 1s) == 0, "alone it is Back after a moment, for as long as it is held");
  Check(touches(Menu::kTouchPad, 32ms) == 0 && touches(0, 1s) == 5, "a short press is Back too, long enough to be seen");
  Check(touches(Menu::kTouchPad, 32ms) + touches(0, 32ms) + touches(Menu::kTouchPad, 32ms) + touches(0, 1s) >= 5 && touches(0, 1s) == 0, "nothing stays pressed after two quick ones");
  Check(touches(Menu::kTouchPad | Menu::kL1, 1s) > 40 && touches(0, 1s) == 0, "with one of the others it is Back as well");
  touches(Menu::kTouchPad, 32ms), player.menu.Pause();
  Check(touches(0, 1s) == 0, "the system's own menu ends it");
}

/// The rumble has a file of its own, which the one for the triggers and the line in settings.txt do not touch.
static void CheckRumbleFile(const fs::path& folder) {
  fs::remove_all(folder);
  const fs::path path = folder / "triggers" / "4D530910.txt", own = folder / "triggers" / "4D530910.rumble";
  std::vector<std::string> said;
  const auto keeper = [&](std::string line = "") { return SavedTriggers(path, line, [&](const std::string& text) { said.push_back(text); }); };
  const auto read = [](const fs::path& file) {
    std::ifstream in(file, std::ios::binary);
    return std::string(std::istreambuf_iterator<char>(in), {});
  };
  using Result = SavedTriggers::Result;
  TriggerSetting gun;
  gun.kind = TriggerKind::kGun;
  auto keep = keeper();
  Check(keep.LoadRumble() == 4 && keep.SaveRumble(4) == Result::kSame && !fs::exists(folder) && said.empty(), "4 at first, and no file for it");
  Check(keep.Save(gun) == Result::kSaved, "the triggers");
  const std::string triggers = read(path);
  Check(triggers == "XRecomp360 triggers 1\nline off\nnow gun\nfeel pedals.2.2.5\nfeel gun.1.1.5\nend\n", "byte for byte what the programs from before the rumble wrote and read");
  Check(keeper().LoadRumble() == 4, "a file from before the rumble");
  for (uint8_t strength : {0, 1, 2, 3, 5, 6, 7, 8, 4}) Check(keep.SaveRumble(strength) == Result::kSaved && keep.SaveRumble(strength) == Result::kSame && keeper().LoadRumble() == strength, "each strength comes back");
  Check(keep.SaveRumble(7) == Result::kSaved && read(own) == "XRecomp360 rumble 1\nstrength 7\nend\n" && read(path) == triggers, "the file for the triggers stays as it is");
  Check(!keeper().IsNew() && keeper().Load({}) == gun && said.size() == 1, "and is still read");
  Check(keeper("pedals.2.1.3").Load(TriggerSetting(*ReadTriggers("pedals.2.1.3"))).kind == TriggerKind::kPedals && !fs::exists(path) && keeper("off").LoadRumble() == 7, "another line in settings.txt does not change the rumble");
  const std::string good = read(own);
  const auto broken = [&](const std::string& text) {
    std::ofstream(own, std::ios::binary) << text;
    said.clear();
    return keeper().LoadRumble() == 4 && said.size() == 1;
  };
  for (size_t size = 0; size < good.size(); ++size) Check(broken(good.substr(0, size)), "half a file is 4");
  for (const char* text : {"XRecomp360 rumble 1\nstrength 9\nend\n", "XRecomp360 rumble 1\nstrength -1\nend\n", "XRecomp360 rumble 2\nstrength 7\nend\n", "XRecomp360 rumble 1\nstrength 7\nend\n\n", "7"}) Check(broken(text), "a broken file is 4");
  auto after = keeper();
  after.LoadRumble();
  Check(after.SaveRumble(6) == Result::kSaved && keeper().LoadRumble() == 6, "and is replaced");
  fs::rename(own, own.string() + ".new");
  Check(keeper().LoadRumble() == 6, "the program ended just before the new file got its place");
  fs::remove_all(folder);
  std::ofstream(folder) << "a file where the folder should be";
  said.clear();
  Check(after.SaveRumble(2) == Result::kFailed && said.size() == 1 && said[0].starts_with("Rumble: ") && said[0].find("4D530910.rumble is not written") != std::string::npos, "it cannot be written, and says so");
  fs::remove(folder);
  Check(after.SaveRumble(2) == Result::kSaved, "the next time it is tried again");
  fs::remove_all(folder);
}

int main(int, char** arguments) {
  CheckTouch();
  CheckTitle();
  CheckCombo();
  CheckHidden();
  CheckMoves();
  CheckPicture();
  CheckFile(arguments[1]);
  CheckWithoutLine(arguments[1]);
  CheckRumbleFile(arguments[1]);
  std::puts("trigger menu: all good");
}

// SPDX-License-Identifier: GPL-3.0-or-later
// Checks how the logs of earlier runs move along, with an empty folder as the argument.
#include "../app/log_files.h"
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <map>

using Files = std::map<std::string, std::string>;

static void Check(const std::filesystem::path& folder, const char* what, const Files& before, const Files& wanted) {
  std::filesystem::remove_all(folder);
  std::filesystem::create_directories(folder);
  for (const auto& [name, text] : before) std::ofstream(folder / name) << text;
  MoveLogsAlong((folder / "game.log").string(), 4);
  Files found;
  for (const auto& entry : std::filesystem::directory_iterator(folder)) std::getline(std::ifstream(entry.path()), found[entry.path().filename().string()]);
  if (found == wanted) return;
  std::printf("Wrong: %s\n", what);
  for (const auto& [name, text] : found) std::printf("  %s holds %s\n", name.c_str(), text.c_str());
  std::exit(1);
}

int main(int, char** argv) {
  const std::filesystem::path folder = std::filesystem::path(argv[1]) / "log files";
  Check(folder, "the first run", {}, {});
  Check(folder, "the second run", {{"game.log", "a"}}, {{"game1.log", "a"}});
  Check(folder, "only the oldest goes", {{"game.log", "a"}, {"game1.log", "b"}, {"game2.log", "c"}, {"game3.log", "d"}, {"game4.log", "e"}},
        {{"game1.log", "a"}, {"game2.log", "b"}, {"game3.log", "c"}, {"game4.log", "d"}});
  Check(folder, "logs of an older version", {{"game.log", "a"}, {"game.log.1", "b"}, {"game.log.2", "c"}, {"game.log.3", "d"}, {"game.log.4", "e"}},
        {{"game1.log", "a"}, {"game2.log", "b"}, {"game3.log", "c"}, {"game4.log", "d"}});
  Check(folder, "an older program ran again", {{"game.log", "a"}, {"game.log.1", "?"}, {"game1.log", "b"}}, {{"game1.log", "a"}, {"game2.log", "b"}, {"game.log.1", "?"}});
  Check(folder, "other files stay", {{"game.log", "a"}, {"settings.txt", "x"}, {"game5.log", "y"}}, {{"game1.log", "a"}, {"settings.txt", "x"}, {"game5.log", "y"}});
  std::filesystem::remove_all(folder);
  std::printf("The logs of earlier runs move along\n");
}

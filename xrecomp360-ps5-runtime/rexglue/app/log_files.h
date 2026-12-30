// SPDX-License-Identifier: GPL-3.0-or-later
// The names of the logs of earlier runs. game1.log is the run before game.log, game2.log the one before that.
// They end in .log, because GitHub takes no file that ends in .1.
#pragma once
#include <cstdio>
#include <string>

/// `path` ends in ".log".
inline std::string EarlierLog(const std::string& path, int number) {
  return number ? path.substr(0, path.size() - 4) + std::to_string(number) + ".log" : path;
}

/// Makes room for a new log. Only the oldest of the `keep` earlier logs is replaced.
inline void MoveLogsAlong(const std::string& path, int keep) {
  const auto is_there = [](const std::string& name) {
    std::FILE* const file = std::fopen(name.c_str(), "r");
    return file && (std::fclose(file), true);
  };
  // Up to version 0.6.0 they were game.log.1 and so on. They get their new names only while there is no log with such a name.
  // Later nobody could tell which one is newer, for example after an older program ran again, so then they stay as they are.
  bool is_first = true;
  for (int i = 1; i <= keep; ++i) is_first = is_first && !is_there(EarlierLog(path, i));
  for (int i = 1; is_first && i <= keep; ++i) std::rename((path + "." + std::to_string(i)).c_str(), EarlierLog(path, i).c_str());
  for (int i = keep; i > 0; --i) std::rename(EarlierLog(path, i - 1).c_str(), EarlierLog(path, i).c_str());
}

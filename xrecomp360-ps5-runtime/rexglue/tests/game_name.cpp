// SPDX-License-Identifier: GPL-3.0-or-later
// Checks the line of game.log that names the game.
#include "../app/game_name.h"
#include <cstdlib>

static void Check(const std::string& line, std::string_view wanted) {
  if (line != wanted) std::printf("\"%s\" is wrong\n", line.c_str()), std::exit(1);
}

int main() {
  Check(GameLine("Example Game - Part Two", 0x4D5307E7), "Game: Example Game - Part Two, title ID 4D5307E7");
  Check(GameLine("", 0x0A5307E7), "Game: title ID 0A5307E7");
  Check(GameLine("100% a\nb", 0), "Game: 100% a b, title ID unknown");
  Check(GameLine(std::string(199, 'a') + "\xC3\xA9 and more", 1), "Game: " + std::string(199, 'a') + ", title ID 00000001");
  std::printf("game.log names the game\n");
}

// SPDX-License-Identifier: GPL-3.0-or-later
// The line of game.log that says which game this is. The name in the first line is the short one of the ReXGlue project, which several games can share.
#pragma once
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <string>
#include <string_view>

/// The title is what the app gave as LOG_TITLE. It is empty when the only name was that of a folder, and then the title id has to do.
inline std::string GameLine(std::string_view title, uint32_t title_id) {
  constexpr size_t kMost = 200;
  size_t end = std::min(title.size(), kMost);
  while (end && end < title.size() && (static_cast<unsigned char>(title[end]) & 0xC0) == 0x80) --end;  // never half a letter
  std::string text = "Game: ";
  for (const char c : title.substr(0, end)) text += static_cast<unsigned char>(c) < ' ' || c == 0x7F ? ' ' : c;
  if (end) text += ", ";
  char id[32];
  if (title_id) std::snprintf(id, sizeof id, "title ID %08X", unsigned(title_id));
  else std::snprintf(id, sizeof id, "title ID unknown");
  return text + id;
}

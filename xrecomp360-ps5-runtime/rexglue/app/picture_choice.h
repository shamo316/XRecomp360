// SPDX-License-Identifier: GPL-3.0-or-later
// What the second page of the overlay switches: the sharper picture and the smoother edges. Here is only what is chosen and the small
// file that keeps it, see trigger_menu.h and game_main.cpp.
#pragma once
#include <array>
#include <optional>
#include <string>
#include <string_view>

struct PictureSwitch {
  const char* name;  // on the screen
  const char* word;  // in the file
};
inline constexpr std::array<PictureSwitch, 2> kPictureSwitches = {{{"Sharper picture", "sharp"}, {"Smoother edges", "edges"}}};
enum PictureSwitchPlace { kSharp, kEdges };

struct PictureChoice {
  std::array<bool, kPictureSwitches.size()> on{};
  bool operator==(const PictureChoice&) const = default;
};

inline std::string WritePictureFile(const PictureChoice& choice) {
  std::string text = "XRecomp360 picture 1\n";
  for (size_t i = 0; i < choice.on.size(); ++i) text += std::string(kPictureSwitches[i].word) + (choice.on[i] ? " on\n" : " off\n");
  return text + "end\n";
}
/// Nothing if it is not a whole file of this kind. Lines that this version does not know are left out, and what has no line stays as in choice.
inline std::optional<PictureChoice> ReadPictureFile(std::string_view text, PictureChoice choice = {}) {
  constexpr std::string_view kFirst = "XRecomp360 picture 1\n", kLast = "end\n";
  if (!text.starts_with(kFirst) || !text.ends_with("\nend\n")) return std::nullopt;
  for (text.remove_prefix(kFirst.size()); text != kLast;) {
    const size_t end = text.find('\n');
    if (end == text.npos) return std::nullopt;
    const std::string_view line = text.substr(0, end);
    text.remove_prefix(end + 1);
    for (size_t i = 0; i < choice.on.size(); ++i) {
      if (line == std::string(kPictureSwitches[i].word) + " on") choice.on[i] = true;
      if (line == std::string(kPictureSwitches[i].word) + " off") choice.on[i] = false;
    }
  }
  return choice;
}
inline std::string DescribePicture(const PictureChoice& choice) {
  std::string text;
  for (size_t i = 0; i < choice.on.size(); ++i) text += (i ? ", " : "") + std::string(kPictureSwitches[i].name) + (choice.on[i] ? " on" : " off");
  return text;
}

// SPDX-License-Identifier: GPL-3.0-or-later
// What the second page of the overlay changes: frame generation, the smoother edges and the sharper picture. Here is only what is chosen and the small file
// that keeps it, see trigger_menu.h and game_main.cpp.
#pragma once
#include <algorithm>
#include <array>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <string_view>

struct PictureValue {
  const char* name;  // on the screen
  const char* word;  // in the file
};
struct PictureRow {
  const char* name;
  const char* word;
  std::span<const PictureValue> values;  // the first is off
  bool IsSwitch() const { return values.size() == 2; }
};
// In the order of FrameMethod in effects/picture_effects.h. The file has the words, so another order keeps what was chosen.
inline constexpr PictureValue kFrameValues[] = {{"Off", "off"}, {"Mihawk blend", "blend"}, {"Crux2", "crux2"}, {"FSR 3 optical flow", "fsr3"}, {"MihawkGen", "mihawkgen"}};
inline constexpr PictureValue kEdgeValues[] = {{"Off", "off"}, {"FXAA", "fxaa"}, {"SMAA", "smaa"}};
inline constexpr PictureValue kSwitchValues[] = {{"Off", "off"}, {"On", "on"}};
// "frames" and "edges" were the words of the first test, where each was only on or off. They are not used again.
inline constexpr std::array<PictureRow, 3> kPictureRowsAll = {{{"Frame generation", "generation", kFrameValues}, {"Smoother edges", "smoothing", kEdgeValues}, {"Sharper picture", "sharp", kSwitchValues}}};
enum PictureRowPlace { kFrames, kEdges, kSharp };
enum PictureEdges : uint8_t { kNoEdges, kFxaa, kSmaa };

struct PictureChoice {
  std::array<uint8_t, kPictureRowsAll.size()> value{};
  bool operator==(const PictureChoice&) const = default;
  /// One further, or one back. It stops at both ends.
  void Step(size_t row, int step) { value[row] = uint8_t(std::clamp(value[row] + step, 0, int(kPictureRowsAll[row].values.size()) - 1)); }
  /// One further, and after the last comes the first.
  void Next(size_t row) { value[row] = uint8_t((value[row] + 1) % kPictureRowsAll[row].values.size()); }
};

inline std::string WritePictureFile(const PictureChoice& choice) {
  std::string text = "XRecomp360 picture 1\n";
  for (size_t i = 0; i < choice.value.size(); ++i) text += std::string(kPictureRowsAll[i].word) + " " + kPictureRowsAll[i].values[choice.value[i]].word + "\n";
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
    for (size_t i = 0; i < choice.value.size(); ++i) {
      const auto& values = kPictureRowsAll[i].values;
      for (size_t value = 0; value < values.size(); ++value) {
        if (line == std::string(kPictureRowsAll[i].word) + " " + values[value].word) choice.value[i] = uint8_t(value);
      }
    }
  }
  return choice;
}
inline std::string DescribePicture(const PictureChoice& choice) {
  std::string text;
  for (size_t i = 0; i < choice.value.size(); ++i) text += (i ? ", " : "") + std::string(kPictureRowsAll[i].name) + ": " + kPictureRowsAll[i].values[choice.value[i]].name;
  return text;
}

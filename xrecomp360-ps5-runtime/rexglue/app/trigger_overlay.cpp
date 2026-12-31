// SPDX-License-Identifier: GPL-3.0-or-later
// Draws trigger_menu.h with the same means as ReXGlue's own prompts. It stands in the lower left corner, away from the middle of the picture.
#include "trigger_overlay.h"

#include <atomic>
#include <cstring>
#include <utility>

#include <imgui.h>

#include <rex/ui/ui_system.h>

#include "effects/picture_effects.h"
#include "trigger_menu.h"

namespace {

std::atomic<bool> shown = false;

class TriggerOverlay final : public rex::ui::DialogBase {
 public:
  TriggerOverlay(const TriggerMenu& menu, std::string title) : menu_(menu), title_(std::move(title)) { shown = true; }
  ~TriggerOverlay() override { shown = false; }

  bool Draw(ImGuiIO& io) override {
    const auto view = menu_.Look();
    if (!view) return false;
    const float unit = io.DisplaySize.y / 1080;  // of a picture with 1080 lines
    const ImVec2 size{620 * unit, 454 * unit}, place{64 * unit, io.DisplaySize.y - size.y - 64 * unit};
    ImGui::SetNextWindowPos(place);
    ImGui::SetNextWindowSize(size);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowMinSize, ImVec2(1, 1));
    if (ImGui::Begin("###triggers", nullptr, ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_NoBackground | ImGuiWindowFlags_NoInputs | ImGuiWindowFlags_NoSavedSettings |
                                                 ImGuiWindowFlags_NoFocusOnAppearing | ImGuiWindowFlags_NoNav | ImGuiWindowFlags_NoMove)) {
      ImFont* font = nullptr;
      for (ImFont* one : io.Fonts->Fonts) {
        if (!one->Sources.empty() && std::strcmp(one->Sources[0]->Name, "Prompt") == 0) font = one;
      }
      ImGui::PushFont(font, 30 * unit);
      ImDrawList& list = *ImGui::GetWindowDrawList();
      Frame(list, place, size, unit, *view);
      if (view->on_picture) Picture(list, place, size, unit, *view);
      else Triggers(list, place, size, unit, *view);
      ImGui::PopFont();
    }
    ImGui::End();
    ImGui::PopStyleVar();
    return true;
  }

 private:
  // Only the panel lets a little of the game through, so white letters and bright pictures behind it stay dark. All that stands on it is solid.
  static constexpr ImU32 kBack = IM_COL32(12, 13, 16, 230), kBand = IM_COL32(41, 41, 44, 255), kText = IM_COL32(242, 243, 245, 255), kSoft = IM_COL32(158, 163, 171, 255),
                         kDim = IM_COL32(104, 108, 115, 255), kFull = IM_COL32(205, 208, 213, 255), kChosen = IM_COL32(0x4C, 0xC2, 0x6B, 255), kEmpty = IM_COL32(52, 53, 55, 255), kChosenEmpty = IM_COL32(76, 76, 79, 255);

  static void Text(ImDrawList& list, float x, float middle, ImU32 color, const char* text, float size = 0) {
    if (!size) size = ImGui::GetFontSize();
    list.AddText(ImGui::GetFont(), size, ImVec2(x, middle - size / 2), color, text);
  }

  /// What both pages have: the ground, the title, their names and the last line.
  void Frame(ImDrawList& list, ImVec2 at, ImVec2 size, float unit, const TriggerMenu::View& view) const {
    const float left = at.x + 28 * unit, right = at.x + size.x - 28 * unit;
    list.AddRectFilled(at, ImVec2(at.x + size.x, at.y + size.y), kBack, 16 * unit);
    // The font has no bold letters, so these are drawn twice.
    for (const float more : {0.0f, 0.9f}) Text(list, left + more * unit, at.y + 44 * unit, IM_COL32_WHITE, title_.c_str(), 36 * unit);
    const char* const pages = "L1 / R1";
    Text(list, right - Wide(pages, 22 * unit), at.y + 44 * unit, kSoft, pages, 22 * unit);
    float x = left;
    for (const bool picture : {false, true}) {
      const char* const name = picture ? "Picture" : "Triggers and rumble";
      const float wide = Wide(name, 26 * unit);
      const bool here = picture == view.on_picture;
      Text(list, x, at.y + 84 * unit, here ? kText : kDim, name, 26 * unit);
      if (here) list.AddRectFilled(ImVec2(x, at.y + 101 * unit), ImVec2(x + wide, at.y + 104 * unit), kChosen);
      x += wide + 36 * unit;
    }
    Text(list, left, at.y + size.y - 30 * unit, kSoft, view.on_picture ? "D-pad or Cross: change    Circle: close and save" : "D-pad: change    Circle: close and save", 22 * unit);
  }
  static float Wide(const char* text, float size) { return ImGui::GetFont()->CalcTextSizeA(size, 1e6f, 0, text).x; }

  /// The second page. Below the rows is what they lead to, measured each second.
  void Picture(ImDrawList& list, ImVec2 at, ImVec2 size, float unit, const TriggerMenu::View& view) const {
    const float left = at.x + 28 * unit, right = at.x + size.x - 28 * unit, high = 56 * unit;
    for (int row = 0; row < TriggerMenu::kPictureRows; ++row) {
      const float top = at.y + 114 * unit + row * high, middle = top + high / 2;
      const PictureRow& what = kPictureRowsAll[size_t(row)];
      const uint8_t value = view.picture.value[size_t(row)];
      const bool chosen = row == view.row, works = value == 0 || (row == kFrames ? effect_report.works[value].load() : row != kEdges || value != kSmaa || effect_report.smaa_works);
      if (chosen) list.AddRectFilled(ImVec2(at.x + 12 * unit, top + 2 * unit), ImVec2(at.x + size.x - 12 * unit, top + high - 2 * unit), kBand, 10 * unit);
      Text(list, left, middle, kText, what.name);
      const char* const name = what.values[value].name;
      if (what.IsSwitch()) {
        const float knob = right - 72 * unit, half = 15 * unit;
        Text(list, knob - 18 * unit - Wide(name, 30 * unit), middle, kText, name);
        list.AddRectFilled(ImVec2(knob, middle - half), ImVec2(right, middle + half), value ? kChosen : chosen ? kChosenEmpty : kEmpty, half);
        list.AddCircleFilled(ImVec2(value ? right - half : knob + half, middle), 11 * unit, kText);
        continue;
      }
      const float wide = Wide(name, 30 * unit), end = right - 30 * unit;
      Text(list, end - wide, middle, !works ? kDim : value ? kChosen : kText, name);
      Arrow(list, end - wide - 26 * unit, middle, -10 * unit, value ? kText : kDim);  // dimmed where there is no more
      Arrow(list, end + 16 * unit, middle, 10 * unit, value + 1u < what.values.size() ? kText : kDim);
      if (!works) Text(list, left, at.y + 298 * unit, kDim, "What is chosen here in grey does not work on this console.", 22 * unit);
    }
    char text[100];
    std::snprintf(text, sizeof text, "Game: %u pictures a second    Screen: %u", picture_rates.game.load(), picture_rates.shown.load());
    Text(list, left, at.y + 330 * unit, kText, text, 24 * unit);
    Text(list, left, at.y + 360 * unit, kDim, "Frame generation: Crux2 by Press5elect, FSR 3 by AMD, MihawkGen by Mihawk", 16 * unit);
    Text(list, left, at.y + 380 * unit, kDim, "SMAA: OGBox by Press5elect. With changes from PSGopher by Press5elect", 16 * unit);
  }

  void Triggers(ImDrawList& list, ImVec2 at, ImVec2 size, float unit, const TriggerMenu::View& view) const {
    const bool off = view.setting.kind == TriggerKind::kOff;
    const TriggerFeelName& feel = kTriggerFeels[off ? 0 : int(view.setting.kind) - 1];
    const TriggerStrengths& strengths = view.setting.strengths[off ? 0 : int(view.setting.kind) - 1];
    const float left = at.x + 28 * unit, right = at.x + size.x - 28 * unit, high = 56 * unit;
    const char* const names[] = {"Mode", feel.l2, feel.r2, "Buzz", "Rumble"};
    const uint8_t values[] = {0, strengths.l2, strengths.r2, strengths.buzz, view.rumble};
    for (int row = 0; row < TriggerMenu::kRows; ++row) {
      const float top = at.y + 114 * unit + row * high, middle = top + high / 2;
      const bool chosen = row == view.row, dim = off && row > 0 && row != TriggerMenu::kRumbleRow;
      if (chosen) list.AddRectFilled(ImVec2(at.x + 12 * unit, top + 2 * unit), ImVec2(at.x + size.x - 12 * unit, top + high - 2 * unit), kBand, 10 * unit);
      const ImU32 color = dim ? kDim : kText;
      Text(list, left, middle, color, names[row]);
      if (row == 0) {
        const char* value = off ? "Off" : feel.name;
        const float wide = ImGui::CalcTextSize(value).x, end = right - 30 * unit;
        Text(list, end - wide, middle, color, value);
        Arrow(list, end - wide - 26 * unit, middle, -10 * unit, off ? kDim : kText);  // dimmed where there is no more
        Arrow(list, end + 16 * unit, middle, 10 * unit, int(view.setting.kind) < kTriggerFeelCount ? kText : kDim);
        continue;
      }
      for (int step = 0; step < 8; ++step) {
        const float x = right - 292 * unit + step * 31 * unit;
        list.AddRectFilled(ImVec2(x, middle - 11 * unit), ImVec2(x + 25 * unit, middle + 11 * unit), step >= values[row] ? (chosen ? kChosenEmpty : kEmpty) : dim ? kDim : chosen ? kChosen : kFull, 4 * unit);
      }
      const char number[] = {char('0' + values[row]), 0};
      Text(list, right - ImGui::CalcTextSize(number).x, middle, color, number);
    }
  }

  static void Arrow(ImDrawList& list, float x, float y, float way, ImU32 color) {
    const float half = way < 0 ? -way : way;
    if (way < 0) list.AddTriangleFilled(ImVec2(x + half, y - half), ImVec2(x, y), ImVec2(x + half, y + half), color);
    else list.AddTriangleFilled(ImVec2(x, y - half), ImVec2(x, y + half), ImVec2(x + half, y), color);
  }

  const TriggerMenu& menu_;
  const std::string title_;
};

}  // namespace

std::unique_ptr<rex::ui::IDialog> MakeTriggerOverlay(const TriggerMenu& menu, std::string title) { return std::make_unique<TriggerOverlay>(menu, std::move(title)); }
bool IsTriggerOverlayShown() { return shown; }
PictureRates picture_rates;

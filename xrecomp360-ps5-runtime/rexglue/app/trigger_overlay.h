// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <atomic>
#include <memory>
#include <string>

namespace rex::ui {
class IDialog;
}
class TriggerMenu;

/// Draws the menu over the game's picture until it is closed, with title at its top. ReXGlue only draws anything there while such a dialog exists.
std::unique_ptr<rex::ui::IDialog> MakeTriggerOverlay(const TriggerMenu& menu, std::string title);
/// Whether one exists.
bool IsTriggerOverlayShown();

/// Pictures of the last second, for its second page.
struct PictureRates {
  std::atomic<unsigned> game = 0, shown = 0;
};
extern PictureRates picture_rates;

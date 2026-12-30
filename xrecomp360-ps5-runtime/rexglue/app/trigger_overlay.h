// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <memory>

namespace rex::ui {
class IDialog;
}
class TriggerMenu;

/// Draws the menu over the game's picture until it is closed. ReXGlue only draws anything there while such a dialog exists.
std::unique_ptr<rex::ui::IDialog> MakeTriggerOverlay(const TriggerMenu& menu);
/// Whether one exists.
bool IsTriggerOverlayShown();

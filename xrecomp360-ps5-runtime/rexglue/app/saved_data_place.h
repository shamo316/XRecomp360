// SPDX-License-Identifier: GPL-3.0-or-later
// Copies of the saves in the console's own saved data. They show in its list of saved games under the name of the game.
// A thread of its own makes the calls. If one never returns, this place is given up and the game goes on.
#pragma once
#include "save_copies.h"

class SavedDataPlace : public SavePlace {
 public:
  SavedDataPlace(std::string title, SaveReport report);
  ~SavedDataPlace() override;
  const char* name() const override { return "the PS5's saved data"; }
  bool Open() override;
  SaveEntry Read(int entry, SaveBytes* body) override;
  bool Write(int entry, const SaveInfo& info, const std::shared_ptr<const SaveBytes>& body) override;
  /// How long a step may take. The test shortens it.
  static inline int patience_ms = 30000;

 private:
  struct Shared;
  bool Run(std::function<void(Shared&)> work);
  std::shared_ptr<Shared> shared_;
  bool stuck_ = false;
};

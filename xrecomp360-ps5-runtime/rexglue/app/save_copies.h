// SPDX-License-Identifier: GPL-3.0-or-later
// Keeps copies of a game's saves in places of the console that stay when the game is deleted: the console's own saved data, which shows in
// its list of saved games (saved_data_place.h), and a folder in /data (FolderPlace).
//
// The game goes on reading and writing its saves in the app's own folder (/download0). The console removes that folder together with the
// game. So the copies are written after each change, and put back at the start when the folder has no saves, as after a new installation.
//
// A copy is one file. In each place two of them take turns, so the last good copy is never the one that is replaced. Each has a checksum
// and is read again after writing. Copies belong to the installation whose saves they hold: when they could not be read at the start, or
// are from another installation, two other entries are used and the old ones stay as they are.
#pragma once
#include <cstdint>
#include <filesystem>
#include <functional>
#include <memory>
#include <string>
#include <vector>

using SaveBytes = std::vector<uint8_t>;
using SaveReport = std::function<void(const std::string&)>;

struct SaveInfo {
  uint64_t owner = 0, number = 0, time = 0, checksum = 0;
  bool operator==(const SaveInfo&) const = default;
};
enum class SaveState { kMissing, kGood, kDamaged, kRefused };
struct SaveEntry {
  SaveState state = SaveState::kRefused;
  SaveInfo info;
};

/// Somewhere copies can be, with numbered entries from 0.
class SavePlace {
 public:
  virtual ~SavePlace() = default;
  virtual const char* name() const = 0;
  virtual bool Open() = 0;  // false: this place cannot be used now
  virtual SaveEntry Read(int entry, SaveBytes* body) = 0;
  virtual bool Write(int entry, const SaveInfo& info, const std::shared_ptr<const SaveBytes>& body) = 0;
};

class FolderPlace : public SavePlace {
 public:
  FolderPlace(std::filesystem::path folder, SaveReport report) : folder_(std::move(folder)), report_(std::move(report)) {}
  const char* name() const override { return "/data"; }
  bool Open() override;
  SaveEntry Read(int entry, SaveBytes* body) override;
  bool Write(int entry, const SaveInfo& info, const std::shared_ptr<const SaveBytes>& body) override;
  /// For the test: asked before each step, which fails if it answers false.
  static inline bool (*test_step)() = nullptr;

 private:
  std::filesystem::path PathOf(int entry, const char* ending = ".sav") const;
  std::filesystem::path folder_;
  SaveReport report_;
};

/// The file of a copy, also used by saved_data_place.cpp. ReadCopy leaves the reason in errno when it answers kRefused. progress is called
/// for each part.
SaveEntry ReadCopy(const std::filesystem::path& path, SaveBytes* body, const std::function<void()>& progress = {});
bool WriteCopy(const std::filesystem::path& path, const SaveInfo& info, const SaveBytes& body, const std::function<void()>& progress = {});
uint64_t SizeOfCopy(const SaveBytes& body);

/// The title id in the header of an Xbox 360 program, or 0.
uint32_t ReadTitleId(const std::filesystem::path& xex);

class SaveCopies {
 public:
  /// The saves are in root/user. The file root/saves-id tells which installation they belong to. The first place counts first. The folders in
  /// older are only read, when no place has a copy: they are from other installations of the same game.
  SaveCopies(std::filesystem::path root, std::vector<std::shared_ptr<SavePlace>> places, std::vector<std::filesystem::path> older, SaveReport report);

  enum class Start { kOff, kNothing, kKept, kRestored, kFailed };
  /// Before the game starts. kKept: the folder has saves, which always win over a copy. kFailed: there may be copies that cannot be read.
  Start Begin();
  enum class Result { kUnchanged, kWaiting, kWritten, kFailed };
  /// Call it every few seconds. Writes copies when the saves have changed and then stayed the same between two calls, or at once with now.
  /// kFailed: no place has the saves as they are now.
  Result Update(bool now = false);
  uint64_t number() const { return number_; }  // of the newest copy
  /// Whether this place is without a copy of the saves because of an error.
  bool Failing(size_t place) const { return !stores_[place].on || stores_[place].failures > 0; }

 private:
  static constexpr int kPairs = 4;
  struct Store {
    std::shared_ptr<SavePlace> place;
    bool on = false;
    int pair = -1, newest = 0;  // newest is 0 or 1 within the pair
    uint64_t number = 0, checksum = 0, written = 0;  // written is a fingerprint
    int failures = 0, pause = 0;
    SaveEntry entries[2 * kPairs];
  };

  std::vector<std::filesystem::path> List(bool& good, uint64_t* fingerprint) const;
  bool Pack(SaveBytes& body, bool& empty) const;
  bool Unpack(const SaveBytes& body) const;
  bool HasSaves() const;
  bool PutBack(const SaveBytes& body, uint64_t owner);
  Start PutBackNewest();
  bool ChoosePair(Store& store) const;
  uint64_t ReadOwner() const;
  bool WriteOwner(uint64_t owner) const;
  void Say(const char* format, ...) const __attribute__((format(printf, 2, 3)));

  std::filesystem::path root_, saves_;
  std::vector<Store> stores_;
  std::vector<std::filesystem::path> older_;
  SaveReport report_;
  uint64_t owner_ = 0, number_ = 0, seen_ = 0;
};

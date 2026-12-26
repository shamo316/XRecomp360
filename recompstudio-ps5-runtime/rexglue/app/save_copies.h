// SPDX-License-Identifier: GPL-3.0-or-later
// Keeps a copy of a game's saves in a folder of the console that stays when the game is deleted (/data/xrecomp360/saves).
//
// The game goes on reading and writing its saves in the app's own folder (/download0). The console removes that folder together with the
// game. So the copy is written after each change, and put back at the start when the folder has no saves, as after a new installation.
//
// A copy is one file. Two of them take turns, so the last good copy is never the one that is replaced. Each has a checksum and is read
// again before it takes its place. Copies belong to the installation whose saves they hold: when they could not be read at the start, or
// are from another installation, two other files are used and the old ones stay as they are.
//
// The console's own saved data was tried first. Its functions are not there for our apps: they were linked, and their addresses were 0.
#pragma once
#include <cstdint>
#include <filesystem>
#include <functional>
#include <string>
#include <vector>

class SaveCopies {
 public:
  using Report = std::function<void(const std::string&)>;
  /// The saves are in root/user. The file root/saves-id tells which installation they belong to.
  SaveCopies(std::filesystem::path root, std::filesystem::path copies, Report report);

  enum class Start { kOff, kNothing, kKept, kRestored, kFailed };
  /// Before the game starts. kKept: the folder has saves, which always win over a copy. kFailed: there may be copies that cannot be read.
  Start Begin();
  enum class Result { kUnchanged, kWaiting, kWritten, kFailed };
  /// Call it every few seconds. Writes a copy when the saves have changed and then stayed the same between two calls, or at once with now.
  Result Update(bool now = false);
  uint64_t number() const { return number_; }  // of the newest copy
  /// For the test: asked before each step in the folder of the copies, which fails if it answers false.
  static inline bool (*test_step)() = nullptr;

 private:
  struct Info {
    uint64_t owner = 0, number = 0, time = 0, checksum = 0;
  };
  enum class State { kMissing, kGood, kDamaged, kRefused };
  struct Entry {
    State state = State::kRefused;
    Info info;
  };
  static constexpr int kPairs = 4;

  std::vector<std::filesystem::path> List(bool& good, uint64_t* fingerprint) const;
  bool Pack(std::vector<uint8_t>& body, bool& empty) const;
  bool Unpack(const std::vector<uint8_t>& body) const;
  bool HasSaves() const;
  Entry Read(int entry, std::vector<uint8_t>* body = nullptr) const;
  Entry ReadFrom(const std::filesystem::path& path, std::vector<uint8_t>* body) const;
  bool Write(int entry, const Info& info, const std::vector<uint8_t>& body);
  std::filesystem::path PathOf(int entry, const char* ending = ".sav") const;
  bool ChoosePair();
  uint64_t ReadOwner() const;
  bool WriteOwner(uint64_t owner) const;
  void Say(const char* format, ...) const __attribute__((format(printf, 2, 3)));

  std::filesystem::path root_, saves_, copies_;
  Report report_;
  bool on_ = false;
  int pair_ = -1, newest_ = 0;  // newest_ is 0 or 1 within the pair
  uint64_t owner_ = 0, number_ = 0, checksum_ = 0;
  uint64_t seen_ = 0, written_ = 0;  // fingerprints
  int failures_ = 0, pause_ = 0;
  Entry entries_[2 * kPairs];
};

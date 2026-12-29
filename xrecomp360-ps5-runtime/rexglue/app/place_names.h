// SPDX-License-Identifier: GPL-3.0-or-later
// Finds the name of a place in the program, in the file that tools/place_names.py makes. It only calls open, pread and close and takes no
// memory, so that a crash can be described with it.
#pragma once
#include <fcntl.h>
#include <unistd.h>

#include <algorithm>
#include <cstdint>
#include <cstring>

class PlaceNames {
 public:
  explicit PlaceNames(const char* path) : file_(open(path, O_RDONLY)) {
    struct {
      char kind[4];
      uint32_t count;
    } head{};
    if (file_ >= 0 && pread(file_, &head, sizeof head, 0) == sizeof head && std::memcmp(head.kind, "XRN1", 4) == 0) count_ = head.count;
  }
  ~PlaceNames() {
    if (file_ >= 0) close(file_);
  }
  PlaceNames(const PlaceNames&) = delete;
  PlaceNames& operator=(const PlaceNames&) = delete;

  /// The function that holds this distance from the start of the program, and how far into it that is. Null if it is not known.
  /// The text stays until the next call.
  const char* Find(uint64_t place, uint64_t& into) {
    uint32_t low = 0, high = count_;  // the first entry behind the place
    Entry entry{};
    while (low < high) {
      const uint32_t middle = low + (high - low) / 2;
      if (!Read(middle, entry)) return nullptr;
      if (entry.place <= place) low = middle + 1;
      else high = middle;
    }
    if (!low || !Read(low - 1, entry)) return nullptr;
    const ssize_t size = pread(file_, name_, sizeof name_ - 1, off_t(8 + uint64_t(count_) * sizeof(Entry) + entry.name));
    if (size <= 0) return nullptr;
    name_[size] = 0;
    into = place - entry.place;
    return name_;
  }

 private:
  struct Entry {
    uint32_t place, name;
  };
  bool Read(uint32_t index, Entry& entry) const { return pread(file_, &entry, sizeof entry, off_t(8 + uint64_t(index) * sizeof entry)) == sizeof entry; }

  int file_;
  uint32_t count_ = 0;
  char name_[160];
};

// SPDX-License-Identifier: GPL-3.0-or-later
#include "save_copies.h"

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <system_error>

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

// Weak, so that a console without it is noticed: a missing function has the address 0 there.
extern "C" [[gnu::weak]] int chmod(const char*, mode_t);

namespace fs = std::filesystem;
namespace {

constexpr char kMagic[8] = {'X', 'R', '3', '6', '0', 'S', 'A', 'V'};
constexpr uint64_t kVersion = 1, kFolder = ~uint64_t{0};
constexpr uint64_t kMostBytes = uint64_t{400} << 20;  // of all saves. Larger ones stay without a copy

struct Header {
  char magic[8];
  uint64_t version, owner, number, time, size, checksum, own_checksum;
};

uint64_t Hash(const void* data, size_t size, uint64_t hash = 14695981039346656037u) {
  const auto* bytes = static_cast<const uint8_t*>(data);
  for (size_t i = 0; i < size; ++i) hash = (hash ^ bytes[i]) * 1099511628211u;
  return hash;
}
uint64_t OwnChecksum(const Header& header) { return Hash(&header, offsetof(Header, own_checksum)); }

/// Reads or writes everything, also when a call handles only a part.
bool ReadAll(int file, void* data, size_t size) {
  for (auto* at = static_cast<uint8_t*>(data); size;) {
    const ssize_t done = read(file, at, std::min<size_t>(size, 1 << 20));
    if (done < 0 && errno == EINTR) continue;
    if (done <= 0) return false;
    at += done, size -= static_cast<size_t>(done);
  }
  return true;
}
bool WriteAll(int file, const void* data, size_t size) {
  for (auto* at = static_cast<const uint8_t*>(data); size;) {
    const ssize_t done = write(file, at, std::min<size_t>(size, 1 << 20));
    if (done < 0 && errno == EINTR) continue;
    if (done <= 0) return false;
    at += done, size -= static_cast<size_t>(done);
  }
  return true;
}
bool WriteFile(const fs::path& path, std::initializer_list<std::pair<const void*, size_t>> parts) {
  const int file = open(path.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0666);
  if (file < 0) return false;
  bool good = true;
  for (const auto& [data, size] : parts) good = good && WriteAll(file, data, size);
  int error = errno;
  if (good && fsync(file) != 0 && errno != EINVAL && errno != ENOTSUP) good = false, error = errno;
  if (close(file) != 0 && good) good = false, error = errno;
  errno = error;
  return good;
}

/// What is not a save: what ReXGlue can make again, and extra content, which is on the discs.
bool IsLeftOut(const fs::path& path) {
  for (const fs::path& part : path) {
    if (part == "00000002") return true;
  }
  return !path.empty() && (*path.begin() == "cache" || *path.begin() == "console_history.txt");
}

template <typename T>
void Add(std::vector<uint8_t>& body, const T& value) {
  const auto* bytes = reinterpret_cast<const uint8_t*>(&value);
  body.insert(body.end(), bytes, bytes + sizeof value);
}
template <typename T>
bool Take(const std::vector<uint8_t>& body, size_t& at, T& value) {
  if (body.size() - at < sizeof value) return false;
  std::memcpy(&value, body.data() + at, sizeof value);
  at += sizeof value;
  return true;
}

/// Every game writes into the folder above, and a game that is installed again must still be able to write its own.
void OpenToAll(const fs::path& path, mode_t mode) {
  const auto change = &chmod;
  if (change) [[maybe_unused]] const int result = change(path.c_str(), mode);
}

bool Step() { return !SaveCopies::test_step || SaveCopies::test_step() || (errno = EIO, false); }

}  // namespace

SaveCopies::SaveCopies(fs::path root, fs::path copies, Report report)
    : root_(std::move(root)), saves_(root_ / "user"), copies_(std::move(copies)), report_(std::move(report)) {}

void SaveCopies::Say(const char* format, ...) const {
  char text[300];
  va_list list;
  va_start(list, format);
  std::vsnprintf(text, sizeof text, format, list);
  va_end(list);
  report_(text);
}

// ---- The saves in the app's folder

/// Files and folders, relative to the saves folder and sorted. The fingerprint changes when a name, a size or a time does.
std::vector<fs::path> SaveCopies::List(bool& good, uint64_t* fingerprint) const {
  std::vector<fs::path> found, open = {fs::path()};
  good = true;
  while (!open.empty()) {
    const fs::path folder = open.back();
    open.pop_back();
    std::error_code error;
    fs::directory_iterator it(folder.empty() ? saves_ : saves_ / folder, error);
    if (error) {
      if (folder.empty() && error == std::errc::no_such_file_or_directory) break;
      good = false;
      break;
    }
    for (const fs::directory_iterator end; !error && it != end; it.increment(error)) {
      const fs::path path = folder / it->path().filename();
      if (IsLeftOut(path)) continue;
      struct stat about{};
      if (stat((saves_ / path).c_str(), &about) != 0) {
        good = false;
        continue;
      }
      if (S_ISDIR(about.st_mode)) open.push_back(path);
      else if (!S_ISREG(about.st_mode)) continue;
      found.push_back(path);
    }
    if (error) good = false;
  }
  std::sort(found.begin(), found.end());
  if (fingerprint) {
    *fingerprint = Hash("", 0);
    for (const fs::path& path : found) {
      struct stat about{};
      if (stat((saves_ / path).c_str(), &about) != 0) good = false;
      const int64_t numbers[] = {S_ISDIR(about.st_mode) ? -1 : int64_t(about.st_size), S_ISDIR(about.st_mode) ? 0 : int64_t(about.st_mtime)};
      *fingerprint = Hash(numbers, sizeof numbers, Hash(path.c_str(), std::strlen(path.c_str()) + 1, *fingerprint));
    }
  }
  return found;
}

bool SaveCopies::HasSaves() const {
  bool good = false;
  for (const fs::path& path : List(good, nullptr)) {
    struct stat about{};
    if (stat((saves_ / path).c_str(), &about) == 0 && S_ISREG(about.st_mode)) return true;
  }
  return !good;  // when the folder cannot be read, nothing may be put into it
}

/// Each entry is the length of its path, its size, the path and the contents.
bool SaveCopies::Pack(std::vector<uint8_t>& body, bool& empty) const {
  uint64_t before = 0, after = 0;
  bool good = false;
  body.clear();
  empty = true;
  for (const fs::path& path : List(good, &before)) {
    struct stat about{};
    const std::string name = path.generic_string();
    if (stat((saves_ / path).c_str(), &about) != 0) return false;
    const bool is_folder = S_ISDIR(about.st_mode);
    const uint64_t size = is_folder ? kFolder : static_cast<uint64_t>(about.st_size);
    if (!is_folder && size > kMostBytes - std::min<uint64_t>(kMostBytes, body.size())) return errno = EFBIG, false;
    Add(body, static_cast<uint64_t>(name.size()));
    Add(body, size);
    body.insert(body.end(), name.begin(), name.end());
    if (is_folder) continue;
    empty = false;
    const size_t at = body.size();
    body.resize(at + size);
    const int file = open((saves_ / path).c_str(), O_RDONLY);
    if (file < 0) return false;
    errno = 0;
    const bool all = ReadAll(file, body.data() + at, size);
    const int error = errno ? errno : EAGAIN;  // shorter than a moment ago
    close(file);
    if (!all) return errno = error, false;
  }
  if (!good) return errno = EIO, false;
  List(good, &after);
  if (good && before != after) errno = EAGAIN;
  return good && before == after;  // the game wrote in between
}

bool SaveCopies::Unpack(const std::vector<uint8_t>& body) const {
  // Checked to the end first, so that nothing is written from a copy that this version cannot read.
  for (const bool write : {false, true}) {
    for (size_t at = 0; at < body.size();) {
      uint64_t length = 0, size = 0;
      if (!Take(body, at, length) || !Take(body, at, size) || length == 0 || length > body.size() - at) return false;
      const fs::path path(std::string(reinterpret_cast<const char*>(body.data()) + at, length));
      at += length;
      if (path.is_absolute() || std::find(path.begin(), path.end(), "..") != path.end()) return false;
      if (size != kFolder && size > body.size() - at) return false;
      if (write) {
        std::error_code error;
        fs::create_directories(size == kFolder ? saves_ / path : (saves_ / path).parent_path(), error);
        if (error) return Say("Saves: the folder %s is not made, %s", path.c_str(), error.message().c_str()), false;
        if (size != kFolder && !WriteFile(saves_ / path, {{body.data() + at, size}})) return Say("Saves: %s is not written, %s", path.c_str(), std::strerror(errno)), false;
      }
      if (size != kFolder) at += size;
    }
  }
  return true;
}

uint64_t SaveCopies::ReadOwner() const {
  uint64_t numbers[2] = {};
  const int file = open((root_ / "saves-id").c_str(), O_RDONLY);
  if (file < 0) return 0;
  const bool good = ReadAll(file, numbers, sizeof numbers) && numbers[1] == Hash(&numbers[0], sizeof numbers[0]);
  close(file);
  return good ? numbers[0] : 0;
}
bool SaveCopies::WriteOwner(uint64_t owner) const {
  const uint64_t numbers[2] = {owner, Hash(&owner, sizeof owner)};
  return WriteFile(root_ / "saves-id", {{numbers, sizeof numbers}});
}

// ---- The copies

fs::path SaveCopies::PathOf(int entry, const char* ending) const { return copies_ / ("copy" + std::to_string(entry + 1) + ending); }

SaveCopies::Entry SaveCopies::Read(int entry, std::vector<uint8_t>* body) const { return ReadFrom(PathOf(entry), body); }

SaveCopies::Entry SaveCopies::ReadFrom(const fs::path& path, std::vector<uint8_t>* body) const {
  const std::string name = path.filename().string();
  const int file = Step() ? open(path.c_str(), O_RDONLY) : -1;
  if (file < 0 && errno == ENOENT) return {State::kMissing, {}};
  if (file < 0) return Say("Saves: %s cannot be opened, %s", name.c_str(), std::strerror(errno)), Entry{};
  Entry found{State::kDamaged, {}};
  Header header;
  struct stat about{};
  std::vector<uint8_t> own;
  std::vector<uint8_t>& data = body ? *body : own;
  errno = 0;
  if (!Step() || fstat(file, &about) != 0) {
    found.state = State::kRefused;
  } else if (ReadAll(file, &header, sizeof header) && std::memcmp(header.magic, kMagic, sizeof kMagic) == 0 && header.own_checksum == OwnChecksum(header)) {
    if (header.version != kVersion) {
      found.state = State::kRefused;  // from a later version of XRecomp360
      Say("Saves: %s is from another version of XRecomp360", name.c_str());
    } else if (header.size == static_cast<uint64_t>(about.st_size) - sizeof header) {
      data.resize(header.size);
      if (ReadAll(file, data.data(), data.size()) && Hash(data.data(), data.size()) == header.checksum) {
        found = {State::kGood, {header.owner, header.number, header.time, header.checksum}};
      }
    }
  }
  // ReadAll leaves errno at 0 when a file is only too short.
  if (found.state != State::kGood && errno != 0) found.state = State::kRefused, Say("Saves: %s cannot be read, %s", name.c_str(), std::strerror(errno));
  if (found.state == State::kDamaged) Say("Saves: %s is damaged", name.c_str());
  close(file);
  return found;
}

/// The new copy is complete and was read again before it replaces the older one of the two.
bool SaveCopies::Write(int entry, const Info& info, const std::vector<uint8_t>& body) {
  const fs::path next = PathOf(entry, ".new");
  Header header{{}, kVersion, info.owner, info.number, info.time, body.size(), info.checksum, 0};
  std::memcpy(header.magic, kMagic, sizeof kMagic);
  header.own_checksum = OwnChecksum(header);
  if (!Step() || !WriteFile(next, {{&header, sizeof header}, {body.data(), body.size()}}) || !Step()) {
    return Say("Saves: copy %d is not written, %s", entry + 1, std::strerror(errno)), false;
  }
  const Entry found = ReadFrom(next, nullptr);
  if (found.state != State::kGood || found.info.number != info.number || found.info.owner != info.owner || found.info.checksum != info.checksum) {
    return Say("Saves: copy %d was not complete after writing", entry + 1), false;
  }
  if (!Step() || rename(next.c_str(), PathOf(entry).c_str()) != 0) return Say("Saves: copy %d does not take its place, %s", entry + 1, std::strerror(errno)), false;
  OpenToAll(PathOf(entry), 0666);
  entries_[entry] = found;
  return true;
}

// ---- When

/// Two entries that belong to these saves, or two that nobody uses.
bool SaveCopies::ChoosePair() {
  const auto is_ours = [&](int entry) { return entries_[entry].state == State::kGood && entries_[entry].info.owner == owner_; };
  const auto is_free = [&](int entry) { return entries_[entry].state == State::kMissing || entries_[entry].state == State::kDamaged; };
  pair_ = -1;
  for (int pair = 0; pair < kPairs && pair_ < 0; ++pair) {
    if (is_ours(2 * pair) || is_ours(2 * pair + 1)) pair_ = pair;
  }
  if (pair_ >= 0) {
    const Entry &first = entries_[2 * pair_], &second = entries_[2 * pair_ + 1];
    newest_ = is_ours(2 * pair_ + 1) && (!is_ours(2 * pair_) || second.info.number > first.info.number);
    number_ = entries_[2 * pair_ + newest_].info.number, checksum_ = entries_[2 * pair_ + newest_].info.checksum;
    return true;
  }
  for (int pair = 0; pair < kPairs && pair_ < 0; ++pair) {
    if (is_free(2 * pair) && is_free(2 * pair + 1)) pair_ = pair;
  }
  newest_ = 1, number_ = 0, checksum_ = 0;
  return pair_ >= 0;
}

SaveCopies::Start SaveCopies::Begin() {
  std::error_code made;
  if (Step()) fs::create_directories(copies_, made);
  else made = std::make_error_code(std::errc::io_error);
  if (made) return Say("Saves: the folder %s cannot be used, %s", copies_.c_str(), made.message().c_str()), Start::kOff;
  for (const fs::path& folder : {copies_, copies_.parent_path(), copies_.parent_path().parent_path()}) {
    if (folder != "/tmp" && folder != "/data") OpenToAll(folder, 0777);
  }
  // A second pair is only used when the first one was left alone, so most consoles have none of the later entries.
  bool refused = false;
  int best = -1;
  for (int entry = 0; entry < 2 * kPairs; ++entry) {
    entries_[entry] = Read(entry);
    refused |= entries_[entry].state == State::kRefused;
    if (entries_[entry].state != State::kGood) continue;
    const auto &found = entries_[entry].info, &other = entries_[std::max(best, 0)].info;
    const bool newer = best < 0 || (found.owner == other.owner ? found.number > other.number : found.time > other.time);
    if (newer) best = entry;
  }
  const fs::path unfinished = root_ / "saves-unfinished";  // is there while a copy is put back
  std::error_code ignored;
  Start result = Start::kNothing;
  owner_ = ReadOwner();
  if (!fs::exists(unfinished, ignored) && HasSaves()) {
    result = Start::kKept;
  } else {
    // The newest copy may turn out to be unreadable now, then the other one of its pair is as good as the last save but one.
    std::vector<int> order;
    if (best >= 0) order.push_back(best);
    if (best >= 0 && entries_[best ^ 1].state == State::kGood) order.push_back(best ^ 1);
    if (refused || best >= 0) result = Start::kFailed;
    for (const int entry : order) {
      std::vector<uint8_t> body;
      if (Read(entry, &body).state != State::kGood || !WriteFile(unfinished, {}) || !Unpack(body) || !WriteOwner(entries_[entry].info.owner)) continue;
      owner_ = entries_[entry].info.owner;
      Say("Saves: put back from copy %d, number %llu", entry + 1, static_cast<unsigned long long>(entries_[entry].info.number));
      result = Start::kRestored;
      break;
    }
    // The game starts now in any case. If that failed, its new saves get an owner of their own, so the old copies are not written over.
    if (result == Start::kFailed) owner_ = 0, Say("Saves: earlier copies could not be put back, and they stay as they are");
    fs::remove(unfinished, ignored);
  }
  if (owner_ == 0) {
    const auto now = std::chrono::system_clock::now().time_since_epoch().count();
    const auto ticks = std::chrono::steady_clock::now().time_since_epoch().count();
    owner_ = Hash(&ticks, sizeof ticks, Hash(&now, sizeof now)) | 1;
    if (!WriteOwner(owner_)) return Say("Saves: the app's folder cannot be written, %s", std::strerror(errno)), Start::kFailed;
  }
  on_ = ChoosePair();
  if (on_) Say("Saves: copies %d and %d, the newest has number %llu", 2 * pair_ + 1, 2 * pair_ + 2, static_cast<unsigned long long>(number_));
  else Say("Saves: all places for copies are taken, so none is written");
  return result;
}

SaveCopies::Result SaveCopies::Update(bool now) {
  if (!on_) return Result::kFailed;
  if (pause_ > 0 && !now) return --pause_, Result::kWaiting;
  bool good = false;
  uint64_t fingerprint = 0;
  List(good, &fingerprint);
  if (!good) return Result::kWaiting;
  if (fingerprint == written_) return seen_ = fingerprint, Result::kUnchanged;
  if (fingerprint != seen_ && !now) return seen_ = fingerprint, Result::kWaiting;
  std::vector<uint8_t> body;
  bool empty = true;
  bool written = false;
  if (Pack(body, empty)) {
    const uint64_t checksum = Hash(body.data(), body.size());
    // No saves is never a reason to write over a copy.
    if (empty || (number_ > 0 && checksum == checksum_)) return written_ = fingerprint, Result::kUnchanged;
    const Info info{owner_, number_ + 1, static_cast<uint64_t>(std::chrono::duration_cast<std::chrono::seconds>(std::chrono::system_clock::now().time_since_epoch()).count()), checksum};
    const int target = 1 - newest_;
    written = Write(2 * pair_ + target, info, body);
    if (written) {
      newest_ = target, number_ = info.number, checksum_ = checksum, written_ = fingerprint, failures_ = 0;
      Say("Saves: copy %d written, number %llu, %zu KB", 2 * pair_ + target + 1, static_cast<unsigned long long>(number_), body.size() / 1024 + 1);
      return Result::kWritten;
    }
  } else if (errno == EAGAIN || errno == ENOENT) {
    return Result::kWaiting;  // the game is writing
  } else {
    Say("Saves: they cannot be read, %s", std::strerror(errno));
  }
  // Tried again after a while, and less and less often, so that it never holds up a game.
  pause_ = 20 << std::min(failures_++, 5);
  return Result::kFailed;
}

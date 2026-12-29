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
using Progress = std::function<void()>;
bool ReadAll(int file, void* data, size_t size, const Progress& progress = {}) {
  for (auto* at = static_cast<uint8_t*>(data); size;) {
    const ssize_t done = read(file, at, std::min<size_t>(size, 1 << 20));
    if (done < 0 && errno == EINTR) continue;
    if (done <= 0) return false;
    at += done, size -= static_cast<size_t>(done);
    if (progress) progress();
  }
  return true;
}
bool WriteAll(int file, const void* data, size_t size, const Progress& progress = {}) {
  for (auto* at = static_cast<const uint8_t*>(data); size;) {
    const ssize_t done = write(file, at, std::min<size_t>(size, 1 << 20));
    if (done < 0 && errno == EINTR) continue;
    if (done <= 0) return false;
    at += done, size -= static_cast<size_t>(done);
    if (progress) progress();
  }
  return true;
}
bool WriteFile(const fs::path& path, std::initializer_list<std::pair<const void*, size_t>> parts, const Progress& progress = {}) {
  const int file = open(path.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0666);
  if (file < 0) return false;
  bool good = true;
  for (const auto& [data, size] : parts) good = good && WriteAll(file, data, size, progress);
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
void Add(SaveBytes& body, const T& value) {
  const auto* bytes = reinterpret_cast<const uint8_t*>(&value);
  body.insert(body.end(), bytes, bytes + sizeof value);
}
template <typename T>
bool Take(const SaveBytes& body, size_t& at, T& value) {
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

bool Step() { return !FolderPlace::test_step || FolderPlace::test_step() || (errno = EIO, false); }

}  // namespace

SaveCopies::SaveCopies(fs::path root, std::vector<std::shared_ptr<SavePlace>> places, std::vector<fs::path> older, SaveReport report)
    : root_(std::move(root)), saves_(root_ / "user"), stores_(places.size()), older_(std::move(older)), report_(std::move(report)) {
  for (size_t i = 0; i < places.size(); ++i) stores_[i].place = std::move(places[i]);
}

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
bool SaveCopies::Pack(SaveBytes& body, bool& empty) const {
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

bool SaveCopies::Unpack(const SaveBytes& body) const {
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

uint64_t SizeOfCopy(const SaveBytes& body) { return sizeof(Header) + body.size(); }

SaveEntry ReadCopy(const fs::path& path, SaveBytes* body, const Progress& progress) {
  const int file = open(path.c_str(), O_RDONLY);
  if (file < 0) return {errno == ENOENT ? SaveState::kMissing : SaveState::kRefused, {}};
  SaveEntry found{SaveState::kDamaged, {}};
  Header header;
  SaveBytes own;
  SaveBytes& data = body ? *body : own;
  errno = 0;
  if (ReadAll(file, &header, sizeof header, progress) && std::memcmp(header.magic, kMagic, sizeof kMagic) == 0 && header.own_checksum == OwnChecksum(header)) {
    if (header.version != kVersion || header.size > 2 * kMostBytes) {
      errno = ENOTSUP;  // from a later version of XRecomp360
    } else {
      data.resize(header.size);
      if (ReadAll(file, data.data(), data.size(), progress) && Hash(data.data(), data.size()) == header.checksum) {
        found = {SaveState::kGood, {header.owner, header.number, header.time, header.checksum}};
      }
    }
  }
  // ReadAll leaves errno at 0 when a file is only too short.
  if (found.state != SaveState::kGood && errno != 0) found.state = SaveState::kRefused;
  const int error = errno;
  close(file);
  errno = error;
  return found;
}

bool WriteCopy(const fs::path& path, const SaveInfo& info, const SaveBytes& body, const Progress& progress) {
  Header header{{}, kVersion, info.owner, info.number, info.time, body.size(), info.checksum, 0};
  std::memcpy(header.magic, kMagic, sizeof kMagic);
  header.own_checksum = OwnChecksum(header);
  return WriteFile(path, {{&header, sizeof header}, {body.data(), body.size()}}, progress);
}

fs::path FolderPlace::PathOf(int entry, const char* ending) const { return folder_ / ("copy" + std::to_string(entry + 1) + ending); }

bool FolderPlace::Open() {
  std::error_code made;
  if (Step()) fs::create_directories(folder_, made);
  else made = std::make_error_code(std::errc::io_error);
  if (made) return report_("Saves: the folder " + folder_.string() + " cannot be used, " + made.message()), false;
  // Up to the folder that all games share.
  for (fs::path folder = folder_; folder.has_relative_path() && folder != "/tmp" && folder != "/data"; folder = folder.parent_path()) {
    OpenToAll(folder, 0777);
    if (folder.filename().string().starts_with("xrecomp360") || folder.filename().string().starts_with("recompforge")) break;
  }
  return true;
}

SaveEntry FolderPlace::Read(int entry, SaveBytes* body) {
  const SaveEntry found = Step() ? ReadCopy(PathOf(entry), body) : SaveEntry{};
  if (found.state == SaveState::kRefused) report_("Saves: " + PathOf(entry).string() + " cannot be read, " + std::strerror(errno));
  if (found.state == SaveState::kDamaged) report_("Saves: " + PathOf(entry).string() + " is damaged");
  return found;
}

/// The new copy is complete and was read again before it replaces the older one of the two.
bool FolderPlace::Write(int entry, const SaveInfo& info, const std::shared_ptr<const SaveBytes>& body) {
  const fs::path next = PathOf(entry, ".new");
  const char* step = "written";
  bool good = Step() && WriteCopy(next, info, *body) && Step();
  if (good) {
    step = "complete after writing";
    const SaveEntry found = Step() ? ReadCopy(next, nullptr) : SaveEntry{};
    good = found.state == SaveState::kGood && found.info == info;
  }
  if (good) step = "put in its place", good = Step() && rename(next.c_str(), PathOf(entry).c_str()) == 0;
  if (!good) return report_("Saves: " + PathOf(entry).string() + " is not " + step + ", " + std::strerror(errno)), false;
  OpenToAll(PathOf(entry), 0666);
  return true;
}

uint32_t ReadTitleId(const fs::path& xex) {
  const int file = open(xex.c_str(), O_RDONLY);
  if (file < 0) return 0;
  uint32_t title = 0;
  const auto number_at = [&](off_t at, uint32_t& number) {
    uint8_t bytes[4];
    if (lseek(file, at, SEEK_SET) != at || !ReadAll(file, bytes, sizeof bytes)) return false;
    number = uint32_t{bytes[0]} << 24 | uint32_t{bytes[1]} << 16 | uint32_t{bytes[2]} << 8 | bytes[3];
    return true;
  };
  uint32_t magic = 0, count = 0;
  if (number_at(0, magic) && magic == 0x58455832 && number_at(0x14, count)) {  // XEX2
    for (uint32_t i = 0; i < std::min(count, 256u); ++i) {
      uint32_t key = 0, place = 0;
      if (!number_at(0x18 + 8 * off_t{i}, key) || !number_at(0x1C + 8 * off_t{i}, place)) break;
      if (key != 0x00040006) continue;  // media id, version, base version, title id
      if (!number_at(off_t{place} + 12, title)) title = 0;
      break;
    }
  }
  close(file);
  return title;
}

// ---- When

/// Two entries that belong to these saves, or two that nobody uses.
bool SaveCopies::ChoosePair(Store& store) const {
  const auto& entries = store.entries;
  const auto is_ours = [&](int entry) { return entries[entry].state == SaveState::kGood && entries[entry].info.owner == owner_; };
  const auto is_free = [&](int entry) { return entries[entry].state == SaveState::kMissing || entries[entry].state == SaveState::kDamaged; };
  store.pair = -1, store.newest = 1, store.number = 0, store.checksum = 0;
  for (int pair = 0; pair < kPairs; ++pair) {
    if (!is_ours(2 * pair) && !is_ours(2 * pair + 1)) continue;
    const SaveEntry &first = entries[2 * pair], &second = entries[2 * pair + 1];
    store.pair = pair;
    store.newest = is_ours(2 * pair + 1) && (!is_ours(2 * pair) || second.info.number > first.info.number);
    store.number = entries[2 * pair + store.newest].info.number, store.checksum = entries[2 * pair + store.newest].info.checksum;
    return true;
  }
  for (int pair = 0; pair < kPairs; ++pair) {
    if (is_free(2 * pair) && is_free(2 * pair + 1)) return store.pair = pair, true;
  }
  return false;
}

/// The file saves-unfinished is there meanwhile, so that an interrupted return is done again.
bool SaveCopies::PutBack(const SaveBytes& body, uint64_t owner) {
  if (!WriteFile(root_ / "saves-unfinished", {}) || !Unpack(body) || (owner && !WriteOwner(owner))) return false;
  owner_ = owner;
  return true;
}

SaveCopies::Start SaveCopies::PutBackNewest() {
  struct Found {
    Store* store;
    int entry;
    SaveInfo info;
  };
  bool refused = false;
  std::vector<Found> found;
  for (Store& store : stores_) {
    for (int entry = 0; store.on && entry < 2 * kPairs; ++entry) {
      refused |= store.entries[entry].state == SaveState::kRefused;
      if (store.entries[entry].state == SaveState::kGood) found.push_back({&store, entry, store.entries[entry].info});
    }
  }
  // Of one installation the highest number is the newest. Between installations the time decides, which a wrong clock can only confuse there.
  if (!found.empty()) {
    const uint64_t owner = std::max_element(found.begin(), found.end(), [](const Found& a, const Found& b) { return a.info.time < b.info.time; })->info.owner;
    std::stable_sort(found.begin(), found.end(), [&](const Found& a, const Found& b) {
      if ((a.info.owner == owner) != (b.info.owner == owner)) return a.info.owner == owner;
      return a.info.owner == b.info.owner ? a.info.number > b.info.number : a.info.time > b.info.time;
    });
    // Only those of the same installation: older saves of another one would look like a loss.
    std::erase_if(found, [&](const Found& one) { return one.info.owner != owner; });
  }
  for (const Found& one : found) {
    SaveBytes body;
    if (one.store->place->Read(one.entry, &body).state != SaveState::kGood || !PutBack(body, one.info.owner)) continue;
    Say("Saves: put back from copy %d in %s, number %llu", one.entry + 1, one.store->place->name(), static_cast<unsigned long long>(one.info.number));
    return Start::kRestored;
  }
  if (refused || !found.empty()) return Start::kFailed;

  // The same game was installed with another app id before.
  std::vector<std::pair<uint64_t, fs::path>> others;
  for (const fs::path& folder : older_) {
    for (int entry = 0; entry < 2 * kPairs; ++entry) {
      const fs::path path = folder / ("copy" + std::to_string(entry + 1) + ".sav");
      const SaveEntry one = ReadCopy(path, nullptr);
      if (one.state == SaveState::kGood) others.emplace_back(one.info.time, path);
      refused |= one.state == SaveState::kRefused;
    }
  }
  std::sort(others.rbegin(), others.rend());
  for (const auto& [time, path] : others) {
    SaveBytes body;
    // These saves get an owner of their own: the other installation may still be there.
    if (ReadCopy(path, &body).state != SaveState::kGood || !PutBack(body, 0)) continue;
    Say("Saves: put back from %s, which is from the same game with another app id", path.c_str());
    return Start::kRestored;
  }
  return refused || !others.empty() ? Start::kFailed : Start::kNothing;
}

SaveCopies::Start SaveCopies::Begin() {
  bool any = false;
  for (Store& store : stores_) any |= store.on = store.place->Open();
  if (!any) return Start::kOff;
  // A second pair is only used when the first one was left alone, so most consoles have none of the later entries.
  for (Store& store : stores_) {
    for (int entry = 0; store.on && entry < 2 * kPairs; ++entry) store.entries[entry] = store.place->Read(entry, nullptr);
  }
  const fs::path unfinished = root_ / "saves-unfinished";
  std::error_code ignored;
  Start result = Start::kKept;
  owner_ = ReadOwner();
  if (fs::exists(unfinished, ignored) || !HasSaves()) {
    result = PutBackNewest();
    // The game starts now in any case. If that failed, its new saves get an owner of their own, so the old copies are not written over.
    if (result == Start::kFailed) owner_ = 0, Say("Saves: earlier copies could not be put back, and they stay as they are");
    fs::remove(unfinished, ignored);
  }
  if (owner_ == 0) {
    const auto now = std::chrono::system_clock::now().time_since_epoch().count();
    const auto ticks = std::chrono::steady_clock::now().time_since_epoch().count();
    owner_ = Hash(&ticks, sizeof ticks, Hash(&now, sizeof now)) | 1;
    if (!WriteOwner(owner_)) {
      Say("Saves: the app's folder cannot be written, %s", std::strerror(errno));
      for (Store& store : stores_) store.on = false;
      return Start::kFailed;
    }
  }
  for (Store& store : stores_) {
    if (!store.on) continue;
    store.on = ChoosePair(store);
    number_ = std::max(number_, store.number);
    if (store.on) Say("Saves: copies %d and %d in %s, the newest has number %llu", 2 * store.pair + 1, 2 * store.pair + 2, store.place->name(), static_cast<unsigned long long>(store.number));
    else Say("Saves: all entries in %s are taken, so none is written there", store.place->name());
  }
  return result;
}

SaveCopies::Result SaveCopies::Update(bool now) {
  bool on = false, good = false;
  for (Store& store : stores_) {
    on |= store.on;
    if (store.pause > 0) --store.pause;
  }
  if (!on) return Result::kFailed;
  uint64_t fingerprint = 0;
  List(good, &fingerprint);
  if (!good) return Result::kWaiting;
  const auto is_due = [&](const Store& store) { return store.on && store.written != fingerprint && (store.pause == 0 || now); };
  if (std::none_of(stores_.begin(), stores_.end(), is_due)) {
    seen_ = fingerprint;
    const bool all = std::all_of(stores_.begin(), stores_.end(), [&](const Store& store) { return !store.on || store.written == fingerprint; });
    return all ? Result::kUnchanged : Result::kWaiting;
  }
  if (fingerprint != seen_ && !now) return seen_ = fingerprint, Result::kWaiting;
  const auto body = std::make_shared<SaveBytes>();
  bool empty = true, written = false;
  const bool packed = Pack(*body, empty);
  if (!packed && (errno == EAGAIN || errno == ENOENT)) return Result::kWaiting;  // the game is writing
  if (!packed) Say("Saves: they cannot be read, %s", std::strerror(errno));
  const uint64_t checksum = Hash(body->data(), body->size());
  const SaveInfo info{owner_, number_ + 1, static_cast<uint64_t>(std::chrono::duration_cast<std::chrono::seconds>(std::chrono::system_clock::now().time_since_epoch()).count()), checksum};
  for (Store& store : stores_) {
    if (!is_due(store)) continue;
    // No saves is never a reason to write over a copy.
    if (packed && (empty || (store.number > 0 && checksum == store.checksum))) {
      store.written = fingerprint;
      continue;
    }
    const int target = 1 - store.newest;
    if (packed && store.place->Write(2 * store.pair + target, info, body)) {
      store.newest = target, store.number = info.number, store.checksum = checksum, store.written = fingerprint, store.failures = 0, written = true;
      Say("Saves: copy %d in %s written, number %llu, %zu KB", 2 * store.pair + target + 1, store.place->name(), static_cast<unsigned long long>(info.number), body->size() / 1024 + 1);
    } else {
      // Tried again after a while, and less and less often, so that it never holds up a game.
      store.pause = 20 << std::min(store.failures++, 5);
    }
  }
  if (written) number_ = info.number;
  if (written) return Result::kWritten;
  return std::any_of(stores_.begin(), stores_.end(), [&](const Store& store) { return store.on && store.written == fingerprint; }) ? Result::kUnchanged : Result::kFailed;
}

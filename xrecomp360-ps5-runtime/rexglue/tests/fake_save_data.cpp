// SPDX-License-Identifier: GPL-3.0-or-later
// Stands in for the console's saved data on Linux and on a Mac. It is stricter than what is known of the console: without "prepare" nothing that is
// written stays, a transaction that is not committed is lost, and an entry cannot hold more than it was made for.
#include "fake_save_data.h"

#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <system_error>

#include <unistd.h>

#include "../app/save_data.h"

namespace fs = std::filesystem;
namespace {

constexpr uint32_t kBadParameter = 0x809F0000, kNotReady = 0x809F0001, kNotMounted = 0x809F0004, kFull = 0x809F000A, kInternal = 0x809F000B;
bool ready;
int next_resource = 1, open_resource;
struct {
  bool used, writable, prepared, plain;
  std::string name;
  int resource;
} mounted;

std::string Point() { return "/tmp/sd" + std::to_string(getpid() % 1000000); }
fs::path Entry(const std::string& name) { return fs::path(fake::folder) / name; }
uint64_t Blocks(const std::string& name) {
  uint64_t blocks = 0;
  std::ifstream(Entry(name + ".blocks")) >> blocks;
  return blocks;
}
/// A call to the console, which can also hang.
bool Refused() {
  const int call = ++fake::console_calls;
  while (fake::hang_at && call == fake::hang_at) pause();
  return fake::Refused();
}
int Publish() {
  uint64_t size = 0;
  for (const auto& file : fs::recursive_directory_iterator(Point())) size += file.is_regular_file() ? file.file_size() : 0;
  if (fake::full || size > Blocks(mounted.name) * console::kSaveBlock) return int(kFull);
  const fs::path entry = Entry(mounted.name), next = Entry(mounted.name + ".next");
  fs::remove_all(next);
  fs::copy(Point(), next, fs::copy_options::recursive);
  fs::remove_all(entry);
  fs::rename(next, entry);
  return 0;
}

}  // namespace

bool fake::Refused() {
  const int call = ++calls;
  if (die_at && call == die_at) _exit(9);
  return call >= refuse_from && call < refuse_to;
}

void fake::Restart() {
  fs::remove_all(Point());
  mounted = {}, ready = false, open_resource = 0, console_calls = 0;
}

extern "C" {
[[gnu::weak]] int sceUserServiceInitialize(void*) { return 0; }  // fake_console.c has it too
int sceUserServiceGetInitialUser(int* user) { return *user = 77, 0; }
int sceSaveDataInitialize3(const void*) { return Refused() ? int(kInternal) : (ready = true, 0); }
int sceSaveDataCreateTransactionResource(uint32_t) {
  if (Refused() || fake::only_plain_writes) return int(kInternal);
  if (!ready || open_resource) return int(kNotReady);
  return open_resource = next_resource++;
}
int sceSaveDataDeleteTransactionResource(int32_t resource) {
  Refused();
  return resource == open_resource && resource ? (open_resource = 0) : int(kBadParameter);
}
int sceSaveDataMount3(const console::SaveMount* mount, console::SaveMountResult* result) {
  if (Refused()) return int(kInternal);
  if (fake::refuse_mount) return int(fake::refuse_mount);
  if (!ready) return int(kNotReady);
  if (mounted.used) return int(console::kSaveBusy);
  const bool create = mount->mode & console::kSaveCreateIfMissing;
  if (mount->user != 77 || !mount->name->text[0] || mount->system_blocks) return int(kBadParameter);
  if (create && (mount->blocks < console::kSaveFewestBlocks || mount->blocks > console::kSaveMostBlocks)) return int(kBadParameter);
  const std::string name = mount->name->text;
  std::error_code error;
  const bool is_new = !fs::exists(Entry(name), error);
  if (is_new && !create) return int(console::kSaveMissing);
  if (is_new) {
    fs::create_directories(Entry(name));
    std::ofstream(Entry(name + ".blocks")) << mount->blocks;
  }
  fs::remove_all(Point());
  fs::copy(Entry(name), Point(), fs::copy_options::recursive);
  mounted = {true, (mount->mode & console::kSaveWrite) != 0, false, (mount->mode & console::kSaveWrite) != 0, name, 0};
  std::snprintf(result->point.text, sizeof result->point.text, "%s", Point().c_str());
  result->status = is_new;
  return 0;
}
int sceSaveDataPrepare(const console::SaveMountPoint* point, const console::SaveTransaction* transaction) {
  if (Refused()) return int(kInternal);
  if (!mounted.used || Point() != point->text) return int(kNotMounted);
  if (transaction->resource != open_resource || !open_resource) return int(kBadParameter);
  mounted.prepared = true, mounted.resource = transaction->resource;
  return 0;
}
int sceSaveDataSetParam(const console::SaveMountPoint* point, uint32_t kind, const void* value, size_t size) {
  if (Refused()) return int(kInternal);
  if (!mounted.used || Point() != point->text) return int(kNotMounted);
  return (kind == console::kSaveTitle || kind == console::kSaveSubTitle) && size == 128 && std::memchr(value, 0, size) ? 0 : int(kBadParameter);
}
int sceSaveDataCommit(const console::SaveTransaction* transaction) {
  if (Refused()) return int(kInternal);
  if (!mounted.prepared || mounted.resource != transaction->resource) return int(kBadParameter);
  mounted.prepared = false;
  return Publish();
}
int sceSaveDataUmount2(uint32_t, const console::SaveMountPoint* point) {
  const bool refused = Refused();
  if (!mounted.used || Point() != point->text) return int(kNotMounted);
  const int result = fake::only_plain_writes && mounted.plain && !refused ? Publish() : 0;
  mounted.used = false;
  fs::remove_all(Point());
  return refused ? int(kInternal) : result;
}
int sceSaveDataDelete(const console::SaveDelete* what) {
  if (Refused()) return int(kInternal);
  if (mounted.used) return int(console::kSaveBusy);
  if (!fs::exists(Entry(what->name->text))) return int(console::kSaveMissing);
  fs::remove(Entry(std::string(what->name->text) + ".blocks"));
  fs::remove_all(Entry(what->name->text));
  return 0;
}
}

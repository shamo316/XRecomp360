// SPDX-License-Identifier: GPL-3.0-or-later
// Runs ../src/folders_ps5.c on Linux with a pretended console that only accepts one size for reading a folder.
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <set>
#include <string>

#include <fcntl.h>
#include <unistd.h>

struct Entry {
  uint32_t number;
  uint16_t length;
  uint8_t type, name_length;
  char name[256];
};
static int accepted, given, open_files, total;
extern "C" {
int sceKernelOpen(const char* path, int, int) {
  if (std::strcmp(path, "missing") == 0) return int(0x80020000u | ENOENT);
  ++open_files, given = 0;
  return open("/", O_RDONLY);
}
int sceKernelClose(int file) { return --open_files, close(file); }
int sceKernelGetdents(int, char* data, int size) {
  if (size != accepted) return int(0x80020000u | EINVAL);
  int used = 0;
  while (given < total && used + 32 <= size) {
    Entry entry{};
    entry.number = given % 10 == 3 ? 0 : uint32_t(given + 1);  // 0 is a removed file
    entry.length = 32;
    entry.name_length = uint8_t(std::snprintf(entry.name, 20, "file%d", given++));
    std::memcpy(data + used, &entry, 32);
    used += 32;
  }
  return used;
}
void* __real_opendir(const char*) { return errno = ENOENT, nullptr; }
Entry* __real_readdir(void*) { return nullptr; }
int __real_closedir(void*) { return -1; }
void* __wrap_opendir(const char*);
Entry* __wrap_readdir(void*);
int __wrap_closedir(void*);
}

int main() {
  int failed = 0;
  for (const int size : {512, 4096, 16384, 65536, 1 << 20}) {
    for (const int count : {0, 1, 2500}) {
      accepted = size, total = count;
      void* folder = __wrap_opendir("folder");
      std::set<std::string> names;
      while (folder) {
        const Entry* entry = __wrap_readdir(folder);
        if (!entry) break;
        names.insert(entry->name);
      }
      const size_t wanted = size_t(count - (count + 6) / 10);
      const bool good = folder && names.size() == wanted && __wrap_closedir(folder) == 0 && open_files == 0;
      if (!good) std::printf("FAIL size %d: %zu of %zu names\n", size, names.size(), wanted), ++failed;
    }
  }
  if (__wrap_opendir("missing") || errno != ENOENT || open_files) std::printf("FAIL a missing folder\n"), ++failed;
  std::printf("folders: %s\n", failed ? "FAILED" : "all right");
  return failed != 0;
}

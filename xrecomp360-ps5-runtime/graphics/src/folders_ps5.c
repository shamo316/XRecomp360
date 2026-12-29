// SPDX-License-Identifier: GPL-3.0-or-later
// Part of PS5 RecompForge. Lists folders in an installed app.
// In an app on 13.60 the usual way to list a folder failed with "Invalid argument" (build 32fb77e5). So a folder is read with the call
// below it (--wrap), first with room for as much as the file system wants to give at once, then with other sizes.
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/stat.h>

struct Entry { // struct dirent of the toolkit
  uint32_t number;
  uint16_t length;
  uint8_t type, name_length;
  char name[256];
};
struct Folder {
  int file, at, end, size;
  _Alignas(16) char data[1 << 20];
};
enum { kFolders = 32 };
static struct Folder* g_folders[kFolders]; // those that were opened here
int sceKernelOpen(const char* path, int flags, int mode);
int sceKernelClose(int file);
int sceKernelGetdents(int file, char* data, int size);
void* __real_opendir(const char* path);
struct Entry* __real_readdir(void* folder);
int __real_closedir(void* folder);
void* __wrap_opendir(const char* path);
struct Entry* __wrap_readdir(void* folder);
int __wrap_closedir(void* folder);

static int FolderIndex(const void* folder) {
  for (int i = 0; i < kFolders; ++i) {
    if (__atomic_load_n(&g_folders[i], __ATOMIC_ACQUIRE) == folder) return i;
  }
  return -1;
}

/// Reads the next entries. Returns how many bytes, 0 at the end, or -1 with errno.
static int ReadEntries(struct Folder* folder) {
  static const int kSizes[] = {1 << 16, 1 << 14, 1 << 12, 512, 1 << 18, 1 << 20};
  int result = sceKernelGetdents(folder->file, folder->data, folder->size);
  for (size_t i = 0; result < 0 && (result & 0xFF) == EINVAL && i < sizeof kSizes / sizeof *kSizes; ++i) {
    result = sceKernelGetdents(folder->file, folder->data, kSizes[i]);
    if (result >= 0) folder->size = kSizes[i];
  }
  if (result >= 0) return result;
  errno = result & 0xFF; // the console's error numbers end in the usual one
  return -1;
}

void* __wrap_opendir(const char* path) {
  int file = sceKernelOpen(path, O_RDONLY | O_DIRECTORY, 0);
  if (file < 0 && (file & 0xFF) == EINVAL) file = sceKernelOpen(path, O_RDONLY, 0);
  if (file < 0) return errno = file & 0xFF, NULL;
  struct Folder* folder = malloc(sizeof *folder);
  struct stat about;
  if (folder && fstat(file, &about) == 0) {
    folder->file = file, folder->at = 0;
    folder->size = about.st_blksize >= 512 && about.st_blksize <= (1 << 20) ? (int)about.st_blksize : 1 << 16;
    folder->end = ReadEntries(folder);
    if (folder->end >= 0) {
      for (int i = 0; i < kFolders; ++i) {
        struct Folder* none = NULL;
        if (__atomic_compare_exchange_n(&g_folders[i], &none, folder, false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) return folder;
      }
    }
  }
  if (folder) free(folder);
  sceKernelClose(file);
  return __real_opendir(path); // sets errno
}

struct Entry* __wrap_readdir(void* pointer) {
  if (FolderIndex(pointer) < 0) return __real_readdir(pointer);
  struct Folder* folder = pointer;
  for (;;) {
    if (folder->at >= folder->end) {
      folder->at = 0;
      folder->end = ReadEntries(folder);
      if (folder->end <= 0) return folder->end = 0, NULL;
    }
    struct Entry* entry = (struct Entry*)(folder->data + folder->at);
    if (entry->length == 0) return folder->end = 0, NULL;
    folder->at += entry->length;
    if (entry->number) return entry;
  }
}

int __wrap_closedir(void* pointer) {
  const int index = FolderIndex(pointer);
  if (index < 0) return __real_closedir(pointer);
  __atomic_store_n(&g_folders[index], NULL, __ATOMIC_RELEASE);
  sceKernelClose(((struct Folder*)pointer)->file);
  free(pointer);
  return 0;
}

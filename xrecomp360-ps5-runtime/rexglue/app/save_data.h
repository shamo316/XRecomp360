// SPDX-License-Identifier: GPL-3.0-or-later
// The console's functions for saved data, declared by hand. No Sony SDK header is used, and nothing here is official documentation.
// Names, structures and numbers were read in the open source projects AnyPS5, SharpEmu and KytyPS5, which run games that call these
// functions. The order of the calls is the one that those games use.
// Seen working on a jailbroken PS5 on system 13.60.
#pragma once
#include <cstddef>
#include <cstdint>

namespace console {

struct SaveName {
  char text[32];
};
struct SaveMountPoint {
  char text[16];  // such as /savedata0
};
struct SaveMount {
  int32_t user, unused0;
  const SaveName* name;
  uint64_t blocks, system_blocks;  // of 64 KB. A system block count other than 0 is refused by older systems
  uint32_t mode;
  int32_t unused1, resource;
  uint8_t reserved[32];
};
static_assert(offsetof(SaveMount, mode) == 0x20 && offsetof(SaveMount, resource) == 0x28 && sizeof(SaveMount) == 0x50);
struct SaveMountResult {
  SaveMountPoint point;
  uint64_t required_blocks;
  uint32_t unused, status;  // 1 if it was created
  uint8_t reserved[32];
  uint8_t room[64];  // in case this system version writes more than is known
};
struct SaveTransaction {
  int32_t resource;
  uint32_t mode;
  uint8_t reserved[32];
};
struct SaveDelete {
  int32_t user, unused0;
  const void* title;  // null is this app
  const SaveName* name;
  uint32_t unused1;
  uint8_t reserved[36];
};
static_assert(sizeof(SaveDelete) == 0x40);

inline constexpr uint32_t kSaveRead = 1, kSaveWrite = 2, kSaveCreateIfMissing = 32;
inline constexpr uint32_t kSaveMissing = 0x809F0008, kSaveBusy = 0x809F0003;
inline constexpr uint32_t kSaveTitle = 1, kSaveSubTitle = 2;
inline constexpr uint64_t kSaveBlock = 65536, kSaveFewestBlocks = 48, kSaveMostBlocks = 16384;

}  // namespace console

extern "C" {
int sceUserServiceGetInitialUser(int* user);  // who started the app
int sceSaveDataInitialize3(const void* options);
int sceSaveDataCreateTransactionResource(uint32_t size);
int sceSaveDataDeleteTransactionResource(int32_t resource);
int sceSaveDataMount3(const console::SaveMount* mount, console::SaveMountResult* result);
int sceSaveDataPrepare(const console::SaveMountPoint* point, const console::SaveTransaction* transaction);
int sceSaveDataSetParam(const console::SaveMountPoint* point, uint32_t kind, const void* value, size_t size);
int sceSaveDataCommit(const console::SaveTransaction* transaction);
int sceSaveDataUmount2(uint32_t mode, const console::SaveMountPoint* point);
int sceSaveDataDelete(const console::SaveDelete* what);
}

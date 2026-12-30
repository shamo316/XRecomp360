// SPDX-License-Identifier: GPL-3.0-or-later
// Stands in for the console's loader on Linux, for app/update_start.c. The file is a shared library there. FAKE_MODULES holds words:
// "refuse", "no-table", "wrong-place" and "crash".
#define _GNU_SOURCE
#include <dlfcn.h>
#include <link.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
struct ModuleInfo {
  uint64_t size;
  char name[256];
  struct { uint64_t address; uint32_t size, protection; } segments[4];
  uint32_t count;
  uint8_t print[20];
};
int sceKernelLoadStartModule(const char* path, size_t size, const void* data, uint32_t flags, const void* option, int* result);
int sceKernelGetModuleInfo(int handle, struct ModuleInfo* info);
int sceKernelAvailableFlexibleMemorySize(size_t* size);
static void* loaded;
static int Is(const char* word) { const char* all = getenv("FAKE_MODULES"); return all && strstr(all, word); }
int sceKernelLoadStartModule(const char* path, size_t size, const void* data, uint32_t flags, const void* option, int* result) {
  (void)size, (void)data, (void)flags, (void)option;
  if (Is("crash")) *(volatile int*)8 = 1;
  if (Is("refuse")) return (int)0x8002000D;
  loaded = dlopen(path, RTLD_NOW | RTLD_LOCAL);
  if (!loaded) return fprintf(stderr, "[fake] %s\n", dlerror()), (int)0x80020002;
  int (*start)(size_t, const void*) = (int (*)(size_t, const void*))dlsym(loaded, "module_start");
  *result = start ? start(0, NULL) : -1;
  return *result ? (int)0x80020016 : 33;
}
struct Search { struct ModuleInfo* info; uintptr_t base; };
static int Parts(struct dl_phdr_info* found, size_t size, void* data) {
  (void)size;
  struct Search* search = data;
  if (found->dlpi_addr != search->base) return 0;
  for (int i = 0; i < found->dlpi_phnum && search->info->count < 4; ++i) {
    const ElfW(Phdr)* part = &found->dlpi_phdr[i];
    if (part->p_type != PT_LOAD) continue;
    search->info->segments[search->info->count].address = found->dlpi_addr + part->p_vaddr;
    search->info->segments[search->info->count].size = (uint32_t)part->p_memsz;
    search->info->segments[search->info->count++].protection = part->p_flags & PF_X ? 4 : part->p_flags & PF_W ? 3 : 1;  // code cannot be read on the console
  }
  return 1;
}
int sceKernelGetModuleInfo(int handle, struct ModuleInfo* info) {
  struct link_map* map;
  if (handle != 33 || info->size != sizeof *info || dlinfo(loaded, RTLD_DI_LINKMAP, &map) != 0) return (int)0x80020016;
  dl_iterate_phdr(Parts, &(struct Search){info, map->l_addr});
  if (Is("wrong-place")) info->segments[1].address = 0x6000000000;
  if (Is("no-table")) for (int i = 0; i < 4; ++i) info->segments[i].protection &= 4;
  return 0;
}
int sceKernelAvailableFlexibleMemorySize(size_t* size) { return *size = 448u << 20, 0; }

// SPDX-License-Identifier: GPL-3.0-or-later
// Part of PS5 RecompForge. Takes the place of a file of ReXGlue 0.15.0 (BSD-3-Clause) on the PS5 and keeps its interface.
// The block behind the guest memory is direct memory, because the console refuses 4.5 GB of shared memory.
#include <rex/memory/virtual_memory.h>

#include <cerrno>
#include <cstring>
#include <format>
#include <mutex>
#include <random>

#include <sys/mman.h>
#include <unistd.h>

#include <rex/assert.h>
#include <rex/logging/log_category.h>

// Declared by hand, as in ../../systest/main.c, where they were tried on the console.
extern "C" int sceKernelAllocateMainDirectMemory(size_t size, size_t alignment, int type, intptr_t* physical);
extern "C" int sceKernelMapDirectMemory(void** address, size_t size, int protection, int flags, intptr_t physical,
                                        size_t alignment);
extern "C" int sceKernelReleaseDirectMemory(intptr_t physical, size_t size);

namespace rex::memory {

namespace {

// Type 0 reads at 12.7 GB/s on the console and type 3, the one for graphics, at 0.2 GB/s.
constexpr int kMemoryType = 0;
constexpr int kProtection = 0x33;  // read and write, for the processor and the graphics processor
constexpr size_t kBlockAlignment = 0x200000;

struct Block {
  size_t size = 0;
  intptr_t physical = 0;
};
Block g_blocks[4];  // a FileMappingHandle is an index into this
std::mutex g_blocks_mutex;

int ProtectionFor(PageAccess access) {
  const int bits = static_cast<int>(access);
  return ((bits & 1) ? PROT_READ : 0) | ((bits & 2) ? PROT_WRITE : 0) | ((bits & 4) ? PROT_EXEC : 0);
}

bool IsPageAligned(const void* address, size_t length) {
  return (reinterpret_cast<uintptr_t>(address) | length) % GetPageSize() == 0;
}

}  // namespace

size_t GetPageSize() {
  return static_cast<size_t>(getpagesize());
}

size_t GetAllocationGranularity() {
  return GetPageSize();
}

bool IsWritableExecutableMemorySupported() {
  return false;
}

void* AllocFixed(void* base_address, size_t length, AllocationType allocation_type, PageAccess access) {
  if (base_address && allocation_type == AllocationType::kCommit) {
    // The range is part of a view that is there already.
    return IsPageAligned(base_address, length) && mprotect(base_address, length, ProtectionFor(access)) == 0
               ? base_address
               : nullptr;
  }
  const int protection = allocation_type == AllocationType::kReserve ? PROT_NONE : ProtectionFor(access);
  void* result = mmap(base_address, length, protection, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (result == MAP_FAILED) {
    return nullptr;
  }
  if (base_address && result != base_address) {
    munmap(result, length);
    return nullptr;
  }
  return result;
}

bool DeallocFixed(void* base_address, size_t length, DeallocationType deallocation_type) {
  if (deallocation_type == DeallocationType::kDecommit) {
    return mprotect(base_address, length, PROT_NONE) == 0;
  }
  return munmap(base_address, length) == 0;
}

bool Protect(void* base_address, size_t length, PageAccess access, PageAccess* out_old_access) {
  if (out_old_access) {
    *out_old_access = PageAccess::kNoAccess;  // not known, see QueryProtect
  }
  if (mprotect(base_address, length, ProtectionFor(access)) == 0) {
    return true;
  }
  REXSYS_ERROR("mprotect({}, 0x{:X}) failed with {} ({})", base_address, length, std::strerror(errno), errno);
  return false;
}

/// Not written: ReXGlue 0.15.0 does not call it, because the guest heaps keep their own page table.
bool QueryProtect(void* /*base_address*/, size_t& length, PageAccess& access_out) {
  length = 0;
  access_out = PageAccess::kNoAccess;
  return false;
}

FileMappingHandle CreateFileMappingHandle(const std::filesystem::path& /*path*/, size_t length, PageAccess /*access*/,
                                          bool /*commit*/) {
  length = (length + kBlockAlignment - 1) & ~(kBlockAlignment - 1);
  std::lock_guard lock(g_blocks_mutex);
  for (Block& block : g_blocks) {
    if (block.size) {
      continue;
    }
    intptr_t physical = 0;
    int result = sceKernelAllocateMainDirectMemory(length, kBlockAlignment, kMemoryType, &physical);
    if (result != 0) {
      REXSYS_ERROR("The console refused {} MB of direct memory (0x{:08X})", length >> 20, static_cast<u32>(result));
      return kFileMappingHandleInvalid;
    }
    // ReXGlue expects zeros, as a new shared memory file has.
    void* whole = nullptr;
    result = sceKernelMapDirectMemory(&whole, length, kProtection, 0, physical, kBlockAlignment);
    if (result != 0) {
      REXSYS_ERROR("Direct memory could not be mapped (0x{:08X})", static_cast<u32>(result));
      sceKernelReleaseDirectMemory(physical, length);
      return kFileMappingHandleInvalid;
    }
    std::memset(whole, 0, length);
    munmap(whole, length);
    block = {length, physical};
    return static_cast<FileMappingHandle>(&block - g_blocks);
  }
  return kFileMappingHandleInvalid;
}

std::filesystem::path CreateFileMappingName(std::string_view prefix) {
  std::random_device random;
  return std::format("{}{}_{:08x}{:08x}", prefix, static_cast<int>(getpid()), random(), random());
}

/// The console frees direct memory when a program ends, so nothing stays behind.
void RemoveStaleFileMappings(std::string_view /*prefix*/) {}

void CloseFileMappingHandle(FileMappingHandle handle, const std::filesystem::path& /*path*/) {
  std::lock_guard lock(g_blocks_mutex);
  Block& block = g_blocks[handle];
  sceKernelReleaseDirectMemory(block.physical, block.size);
  block = {};
}

void* MapFileView(FileMappingHandle handle, void* base_address, size_t length, PageAccess access, size_t file_offset) {
  std::lock_guard lock(g_blocks_mutex);
  const Block& block = g_blocks[handle];
  if (!IsPageAligned(base_address, length) || file_offset % GetPageSize() != 0 || file_offset > block.size ||
      length > block.size - file_offset) {
    return nullptr;
  }
  const int protection = access == PageAccess::kReadWrite ? kProtection : ProtectionFor(access);
  void* address = base_address;
  if (sceKernelMapDirectMemory(&address, length, protection, 0, block.physical + static_cast<intptr_t>(file_offset),
                               GetPageSize()) != 0) {
    return nullptr;
  }
  // Without MAP_FIXED the console picks another place when this one is taken. The caller then tries its next base.
  if (base_address && address != base_address) {
    munmap(address, length);
    return nullptr;
  }
  return address;
}

bool UnmapFileView(FileMappingHandle /*handle*/, void* base_address, size_t length) {
  return munmap(base_address, length) == 0;
}

}  // namespace rex::memory

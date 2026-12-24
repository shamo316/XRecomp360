// SPDX-License-Identifier: GPL-3.0-or-later
// Runs the memory part of ../src/app_ps5.c on Linux with a stand-in for the console's shared memory. ../test-on-linux.sh calls it.
#include <atomic>
#include <chrono>
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <random>
#include <thread>
#include <vector>

#include <sys/mman.h>

extern "C" {
void* __wrap_malloc(size_t);
void* __wrap_calloc(size_t, size_t);
void* __wrap_realloc(void*, size_t);
void __wrap_free(void*);
int __wrap_posix_memalign(void**, size_t, size_t);
void* __real_malloc(size_t size) { return malloc(size); }
void* __real_realloc(void* pointer, size_t size) { return realloc(pointer, size); }
void __real_free(void* pointer) { free(pointer); }
int64_t sceKernelGetDirectMemorySize() { return int64_t{12} << 30; }
int sceKernelAllocateDirectMemory(int64_t, int64_t, size_t, size_t, int, int64_t* physical) { return *physical = 0, 0; }
int sceKernelReleaseDirectMemory(int64_t, size_t) { return 0; }
int sceKernelMunmap(void* place, size_t size) { return munmap(place, size); }
int sceKernelMapDirectMemory(void** place, size_t size, int, int, int64_t, size_t) {
  void* got = mmap(*place, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE | MAP_FIXED_NOREPLACE, -1, 0);
  return got == MAP_FAILED ? -1 : (*place = got, 0);
}
}

#define REQUIRE(x) \
  if (!(x)) std::printf("FAIL line %d: %s\n", __LINE__, #x), std::exit(1)

struct Block {
  unsigned char* data;
  size_t size;
  unsigned char mark;
};

/// Many small blocks from all threads at once, as in the shader compiler.
double Speed(int count) {
  const auto start = std::chrono::steady_clock::now();
  std::vector<std::thread> threads;
  for (int i = 0; i < count; ++i) {
    threads.emplace_back([] {
      void* blocks[64] = {};
      for (int n = 0; n < 1000000; ++n) __wrap_free(blocks[n % 64]), blocks[n % 64] = __wrap_malloc(static_cast<size_t>(n % 300));
      for (void* block : blocks) __wrap_free(block);
    });
  }
  for (auto& thread : threads) thread.join();
  return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
}

void Run(int seed) {
  std::mt19937_64 random(seed);
  std::vector<Block> blocks;
  const auto whole = [](const Block& b, size_t size) {
    for (size_t i = 0; i < size; i += size < 5000 ? 1 : 997) REQUIRE(b.data[i] == b.mark);
    if (size) REQUIRE(b.data[size - 1] == b.mark);
  };
  for (int step = 0; step < 200000; ++step) {
    const size_t size = random() % (size_t{1} << (random() % 21));
    const unsigned char mark = static_cast<unsigned char>(random());
    if (blocks.size() < 400 && random() % 3) {
      void* p = nullptr;
      size_t align = 16;
      if (random() % 4 == 0) {
        align = size_t{8} << (random() % 14);
        REQUIRE(__wrap_posix_memalign(&p, align, size) == 0);
      } else if (random() % 3 == 0) {
        p = __wrap_calloc(1, size);
        for (size_t i = 0; i < size; ++i) REQUIRE(static_cast<unsigned char*>(p)[i] == 0);
      } else {
        p = __wrap_malloc(size);
      }
      REQUIRE(p && reinterpret_cast<uintptr_t>(p) % (align < 16 ? 16 : align) == 0);
      std::memset(p, mark, size);
      blocks.push_back({static_cast<unsigned char*>(p), size, mark});
    } else if (!blocks.empty()) {
      Block& b = blocks[random() % blocks.size()];
      whole(b, b.size);
      if (random() % 3 == 0) {
        b.data = static_cast<unsigned char*>(__wrap_realloc(b.data, size));
        REQUIRE(b.data);
        whole(b, size < b.size ? size : b.size);
        std::memset(b.data, b.mark = mark, b.size = size);
      } else {
        __wrap_free(b.data);
        b = blocks.back();
        blocks.pop_back();
      }
    }
  }
  for (const Block& b : blocks) whole(b, b.size), __wrap_free(b.data);
}

int main() {
  for (size_t size = 0; size < 300000; size += size < 5000 ? 1 : 777) {  // the last byte of every size is really there
    auto* p = static_cast<unsigned char*>(__wrap_malloc(size));
    auto* q = static_cast<unsigned char*>(__wrap_malloc(size));
    std::memset(p, 1, size), std::memset(q, 2, size);
    REQUIRE(!size || (p[size - 1] == 1 && p[0] == 1 && q[0] == 2));
    __wrap_free(p), __wrap_free(q);
  }
  char* foreign = strdup("from the C library");
  foreign = static_cast<char*>(__wrap_realloc(foreign, 100));
  REQUIRE(!std::strcmp(foreign, "from the C library"));
  __wrap_free(foreign);
  void* big = __wrap_malloc(size_t{300} << 20);
  REQUIRE(big);
  __wrap_free(big);
  REQUIRE(__wrap_malloc(size_t{300} << 20) == big);
  REQUIRE(!__wrap_malloc(SIZE_MAX) && !__wrap_calloc(SIZE_MAX, 2) && !__wrap_malloc(SIZE_MAX - 10));
  std::vector<std::thread> threads;
  for (int i = 0; i < 6; ++i) threads.emplace_back(Run, i);
  for (auto& thread : threads) thread.join();
  {  // blocks that one thread makes and another gives back do not use up memory
    std::vector<void*> blocks(1000);
    size_t highest = 0;
    for (int round = 0; round < 200; ++round) {
      std::thread([&] { for (void*& block : blocks) block = __wrap_malloc(10000); }).join();
      std::thread([&] { for (void* block : blocks) highest = std::max(highest, reinterpret_cast<size_t>(block)), __wrap_free(block); }).join();
    }
    REQUIRE(highest < 0x6000000000 + (size_t{2} << 30));
  }
  const double one = Speed(1), eight = Speed(8);
  std::printf("A million small blocks: %.0f ms in one thread, %.0f ms in 8 threads at once\n", one, eight);
  std::puts("PASS memory of the app: sizes, alignments, foreign blocks and 6 threads");
}

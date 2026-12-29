// SPDX-License-Identifier: GPL-3.0-or-later
// Runs ../src/threads_ps5.c on Linux. ../test-on-linux.sh links it with --wrap, as in an app.
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <thread>
#include <unistd.h>
#include <vector>

#include <pthread.h>
#include <sys/mman.h>
#include <sys/wait.h>

static std::atomic<uint64_t> taken = 0;
static bool no_memory = false;
extern "C" uint64_t ps5_map_memory(uint64_t size) {
  void* got = no_memory ? MAP_FAILED : mmap(nullptr, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
  return got == MAP_FAILED ? 0 : (taken += size, reinterpret_cast<uint64_t>(got));
}
extern "C" void ps5_count_stacks(unsigned* ours, unsigned* refused);

#define REQUIRE(x) \
  if (!(x)) std::printf("FAIL line %d: %s\n", __LINE__, #x), std::exit(1)

static std::atomic<int> ran = 0;
[[gnu::noinline]] static int Deep(int depth) {
  char room[16384];
  std::memset(room, depth, sizeof room);
  __asm__ volatile("" : : "r"(room) : "memory");  // so the compiler keeps the whole array
  return depth ? Deep(depth - 1) + room[16383] - static_cast<char>(depth) : 0;
}
static void* Count(void* argument) {
  REQUIRE(Deep(int(reinterpret_cast<intptr_t>(argument))) == 0);
  ++ran;
  return argument;
}
static void* Leave(void*) { ++ran; pthread_exit(reinterpret_cast<void*>(7)); }
static void* DetachSelf(void*) { pthread_detach(pthread_self()); ++ran; return nullptr; }
static void WaitFor(int count) { while (ran < count) usleep(1000); }

int main() {
  pthread_attr_t deep;
  pthread_attr_init(&deep);
  pthread_attr_setstacksize(&deep, 16 << 20);
  pthread_t thread;
  void* result = nullptr;
  REQUIRE(!pthread_create(&thread, &deep, Count, reinterpret_cast<void*>(800)) && !pthread_join(thread, &result) && result == reinterpret_cast<void*>(800));  // 12.5 of 16 MB
  REQUIRE(taken == 16u << 20);
  REQUIRE(!pthread_create(&thread, &deep, Leave, nullptr) && !pthread_join(thread, &result) && result == reinterpret_cast<void*>(7));
  REQUIRE(taken == 16u << 20);  // the same stack again
  ran = 0;
  for (int i = 0; i < 3000; ++i) {  // detached in three ways, a few at a time
    if (i % 3 == 0) std::thread([] { ++ran; }).detach();
    if (i % 3 == 1) REQUIRE(!pthread_create(&thread, nullptr, DetachSelf, nullptr));
    if (i % 3 == 2) {
      pthread_attr_t attributes;
      pthread_attr_init(&attributes);
      pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_DETACHED);
      pthread_attr_setstacksize(&attributes, 4 << 20);
      REQUIRE(!pthread_create(&thread, &attributes, Count, nullptr));
    }
    if (i % 10 == 9) WaitFor(i + 1), usleep(800);
  }
  WaitFor(3000);
  REQUIRE(taken < 400u << 20);  // 3000 stacks would be 12 GB
  std::vector<std::thread> makers;
  for (int i = 0; i < 6; ++i) makers.emplace_back([] { for (int n = 0; n < 1000; ++n) std::thread([] { ++ran; }).join(); });
  for (auto& maker : makers) maker.join();
  REQUIRE(ran == 9000);
  unsigned ours = 0, refused = 0;
  usleep(100000);
  REQUIRE(!pthread_create(&thread, &deep, Count, nullptr) && !pthread_join(thread, nullptr));  // also collects the last ones
  ps5_count_stacks(&ours, &refused);
  REQUIRE(ours == 0 && refused == 0);
  no_memory = true;
  pthread_attr_setstacksize(&deep, 32 << 20);
  REQUIRE(!pthread_create(&thread, &deep, Count, reinterpret_cast<void*>(1600)) && !pthread_join(thread, nullptr));  // the system's own stack
  ps5_count_stacks(&ours, &refused);
  REQUIRE(ours == 0 && refused == 1);
  no_memory = false;
  if (const pid_t child = fork(); child == 0) {
    const int error = pthread_create(&thread, &deep, Count, reinterpret_cast<void*>(2400));  // 37 of 32 MB
    if (!error) pthread_join(thread, nullptr);
    _exit(10 + error);
  } else {
    int status = 0;
    waitpid(child, &status, 0);
    REQUIRE(WIFSIGNALED(status));  // stopped by the guard
  }
  std::printf("PASS threads of the app: 9000 threads on %llu MB of stacks, detached, ended early, too deep, and without shared memory\n", static_cast<unsigned long long>(taken >> 20));
}

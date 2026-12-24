// SPDX-License-Identifier: GPL-3.0-or-later
// Part of PS5 RecompForge. Thread variables for programs built with -femulated-tls, in place of the toolkit's version.
//
// The toolkit frees a thread's variables before C++ runs their destructors: both use a thread key, and its key is made
// first. A 13.60 console showed that no destructor ran. Here one key does both, in the right order. The variables of a
// thread are in one mapping and take no lock, so a signal handler can use them while malloc is interrupted.
#include <atomic>
#include <cstdint>
#include <cstdlib>
#include <cstring>

#include <pthread.h>
#include <sys/mman.h>

namespace {

/// What the compiler writes for each variable. The names and order are fixed by the compiler.
struct Control {
  size_t size;
  size_t align;
  std::atomic<uintptr_t> offset;  // in a thread's block, 0 before the first use
  const void* value;              // null when the variable begins as zeros
};

struct Destructor {
  void (*function)(void*);
  void* object;
  Destructor* next;
};

/// The first bytes of a thread's block. The variables follow, each with a word in front that says that it has its value.
struct Block {
  Destructor* destructors;
  int rounds;
};

constexpr size_t kBlockSize = size_t{32} << 10;  // ReXGlue 0.15.0 uses less than 2 KB
constexpr int kRounds = 3;  // of the 4 in which the system calls key destructors, so that other keys can still use variables

std::atomic<uintptr_t> g_used = sizeof(Block);
pthread_key_t g_key;
pthread_once_t g_once = PTHREAD_ONCE_INIT;

void RunDestructors(Block* block) {
  while (Destructor* first = block->destructors) {
    block->destructors = first->next;
    first->function(first->object);
    std::free(first);
  }
}

void OnThreadEnd(void* data) {
  auto* block = static_cast<Block*>(data);
  pthread_setspecific(g_key, block);  // the system cleared it, and destructors can use variables
  RunDestructors(block);
  if (++block->rounds == kRounds) {
    pthread_setspecific(g_key, nullptr);
    munmap(block, kBlockSize);
  }
}

Block* GetBlock() {
  pthread_once(&g_once, [] {
    if (pthread_key_create(&g_key, OnThreadEnd) != 0) std::abort();
  });
  if (void* block = pthread_getspecific(g_key)) return static_cast<Block*>(block);
  void* block = mmap(nullptr, kBlockSize, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (block == MAP_FAILED || pthread_setspecific(g_key, block) != 0) std::abort();
  return static_cast<Block*>(block);
}

uintptr_t Place(Control* control) {
  const uintptr_t align = control->align < 16 ? 16 : control->align;
  uintptr_t used = g_used.load(std::memory_order_relaxed), at;
  do {
    at = (used + sizeof(uint64_t) + align - 1) & ~(align - 1);
    if (align > 0x4000 || at + control->size > kBlockSize) std::abort();  // kBlockSize is too small
  } while (!g_used.compare_exchange_weak(used, at + control->size, std::memory_order_relaxed));
  // When two threads are here for one variable, the first one counts and the other place stays empty.
  uintptr_t expected = 0;
  return control->offset.compare_exchange_strong(expected, at, std::memory_order_acq_rel) ? at : expected;
}

}  // namespace

extern "C" __attribute__((visibility("default"))) void* __emutls_get_address(Control* control) {
  uintptr_t at = control->offset.load(std::memory_order_acquire);
  if (!at) at = Place(control);
  char* object = reinterpret_cast<char*>(GetBlock()) + at;
  auto* ready = reinterpret_cast<uint64_t*>(object) - 1;
  if (!*ready) {
    if (control->value) std::memcpy(object, control->value, control->size);
    *ready = 1;
  }
  return object;
}

/// The C++ library calls this for each thread variable that has a destructor.
extern "C" __attribute__((visibility("default"))) int __cxa_thread_atexit_impl(void (*function)(void*), void* object, void*) {
  // Key destructors do not run for a thread that ends the whole program, such as the first one.
  static const int registered = std::atexit([] { RunDestructors(GetBlock()); });
  (void)registered;
  auto* made = static_cast<Destructor*>(std::malloc(sizeof(Destructor)));
  if (!made) return -1;
  Block* block = GetBlock();
  *made = {function, object, block->destructors};
  block->destructors = made;
  return 0;
}

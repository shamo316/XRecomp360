// SPDX-License-Identifier: GPL-3.0-or-later
// Part of PS5 RecompForge. What an installed app needs and ps5-payload-sdk only has for programs started by its own loader.
// An app may call the console's libraries and nothing else, so the toolkit's functions that make system calls are replaced.
#include <errno.h>
#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <wchar.h>

#include <ps5platform/kernel.h>

// ---- Memory
// The C library of an app has a small heap of its own, which the author of PS5_Vulkan found too small for the shader compiler.
// This one takes shared memory in big pieces. The linker sends the program's own calls here (--wrap). Memory that the C library
// itself handed out, as strdup does, is outside our range and goes back to it.
// Threads are spread over parts with a lock and free lists each. With one lock for all, the threads that compile shaders
// mostly waited for each other. A block goes back to the part it came from, so no part grows without end.

enum { kPieceShift = 26, kStep = 16, kClasses = 160, kParts = 32, kRunShift = 20 };
#define kBase UINT64_C(0x6000000000) // away from the driver's 0x4000000000 and from guest memory at 0x400000000
#define kEnd (kBase + (UINT64_C(64) << 30))
#define kPiece (UINT64_C(1) << kPieceShift)

void* __real_malloc(size_t);
void __real_free(void*);
void* __real_realloc(void*, size_t);

struct Header { // 16 bytes in front of each block
  uint16_t kind; // its size class
  uint16_t part; // where it came from
  uint32_t shift; // from the block's real start to this header, for big alignments
  uint64_t check;
};
#define kCheck UINT64_C(0x5245434f4d504647)

struct Part {
  pthread_mutex_t lock;
  uint64_t at, end; // what is left of the run that new blocks are cut from
  void* free[kClasses];
} __attribute__((aligned(128)));
static struct Part g_parts[kParts] = {[0 ... kParts - 1] = {.lock = PTHREAD_MUTEX_INITIALIZER}};
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER; // for new memory only
static uint64_t g_next = kBase, g_piece_at, g_piece_end;

/// Four sizes for each power of two: 64, 80, 96, 112, 128, 160 ... The smallest is 32.
static size_t ClassSize(unsigned kind) {
  if (kind < 2) return 32 + kind * 16;
  kind -= 2;
  return (size_t)(4 + kind % 4) << (4 + kind / 4);
}

static unsigned ClassFor(size_t size) {
  if (size <= 48) return size > 32;
  const unsigned top = 63 - (unsigned)__builtin_clzll(size - 1); // 2^top < size <= 2^(top + 1)
  if (top < 6) return 2; // 49 to 64
  const unsigned part = (unsigned)((size - 1) >> (top - 2)) & 3;
  return 2 + (top - 6) * 4 + part + 1;
}

/// New memory from the console. g_lock is held.
static uint64_t Map(uint64_t size) {
  int64_t physical = -1;
  if (g_next + size > kEnd || sceKernelAllocateDirectMemory(0, sceKernelGetDirectMemorySize(), size, 0x200000, PS5_KERNEL_DIRECT_TYPE_CPU, &physical) != 0) return 0;
  void* place = (void*)g_next;
  if (sceKernelMapDirectMemory(&place, size, 0x33, 0, physical, 0x200000) != 0) {
    sceKernelReleaseDirectMemory(physical, size);
    return 0;
  }
  if ((uint64_t)place != g_next) {
    sceKernelMunmap(place, size);
    sceKernelReleaseDirectMemory(physical, size);
    return 0;
  }
  g_next += size;
  return (uint64_t)place;
}

/// All that Map has taken. None of it goes back.
uint64_t ps5_mapped_memory(void);
uint64_t ps5_mapped_memory(void) {
  pthread_mutex_lock(&g_lock);
  const uint64_t size = g_next - kBase;
  pthread_mutex_unlock(&g_lock);
  return size;
}

/// Memory in steps of 2 MB, also for threads_ps5.c.
uint64_t ps5_map_memory(uint64_t size);
uint64_t ps5_map_memory(uint64_t size) {
  pthread_mutex_lock(&g_lock);
  const uint64_t place = Map(size);
  pthread_mutex_unlock(&g_lock);
  return place;
}

/// A run of a piece, from which a part cuts its blocks, or one block of its own when it is big.
static uint64_t TakeRun(uint64_t size) {
  pthread_mutex_lock(&g_lock);
  if (g_piece_end - g_piece_at < size) {
    const uint64_t piece = Map(kPiece);
    if (piece) g_piece_at = piece, g_piece_end = piece + kPiece;
  }
  uint64_t start = 0;
  if (g_piece_end - g_piece_at >= size) start = g_piece_at, g_piece_at += size;
  pthread_mutex_unlock(&g_lock);
  return start;
}

static pthread_once_t g_once = PTHREAD_ONCE_INIT;
static pthread_key_t g_key;
static bool g_has_key;
static void MakeKey(void) { g_has_key = pthread_key_create(&g_key, NULL) == 0; }

/// Threads take the parts in turn.
static unsigned PartOfThread(void) {
  static unsigned next;
  pthread_once(&g_once, MakeKey);
  if (!g_has_key) return 0;
  uintptr_t number = (uintptr_t)pthread_getspecific(g_key);
  if (!number) {
    number = 1 + __atomic_fetch_add(&next, 1, __ATOMIC_RELAXED) % kParts;
    pthread_setspecific(g_key, (void*)number);
  }
  return (unsigned)number - 1;
}

static bool IsOurs(const void* pointer) { return (uint64_t)pointer >= kBase && (uint64_t)pointer < kEnd; }

static struct Header* HeaderOf(void* pointer) {
  struct Header* header = (struct Header*)pointer - 1;
  if (header->check != kCheck) abort(); // freed twice, or written over
  return header;
}

/// A block and everything behind its header. Big blocks are kept for later use like small ones.
static void* Take(size_t size, size_t alignment) {
  if (alignment < kStep) alignment = kStep;
  const size_t extra = sizeof(struct Header) + (alignment > kStep ? alignment : 0);
  if (size > (UINT64_C(1) << 36) || alignment > (1u << 24)) return NULL;
  const unsigned kind = ClassFor(size + extra);
  if (kind >= kClasses) return NULL;
  const size_t whole = ClassSize(kind);
  const unsigned number = PartOfThread();
  struct Part* part = &g_parts[number];
  pthread_mutex_lock(&part->lock);
  uint64_t start = (uint64_t)part->free[kind];
  if (start) {
    part->free[kind] = *(void**)start;
  } else if (whole <= (1u << kRunShift) / 8) {
    if (part->end - part->at < whole) {
      const uint64_t run = TakeRun(1u << kRunShift);
      if (run) part->at = run, part->end = run + (1u << kRunShift);
    }
    if (part->end - part->at >= whole) start = part->at, part->at += whole;
  }
  pthread_mutex_unlock(&part->lock);
  if (!start && whole > (1u << kRunShift) / 8) start = whole > kPiece / 4 ? ps5_map_memory((whole + 0x1FFFFF) & ~UINT64_C(0x1FFFFF)) : TakeRun(whole);
  if (!start) return NULL;
  const uint64_t user = (start + sizeof(struct Header) + alignment - 1) & ~(uint64_t)(alignment - 1);
  struct Header* header = (struct Header*)user - 1;
  *header = (struct Header){.kind = (uint16_t)kind, .part = (uint16_t)number, .shift = (uint32_t)((uint64_t)header - start), .check = kCheck};
  return (void*)user;
}

static size_t Room(void* pointer) {
  const struct Header* header = HeaderOf(pointer);
  return ClassSize(header->kind) - header->shift - sizeof(struct Header);
}

void* __wrap_malloc(size_t size) {
  void* block = Take(size, kStep);
  if (!block) errno = ENOMEM;
  return block;
}

void __wrap_free(void* pointer) {
  if (!IsOurs(pointer)) {
    if (pointer) __real_free(pointer);
    return;
  }
  struct Header* header = HeaderOf(pointer);
  const unsigned kind = header->kind;
  struct Part* part = &g_parts[header->part];
  void** start = (void**)((char*)header - header->shift);
  header->check = 0;
  pthread_mutex_lock(&part->lock);
  *start = part->free[kind];
  part->free[kind] = start;
  pthread_mutex_unlock(&part->lock);
}

void* __wrap_calloc(size_t count, size_t size) {
  size_t all;
  if (__builtin_mul_overflow(count, size, &all)) return errno = ENOMEM, NULL;
  void* block = __wrap_malloc(all);
  return block ? memset(block, 0, all) : NULL;
}

void* __wrap_realloc(void* pointer, size_t size) {
  if (!pointer) return __wrap_malloc(size);
  if (!IsOurs(pointer)) return __real_realloc(pointer, size);
  const size_t room = Room(pointer);
  if (size <= room && size >= room / 2) return pointer;
  void* block = __wrap_malloc(size);
  if (!block) return NULL;
  memcpy(block, pointer, size < room ? size : room);
  __wrap_free(pointer);
  return block;
}

int __wrap_posix_memalign(void** result, size_t alignment, size_t size) {
  if (alignment < sizeof(void*) || (alignment & (alignment - 1))) return EINVAL;
  void* block = Take(size, alignment);
  if (!block) return ENOMEM;
  *result = block;
  return 0;
}

void* __wrap_aligned_alloc(size_t alignment, size_t size) {
  void* block = NULL;
  const int error = __wrap_posix_memalign(&block, alignment < sizeof(void*) ? sizeof(void*) : alignment, size);
  if (error) errno = error;
  return block;
}

#ifdef __PROSPERO__
// ---- Start
/// The console starts apps with very small numbers rounded to zero. C++ code expects the usual rules.
void ps5_fp_ieee(void);
void ps5_fp_ieee(void) {
  const uint32_t vector = 0x1F80;
  const uint16_t old = 0x037F;
  __asm__ volatile("ldmxcsr %0\n\tfldcw %1" : : "m"(vector), "m"(old));
}

// ---- C library
// Weak, because ReXGlue needs the toolkit's fuller set (no-locale.o), which has these names too.
#define WEAK __attribute__((weak))
typedef void* Locale;
WEAK Locale newlocale(int mask, const char* name, Locale base);
WEAK Locale newlocale(int mask, const char* name, Locale base) {
  (void)mask, (void)name, (void)base;
  return (Locale)1; // always the C locale, which an app starts with
}
WEAK void freelocale(Locale locale);
WEAK void freelocale(Locale locale) { (void)locale; }
WEAK double strtod_l(const char* text, char** end, Locale locale);
WEAK double strtod_l(const char* text, char** end, Locale locale) { return (void)locale, strtod(text, end); }
WEAK float strtof_l(const char* text, char** end, Locale locale);
WEAK float strtof_l(const char* text, char** end, Locale locale) { return (void)locale, strtof(text, end); }

void __assert(const char* function, const char* file, int line, const char* text);
void __assert(const char* function, const char* file, int line, const char* text) {
  fprintf(stderr, "assertion failed: %s, %s:%d, %s\n", text, file, line, function ? function : "");
  abort();
}

// Asked for by debugging parts of the driver only. An app cannot do these, and says so.
#define REFUSE(type, name, arguments, result) \
  type name arguments;                        \
  type name arguments { return errno = ENOTSUP, result; }
#pragma clang diagnostic ignored "-Wunused-parameter"
#pragma clang diagnostic ignored "-Wincompatible-library-redeclaration"
REFUSE(FILE*, popen, (const char* command, const char* mode), NULL)
REFUSE(int, pclose, (FILE* file), -1)
REFUSE(int, mkstemp, (char* name), -1)
REFUSE(int, mkstemps, (char* name, int length), -1)
REFUSE(ptrdiff_t, readlink, (const char* path, char* target, size_t size), -1)
REFUSE(int, dladdr, (const void* address, void* info), 0)
REFUSE(int, __xuname, (int size, void* names), -1)
// Asked for by the C++ library and ReXGlue: links, access rights, users, a second process, and finding out what a file is.
REFUSE(int, fchmodat, (int folder, const char* path, mode_t mode, int flags), -1)
REFUSE(int, openat, (int folder, const char* path, int flags, ...), -1)
REFUSE(int, unlinkat, (int folder, const char* path, int flags), -1)
REFUSE(int, utimensat, (int folder, const char* path, const struct timespec times[2], int flags), -1)
REFUSE(int, link, (const char* path, const char* target), -1)
REFUSE(int, symlink, (const char* path, const char* target), -1)
REFUSE(long, pathconf, (const char* path, int name), -1)
REFUSE(int, fork, (void), -1)
REFUSE(int, getpwuid_r, (unsigned user, void* entry, char* buffer, size_t size, void** result), ENOTSUP)
REFUSE(int, isatty, (int file), 0)
REFUSE(size_t, backtrace, (void** places, size_t count), 0)
void openlog(const char* name, int options, int facility);
void openlog(const char* name, int options, int facility) {}

// Text with at most so many bytes or characters, which the console's library does not have.
size_t mbsnrtowcs(wchar_t* target, const char** source, size_t bytes, size_t room, mbstate_t* state);
size_t mbsnrtowcs(wchar_t* target, const char** source, size_t bytes, size_t room, mbstate_t* state) {
  static mbstate_t own;
  if (!state) state = &own;
  const char* at = *source;
  size_t count = 0;
  while (bytes && (!target || count < room)) {
    wchar_t letter = 0;
    const size_t used = mbrtowc(&letter, at, bytes, state);
    if (used == (size_t)-1) {
      if (target) *source = at;
      return used;
    }
    if (target && used != (size_t)-2) target[count] = letter;
    if (used == 0) { // the end of the text
      if (target) *source = NULL;
      return count;
    }
    if (used == (size_t)-2) { // the last letter is not complete
      at += bytes;
      break;
    }
    at += used, bytes -= used, ++count;
  }
  if (target) *source = at;
  return count;
}

size_t wcsnrtombs(char* target, const wchar_t** source, size_t letters, size_t room, mbstate_t* state);
size_t wcsnrtombs(char* target, const wchar_t** source, size_t letters, size_t room, mbstate_t* state) {
  static mbstate_t own;
  if (!state) state = &own;
  const wchar_t* at = *source;
  size_t count = 0;
  for (; letters; --letters, ++at) {
    char bytes[16];
    const size_t used = wcrtomb(bytes, *at, state);
    if (used == (size_t)-1) {
      if (target) *source = at;
      return used;
    }
    if (target) {
      if (count + used > room) break;
      memcpy(target + count, bytes, used);
    }
    if (!*at) {
      if (target) *source = NULL;
      return count + used - 1;
    }
    count += used;
  }
  if (target) *source = at;
  return count;
}

/// Random numbers from the processor.
uint32_t arc4random(void);
__attribute__((target("rdrnd"))) uint32_t arc4random(void) {
  unsigned value = 0;
  while (!__builtin_ia32_rdrand32_step(&value)) {}
  return value;
}
#endif

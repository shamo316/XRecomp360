// SPDX-License-Identifier: GPL-3.0-or-later
// Stands in for the console's direct memory and its 16 KB pages, so memory_ps5.cpp can run on Linux.
#define _GNU_SOURCE
#include <fcntl.h>
#include <pthread.h>
#include <stdint.h>
#include <sys/mman.h>
#include <unistd.h>
static int file = -1;
static intptr_t end = 0x10000000;  // Nothing begins at 0, so a mixed up offset shows.
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
// Only for our own code. LLVM in the software renderer asked it too, and then took the right to write from the 4 KB pages next to its own.
__attribute__((visibility("hidden"))) int getpagesize(void) { return 0x4000; }
int sceKernelAllocateMainDirectMemory(size_t size, size_t alignment, int type, intptr_t* physical) {
  if (type != 0 || (size | alignment) & 0x3FFF) return (int)0x80020016;
  pthread_mutex_lock(&lock);
  if (file < 0) file = memfd_create("direct", 0);
  *physical = end;
  end += (intptr_t)size;
  int result = ftruncate(file, end);
  pthread_mutex_unlock(&lock);
  return result;
}
int sceKernelMapDirectMemory(void** address, size_t size, int protection, int flags, intptr_t physical, size_t alignment) {
  (void)flags; (void)alignment;
  if (((uintptr_t)*address | size | (uintptr_t)physical) & 0x3FFF) return (int)0x80020016;
  void* made = mmap(*address, size, protection & 3, MAP_SHARED, file, physical);
  if (made == MAP_FAILED) return (int)0x8002000C;
  *address = made;
  return 0;
}
int sceKernelReleaseDirectMemory(intptr_t physical, size_t size) {
  return fallocate(file, 0x3 /* punch a hole, keep the size */, physical, (off_t)size);
}

// ReXGlue's window code for Linux is compiled in but never used here, so the X11 library is not needed.
void* XGetXCBConnection(void* display);
void* XGetXCBConnection(void* display) { return (void)display, (void*)0; }

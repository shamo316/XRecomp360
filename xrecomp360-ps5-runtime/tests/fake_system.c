// SPDX-License-Identifier: GPL-3.0-or-later
// Stands in for the few console functions of the system test. Everything else in that test is the real Linux.
#define _GNU_SOURCE
#include <stdint.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
static int fd = -1;
uint32_t kernel_get_fw_version(void) { return 0x13600000; }
size_t sceKernelGetDirectMemorySize(void) { return 0; }
int sceKernelAllocateMainDirectMemory(size_t s, size_t a, int t, intptr_t *p) { (void)a; (void)t; *p = 0; fd = memfd_create("direct", 0); return ftruncate(fd, (off_t)s); }
int sceKernelMapDirectMemory(void **v, size_t s, int p, int f, intptr_t o, size_t a) { (void)p; (void)a; *v = mmap(*v, s, PROT_READ | PROT_WRITE, MAP_SHARED | (f & 0x10 ? MAP_FIXED : 0), fd, o); return *v == MAP_FAILED; }
int sceKernelReleaseDirectMemory(intptr_t p, size_t s) { (void)p; (void)s; return close(fd); }
uint64_t sceKernelGetTscFrequency(void) { return 1000000000; }
uint64_t sceKernelReadTsc(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (uint64_t)t.tv_sec * 1000000000 + (uint64_t)t.tv_nsec; }

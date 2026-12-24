// SPDX-License-Identifier: GPL-3.0-or-later
// Part of PS5 RecompForge. Console functions that PS5_Mesa needs, declared by hand. PS5_Mesa expects this file from its
// author's own toolkit; this one works with ps5-payload-sdk. No Sony SDK header was used.
// Protection 0x33 and memory type 12 were tried on a 13.60 console with ../../../systest.
#pragma once
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define PS5_KERNEL_PAGE_SIZE 0x4000u
#define PS5_KERNEL_DIRECT_ALIGNMENT 0x10000u
#define PS5_KERNEL_DIRECT_TYPE_CPU 12 // cached for the processor, which flushes what the screen reads
#define PS5_KERNEL_MAP_FIXED 0x10
#define PS5_KERNEL_PROT_CPU_READ 0x01
#define PS5_KERNEL_PROT_CPU_WRITE 0x02
#define PS5_KERNEL_PROT_GPU_READ 0x10
#define PS5_KERNEL_PROT_GPU_WRITE 0x20

int64_t sceKernelGetDirectMemorySize(void);
int32_t sceKernelAllocateDirectMemory(int64_t first, int64_t end, size_t size, size_t alignment, int32_t type, int64_t *physical);
int32_t sceKernelAvailableDirectMemorySize(int64_t first, int64_t end, size_t alignment, int64_t *physical, size_t *size);
int32_t sceKernelMapDirectMemory(void **address, size_t size, int32_t protection, int32_t flags, int64_t physical, size_t alignment);
int32_t sceKernelReleaseDirectMemory(int64_t physical, size_t size);
int32_t sceKernelReserveVirtualRange(void **address, size_t size, int32_t flags, size_t alignment);
int32_t sceKernelMprotect(const void *address, size_t size, int32_t protection);
int32_t sceKernelMunmap(void *address, size_t size);

#ifdef __cplusplus
}
#endif

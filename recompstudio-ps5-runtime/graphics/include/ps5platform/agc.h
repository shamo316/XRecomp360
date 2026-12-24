// SPDX-License-Identifier: GPL-3.0-or-later
// Part of PS5 RecompForge. Console functions that PS5_Mesa needs, declared by hand. PS5_Mesa expects this file from its
// author's own toolkit; this one works with ps5-payload-sdk. No Sony SDK header was used.
// The names are in the stubs of ps5-payload-sdk. Argument order and numbers were read in PS5_Vulkan and PS5_Mesa.
#pragma once
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define PS5_AGC_INIT_VERSION 8u

struct ps5_agc_submit_description {
  const uint32_t *words;
  uint32_t word_count;
  uint8_t flag;
  uint8_t padding[3];
};
_Static_assert(sizeof(struct ps5_agc_submit_description) == 16, "submit description");

int32_t sceAgcInit(uint32_t version);
int32_t sceAgcSuspendPoint(void);
int32_t sceAgcDriverSubmitDcb(void *description);
int32_t sceAgcDriverSetTFRing(uintptr_t address, uint32_t size);
int32_t sceAgcDriverSetHsOffchipParam(uint32_t granularity, uint32_t buffering);

#ifdef __cplusplus
}
#endif

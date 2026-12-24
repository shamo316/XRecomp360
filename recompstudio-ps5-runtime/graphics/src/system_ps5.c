// SPDX-License-Identifier: GPL-3.0-or-later
// Part of PS5 RecompForge. The two names that the driver needs and ps5-payload-sdk does not have.
#include <errno.h>
#include <stdio.h>

// Clang asks this structure for processor features. The driver only asks for AVX2 (bit 10), which the PS5's processor has.
__attribute__((visibility("hidden"))) struct {
  unsigned vendor, type, subtype, features[1];
} __cpu_model = {.features = {1u << 10}};

// The driver writes readable shader code and hang reports with this, when it is asked to or when its shader compiler
// finds a mistake in itself. A null result means "no text" to the first two; the third would then crash.
FILE* open_memstream(char** text, size_t* size);
FILE* open_memstream(char** text, size_t* size) {
  *text = NULL;
  *size = 0;
  errno = ENOTSUP;
  return NULL;
}

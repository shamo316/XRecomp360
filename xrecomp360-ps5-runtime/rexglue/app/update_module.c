// SPDX-License-Identifier: GPL-3.0-or-later
// The loaded program's side of small updates: does for it what app_crt.cpp of PS5_Vulkan does for an installed program.
#include <stddef.h>
#include <stdlib.h>
#include <unistd.h>

#include "update.h"

#define HIDDEN __attribute__((visibility("hidden")))
typedef void (*Function)(void);
extern HIDDEN Function __preinit_array_start[], __preinit_array_end[], __init_array_start[], __init_array_end[], __fini_array_start[], __fini_array_end[];
extern HIDDEN const struct UpdateImport update_imports[], update_imports_end[];
int main(int argc, char** argv);
void ps5_fp_ieee(void);

struct UpdateReport update_report;
const char *update_names_file, *update_settings_file;
static const char* g_mark;
static int g_argc;
static char** g_argv;

void update_worked(void) {
  const char* mark = __atomic_exchange_n(&g_mark, NULL, __ATOMIC_ACQ_REL);
  if (mark) unlink(mark);
}

static void Finish(void) {
  for (Function* at = __fini_array_end; at != __fini_array_start;) (*--at)();
}

static int Start(const struct UpdateHost* host) {
  if (host->size != sizeof *host || host->format != kUpdateFormat) return -1;
  // Nothing of the console may be used before this. A function that it does not have is 0 here. Without some of them the installed program runs
  // well too, because a library asks for them and nothing calls them. Those are only written down.
  int missing = 0;
  for (const volatile struct UpdateImport* one = update_imports; one != update_imports_end; ++one) {
    if (one->place) continue;
    const int known = host->is_missing_too(one->name);
    missing += !known;
    host->log(one->name, (uint64_t)known);
  }
  if (missing) return missing;
  update_report = *host->report;
  update_names_file = host->names_file, update_settings_file = host->settings_file, g_mark = host->mark_file, g_argc = host->argc, g_argv = host->argv;
#ifdef __PROSPERO__
  ps5_fp_ieee();
#endif
  atexit(Finish);
  for (Function* at = __preinit_array_start; at != __preinit_array_end; ++at) (*at)();
  for (Function* at = __init_array_start; at != __init_array_end; ++at) (*at)();
  exit(main(g_argc, g_argv));
}

__attribute__((visibility("default"), used, aligned(16))) const struct UpdateTable update_table = {{UPDATE_MAGIC_0, UPDATE_MAGIC_1}, kUpdateFormat, 0, Start, {0}};

/// Called by the console while it loads the module. Anything but 0 would make it refuse. The program must not start here, inside the loader.
__attribute__((visibility("default"))) int module_start(size_t size, const void* data);
int module_start(size_t size, const void* data) { return (void)size, (void)data, 0; }

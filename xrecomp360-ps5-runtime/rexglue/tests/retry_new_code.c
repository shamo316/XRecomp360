// SPDX-License-Identifier: GPL-3.0-or-later
// Only for run.sh. Mesa's software renderer writes x86-64 code while it runs. In the Linux machine on an Apple Mac, Rosetta translates x86-64
// code, and there the first use of such code can end in a memory fault on a page that is allowed to run. Trying again works. This library is
// loaded in front of the program and tries again up to three times. Every other fault goes to the program's own handler.
// It also refuses the file calls that the console does not have or could refuse.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <signal.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <ucontext.h>

static struct sigaction program;
static __thread char* last;
static __thread int tries;

static void OnFault(int number, siginfo_t* info, void* context) {
  char* at = (char*)((ucontext_t*)context)->uc_mcontext.gregs[REG_RIP];
  char* fault = info->si_addr;
  if (fault >= at && fault < at + 16) {  // reading the instruction itself
    if (at != last) last = at, tries = 0;
    if (tries++ < 3 && mprotect((void*)((unsigned long)fault & ~4095UL), 4096, PROT_READ | PROT_EXEC) == 0) return;
  }
  if (program.sa_flags & SA_SIGINFO) program.sa_sigaction(number, info, context);
  else signal(SIGSEGV, SIG_DFL);
}

int sigaction(int number, const struct sigaction* wanted, struct sigaction* old) {
  static int (*real)(int, const struct sigaction*, struct sigaction*);
  if (!real) real = dlsym(RTLD_NEXT, "sigaction");
  if (number != SIGSEGV) return real(number, wanted, old);
  if (old) *old = program;
  if (!wanted) return 0;
  program = *wanted;
  struct sigaction ours = *wanted;
  if (wanted->sa_handler != SIG_DFL) ours.sa_sigaction = OnFault, ours.sa_flags |= SA_SIGINFO;
  return real(number, &ours, 0);
}

int renameat2(int from_folder, const char* from, int to_folder, const char* to, unsigned flags) { return errno = ENOSYS, -1; }
int link(const char* path, const char* target) { return errno = ENOTSUP, -1; }
int lstat(const char* path, struct stat* out) { return errno = EPERM, -1; }

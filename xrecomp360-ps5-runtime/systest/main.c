// SPDX-License-Identifier: GPL-3.0-or-later
// PS5 RecompForge system test: does the console offer the memory, threads, faults, clock and files that ReXGlue 0.15.0 needs?
// Each check prints "Now:" first, so that the last line tells where the program was if the console stops it.
// It writes only below /data/recompforge and removes its test files.
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <semaphore.h>
#include <signal.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <ucontext.h>
#include <unistd.h>

#ifdef __PROSPERO__
#include <ps5/kernel.h>
#define FOLDER "/data/recompforge"
#else
uint32_t kernel_get_fw_version(void);
#define FOLDER "."
#endif
// Declared by hand, as in ../selftest/console.h. The two clock functions are as the gta4-ps5 project declares them.
int sceKernelAllocateMainDirectMemory(size_t size, size_t alignment, int type, intptr_t *physical);
int sceKernelMapDirectMemory(void **address, size_t size, int protection, int flags, intptr_t physical, size_t alignment);
int sceKernelReleaseDirectMemory(intptr_t physical, size_t size);
size_t sceKernelGetDirectMemorySize(void);
uint64_t sceKernelGetTscFrequency(void);
uint64_t sceKernelReadTsc(void);

#define MB ((size_t)1 << 20)

static FILE *log_file;
static int passed, failed;
static void say(const char *format, ...) {
  char line[400];
  va_list list;
  va_start(list, format);
  vsnprintf(line, sizeof line, format, list);
  va_end(list);
  printf("%s\n", line);
  fflush(stdout);
  if (log_file) { fprintf(log_file, "%s\n", line); fflush(log_file); }
}
static bool check(bool good, const char *format, ...) {
  char text[300];
  va_list list;
  va_start(list, format);
  vsnprintf(text, sizeof text, format, list);
  va_end(list);
  say("  %s %s", good ? "PASS" : "FAIL", text);
  if (good) passed++; else failed++;
  return good;
}
static double now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec + t.tv_nsec / 1e9;
}

// ---- Memory types. Type 3, from the SDL port, is fast to write and very slow to read (0.2 GB/s on the first console).
// The toolkit does not say what the numbers mean, so this measures them and the later checks use the best one.
static int best_type = 3, best_protection = 0x33;

static void test_memory_types(void) {
  say("Now: speed of the memory types");
  enum { SIZE = 32 << 20, WORDS = SIZE / 8, ALIGN = 0x20000 };
  double best = 0;
  for (int type = 0; type < 16; type++) {
    intptr_t physical = 0;
    if (sceKernelAllocateMainDirectMemory(SIZE, ALIGN, type, &physical)) continue;
    // 0x33 is what the SDL port uses. 3 is plain reading and writing by the processor.
    static const int protections[] = {0x33, 3};
    for (int p = 0; p < 2; p++) {
      void *address = NULL;
      int result = sceKernelMapDirectMemory(&address, SIZE, protections[p], 0, physical, ALIGN);
      if (result) { say("  Type %2d, protection 0x%02x: not mapped (0x%08x)", type, protections[p], (unsigned)result); continue; }
      say("  Type %2d, protection 0x%02x: trying", type, protections[p]);
      uint64_t *memory = address;
      double write = 0, read = 0;
      size_t wrong = 0;
      for (int round = 0; round < 2; round++) { // the second round has all pages in place
        double a = now();
        for (size_t i = 0; i < WORDS; i++) memory[i] = i * 0x9E3779B97F4A7C15ull + (uint64_t)round;
        atomic_thread_fence(memory_order_seq_cst);
        double b = now();
        for (size_t i = 0; i < WORDS; i++) wrong += memory[i] != i * 0x9E3779B97F4A7C15ull + (uint64_t)round;
        double c = now();
        write = SIZE / (b - a) / 1e9;
        read = SIZE / (c - b) / 1e9;
      }
      atomic_ulong *counter = (atomic_ulong *)address;
      atomic_store(counter, 0);
      double a = now();
      for (int i = 0; i < 100000; i++) atomic_fetch_add(counter, 1);
      double each = (now() - a) / 100000 * 1e9;
      bool good = !wrong && atomic_load(counter) == 100000;
      say("    write %.1f GB/s, read %.1f GB/s, %.0f ns for an atomic add%s", write, read, each, good ? "" : ", WRONG DATA");
      // A graphics-capable protection comes first, so another one must be clearly faster to win.
      double score = write < read ? write : read;
      if (good && score > best * 1.2) { best = score; best_type = type; best_protection = protections[p]; }
      munmap(address, SIZE);
    }
    sceKernelReleaseDirectMemory(physical, SIZE);
  }
  check(best > 2, "type %d with protection 0x%02x is the best for the processor: at least %.1f GB/s both ways. It is used from here on", best_type, best_protection, best);
}

// ---- Guest memory: the views of ReXGlue 0.15.0, src/kernel/memory.cpp (BSD-3-Clause), as start, size and place in the block.
static const struct { uint64_t start, size, place; } views[] = {
  {0x00000000, 0x40000000, 0x000000000}, {0x40000000, 0x3F000000, 0x040000000}, {0x7F000000, 0x01000000, 0x100000000},
  {0x80000000, 0x10000000, 0x080000000}, {0x90000000, 0x10000000, 0x080000000}, {0xA0000000, 0x20000000, 0x100000000},
  {0xC0000000, 0x20000000, 0x100000000}, {0xE0000000, 0x20000000, 0x100000000}, // 0x100001000, rounded down to a 16 KB page
  {0x100000000, 0x20000000, 0x100000000}};
enum { VIEWS = sizeof views / sizeof *views };
#define GUEST_SIZE 0x120000000ull
static uint8_t *guest;

static intptr_t guest_physical;
static bool guest_allocated;

/// The first console run showed that a shared block of 4.5 GB is refused, so this only finds out how large one can be.
static void measure_shared_memory(void) {
  size_t largest = 0;
  int refused = 0;
  for (size_t size = 64 * MB; size <= 4096 * MB; size *= 2) {
#ifdef SHM_ANON
    int fd = shm_open(SHM_ANON, O_RDWR | O_CREAT | O_EXCL, 0600);
#else
    int fd = shm_open("/recompforge", O_RDWR | O_CREAT | O_EXCL, 0600);
    shm_unlink("/recompforge");
#endif
    bool good = fd >= 0 && !ftruncate(fd, (off_t)size);
    if (!good) refused = errno;
    if (fd >= 0) close(fd);
    if (!good) break;
    largest = size;
  }
  say("  Ordinary shared memory: %zu MB is accepted%s%s", largest / MB, refused ? ", twice as much is refused: " : "", refused ? strerror(refused) : "");
}

/// Places every view at its address. `fixed` replaces what is there, so the range must be reserved.
static bool map_views(uint8_t *base, bool fixed) {
  for (int v = 0; v < VIEWS; v++) {
    void *wanted = base + views[v].start, *at = wanted;
    int result = sceKernelMapDirectMemory(&at, views[v].size, best_protection, fixed ? MAP_FIXED : 0, guest_physical + (intptr_t)views[v].place, 0x4000);
    if (!result && at == wanted) continue;
    say("  View %d at %p: 0x%08x%s", v, wanted, (unsigned)result, result ? "" : ", placed somewhere else");
    if (!result) munmap(at, views[v].size);
    if (!fixed) while (v--) munmap(base + views[v].start, views[v].size);
    return false;
  }
  return true;
}

static void test_guest_memory(void) {
  say("Now: guest memory, 4.5 GB of direct memory in 9 views");
  measure_shared_memory();
  int result = sceKernelAllocateMainDirectMemory(GUEST_SIZE, 0x200000, best_type, &guest_physical);
  if (!check(result == 0, "4.5 GB allocated (0x%08x)", (unsigned)result)) {
    for (size_t size = 4096 * MB; size >= 512 * MB; size -= 512 * MB) {
      intptr_t physical;
      if (sceKernelAllocateMainDirectMemory(size, 0x200000, best_type, &physical)) continue;
      sceKernelReleaseDirectMemory(physical, size);
      say("  The largest block that is accepted: %zu MB", size / MB);
      break;
    }
    return;
  }
  guest_allocated = true;
  // First the way ReXGlue uses on the Mac: reserve one range, then place the views in it. The first console refused this.
  uint8_t *range = mmap(NULL, GUEST_SIZE, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0);
  if (range == MAP_FAILED) say("  Reserving the range failed: %s", strerror(errno));
  else if (map_views(range, true)) guest = range;
  else munmap(range, GUEST_SIZE);
  bool reserved = guest != NULL;
  // Then the way it uses on Linux: ask for free places.
  for (int n = 33; !guest && n < 44; n++) if (map_views((uint8_t *)((uintptr_t)1 << n), false)) guest = (uint8_t *)((uintptr_t)1 << n);
  if (!check(guest != NULL, "all views are in place%s, base %p", !guest ? "" : reserved ? " in a reserved range" : " at a chosen address", (void *)guest)) return;

  int wrong = 0;
  for (int from = 0; from < VIEWS; from++) {
    for (uint64_t offset = 0; offset < views[from].size; offset += 0x00FF4000) { // one page in each 16 MB
      uint64_t place = views[from].place + offset;
      uint32_t value = (uint32_t)(place >> 8) ^ (uint32_t)from << 28 ^ 0x5A5A5A5A;
      *(volatile uint32_t *)(guest + views[from].start + offset) = value;
      for (int to = 0; to < VIEWS; to++)
        if (place >= views[to].place && place < views[to].place + views[to].size && *(volatile uint32_t *)(guest + views[to].start + place - views[to].place) != value) wrong++;
    }
  }
  check(wrong == 0, "every view shows what another one wrote (%d differences)", wrong);
}

/// An Xbox 360 has 512 MB, so a game can use that much. This really fills it.
static void test_memory_amount(void) {
  if (!guest) return;
  say("Now: filling the 512 MB of an Xbox 360, in steps of 64 MB");
  uint64_t *memory = (uint64_t *)(guest + 0x100000000ull);
  size_t words = 64 * MB / 8, wrong = 0;
  double start = now();
  for (size_t step = 0; step < 8; step++) {
    for (size_t i = 0; i < words; i++) memory[step * words + i] = (step * words + i) * 0x9E3779B97F4A7C15ull;
    say("  %zu MB written", (step + 1) * 64);
  }
  atomic_thread_fence(memory_order_seq_cst);
  double written = now();
  uint64_t *mirror = (uint64_t *)(guest + 0xA0000000ull);
  for (size_t i = 0; i < 8 * words; i++) wrong += mirror[i] != i * 0x9E3779B97F4A7C15ull;
  double finished = now();
  check(0.5 / (finished - written) > 1, "reading it is fast enough for a game to be possible (%.1f GB/s, more than 1 needed)", 0.5 / (finished - written));
  // For comparison, because direct memory can be slow for the processor.
  uint64_t *normal = malloc(64 * MB);
  if (normal) {
    double a = now();
    for (size_t i = 0; i < words; i++) normal[i] = i * 0x9E3779B97F4A7C15ull;
    double b = now();
    uint64_t sum = 0;
    for (size_t i = 0; i < words; i++) sum += normal[i];
    volatile uint64_t keep = sum;
    (void)keep;
    say("  Ordinary memory: write %.1f GB/s, read %.1f GB/s", 0.0625 / (b - a), 0.0625 / (now() - b));
    free(normal);
  }
  check(wrong == 0, "512 MB read back through another view (%zu wrong). Write %.1f GB/s, read %.1f GB/s", wrong, 0.5 / (written - start), 0.5 / (finished - written));
}

static void test_direct_memory(void) {
  say("Now: direct memory, twice at different addresses");
  say("  The console reports %zu MB of direct memory", sceKernelGetDirectMemorySize() / MB);
  enum { ALIGN = 0x20000 };
  size_t size = 64 * MB;
  intptr_t physical = 0;
  int result = sceKernelAllocateMainDirectMemory(size, ALIGN, 3, &physical);
  if (!check(result == 0, "64 MB allocated (0x%08x)", (unsigned)result)) return;
  void *one = NULL, *two = NULL;
  int first = sceKernelMapDirectMemory(&one, size, 0x33, 0, physical, ALIGN), second = sceKernelMapDirectMemory(&two, size, 0x33, 0, physical, ALIGN);
  if (check(!first && !second && one != two, "mapped twice (0x%08x, 0x%08x)", (unsigned)first, (unsigned)second)) {
    int wrong = 0;
    for (size_t o = 0; o < size; o += MB) ((volatile uint32_t *)one)[o / 4] = (uint32_t)o ^ 0xA5A5A5A5;
    atomic_thread_fence(memory_order_seq_cst);
    for (size_t o = 0; o < size; o += MB) wrong += ((volatile uint32_t *)two)[o / 4] != ((uint32_t)o ^ 0xA5A5A5A5);
    check(wrong == 0, "both addresses show the same memory (%d differences)", wrong);
  }
  if (!first) munmap(one, size);
  if (!second) munmap(two, size);
  sceKernelReleaseDirectMemory(physical, size);
}

// ---- Faults: ReXGlue protects pages to notice writes. The handler opens the page and the write runs again.
static struct { uint8_t *page; size_t size; volatile sig_atomic_t count, number; void *volatile address; volatile int rip_offset; uintptr_t code; } fault = {.rip_offset = -1};
static struct sigaction old_segv, old_bus;

static void on_fault(int number, siginfo_t *info, void *context) {
  uint8_t *address = info->si_addr;
  if (!fault.page || address < fault.page || address >= fault.page + fault.size || fault.count > 8) {
    // Not ours: give it back, so that the console handles it in its normal way.
    sigaction(SIGSEGV, &old_segv, NULL);
    sigaction(SIGBUS, &old_bus, NULL);
    return;
  }
  fault.count++;
  fault.number = number;
  fault.address = address;
  // The instruction address must be close to the function that writes.
  const uint64_t *words = context;
  for (int i = 0; i < 64 && fault.rip_offset < 0; i++) if (words[i] >= fault.code && words[i] < fault.code + 256) fault.rip_offset = i * 8;
  mprotect(fault.page, fault.size, PROT_READ | PROT_WRITE);
}

__attribute__((noinline)) static void write_there(volatile uint32_t *at, uint32_t value) { *at = value; }

static void test_faults(void) {
  if (!guest) return;
  say("Now: page protection and faults");
  size_t page = (size_t)getpagesize();
  struct sigaction action = {.sa_sigaction = on_fault, .sa_flags = SA_SIGINFO};
  sigemptyset(&action.sa_mask);
  if (!check(!sigaction(SIGSEGV, &action, &old_segv) && !sigaction(SIGBUS, &action, &old_bus), "fault handlers installed")) return;
  uint8_t *at = guest + 0xA0100000ull;
  fault.code = (uintptr_t)write_there;
  fault.size = page;
  static const struct { int protection; const char *name; } cases[] = {{PROT_READ, "read-only"}, {PROT_NONE, "closed"}};
  for (int c = 0; c < 2; c++) {
    fault.page = at;
    fault.count = 0;
    if (!check(!mprotect(at, page, cases[c].protection), "a page made %s", cases[c].name)) continue;
    // The other view of the same memory must stay writable.
    write_there((uint32_t *)(guest + 0xC0100010ull), 77);
    bool other = fault.count == 0;
    write_there((uint32_t *)(at + 0x20), 0x1234u + (unsigned)c);
    check(fault.count == 1 && fault.address == at + 0x20 && *(volatile uint32_t *)(at + 0x20) == 0x1234u + (unsigned)c,
          "a write to it was caught and repeated (signal %d, %d times, address %s)", (int)fault.number, (int)fault.count, fault.address == at + 0x20 ? "right" : "wrong");
    check(other, "the other view of that memory stayed open");
  }
  fault.page = NULL;
#ifdef __PROSPERO__
  check(fault.rip_offset == 224, "the instruction address is at byte %d of the signal data (224 expected)", fault.rip_offset);
#else
  say("  The instruction address is at byte %d of the signal data", fault.rip_offset);
#endif
  sigaction(SIGSEGV, &old_segv, NULL);
  sigaction(SIGBUS, &old_bus, NULL);
}

// ---- Threads
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static long total;
static void *count_up(void *unused) {
  (void)unused;
  for (int i = 0; i < 50000; i++) { pthread_mutex_lock(&lock); total++; pthread_mutex_unlock(&lock); }
  return NULL;
}
__attribute__((noinline)) static int use_stack(int depth) {
  volatile char block[64 << 10];
  for (size_t i = 0; i < sizeof block; i += 4096) block[i] = (char)depth;
  return depth ? use_stack(depth - 1) + block[4096] - (char)depth : block[0];
}
static void *deep(void *result) { *(int *)result = use_stack(191); return NULL; } // 12 MB
static atomic_int signals, ready, stop;
static pthread_t signalled;
static void on_signal(int number) { (void)number; if (pthread_equal(pthread_self(), signalled)) atomic_fetch_add(&signals, 1); }
static void *busy(void *unused) { (void)unused; atomic_store(&ready, 1); while (!atomic_load(&stop)) {} return NULL; }
static sem_t ping, pong;
static void *answer(void *rounds) { for (int i = 0; i < *(int *)rounds; i++) { sem_wait(&ping); sem_post(&pong); } return NULL; }

static void test_threads(void) {
  say("Now: threads");
  pthread_t threads[8];
  int started = 0;
  double start = now();
  for (; started < 8; started++) if (pthread_create(&threads[started], NULL, count_up, NULL)) break;
  for (int i = 0; i < started; i++) pthread_join(threads[i], NULL);
  check(started == 8 && total == 400000, "8 threads share a lock: %ld of 400000, %.0f ms", total, (now() - start) * 1000);

  pthread_attr_t attributes;
  pthread_attr_init(&attributes);
  int size = pthread_attr_setstacksize(&attributes, 16 * MB), result = -1, error = size ? size : pthread_create(&threads[0], &attributes, deep, &result);
  if (!error) pthread_join(threads[0], NULL);
  pthread_attr_destroy(&attributes);
  check(!error && result == 0, "a 16 MB stack, 12 MB of it used (error %d)", error);

  struct sigaction action = {.sa_handler = on_signal}, old;
  sigemptyset(&action.sa_mask);
  sigaction(SIGUSR1, &action, &old);
  error = pthread_create(&signalled, NULL, busy, NULL);
  if (!error) {
    while (!atomic_load(&ready)) usleep(100);
    for (int i = 1; i <= 100; i++) {
      pthread_kill(signalled, SIGUSR1);
      for (int w = 0; w < 1000 && atomic_load(&signals) < i; w++) usleep(100);
    }
    atomic_store(&stop, 1);
    pthread_join(signalled, NULL);
  }
  sigaction(SIGUSR1, &old, NULL);
  check(atomic_load(&signals) == 100, "%d of 100 signals reached a busy thread", atomic_load(&signals));

  int rounds = 20000;
  if (check(!sem_init(&ping, 0, 0) && !sem_init(&pong, 0, 0), "semaphores") && !pthread_create(&threads[0], NULL, answer, &rounds)) {
    start = now();
    for (int i = 0; i < rounds; i++) { sem_post(&ping); sem_wait(&pong); }
    double each = (now() - start) / rounds * 1e6;
    pthread_join(threads[0], NULL);
    check(true, "%d changes between two threads, %.1f microseconds each", rounds, each);
  }

  pthread_cond_t condition;
  pthread_condattr_t kind;
  pthread_condattr_init(&kind);
  error = pthread_condattr_setclock(&kind, CLOCK_MONOTONIC);
  pthread_cond_init(&condition, &kind);
  struct timespec until;
  clock_gettime(CLOCK_MONOTONIC, &until);
  until.tv_nsec += 50000000;
  if (until.tv_nsec >= 1000000000) { until.tv_nsec -= 1000000000; until.tv_sec++; }
  start = now();
  pthread_mutex_lock(&lock);
  do result = pthread_cond_timedwait(&condition, &lock, &until); while (!result);
  pthread_mutex_unlock(&lock);
  double waited = (now() - start) * 1000;
  check(!error && result == ETIMEDOUT && waited > 45 && waited < 80, "a wait of 50 ms took %.1f ms (error %d, result %d)", waited, error, result);
  pthread_cond_destroy(&condition);
  pthread_condattr_destroy(&kind);
}

// ---- Fibers: an own switch, because the system's swapcontext is reported not to switch on this console.
#ifdef __x86_64__
void fiber_switch(void **save, void *load); // keeps the registers that a called function must keep
__asm__(".text\n.p2align 4\n.globl fiber_switch\nfiber_switch:\n"
        "push %rbp\npush %rbx\npush %r12\npush %r13\npush %r14\npush %r15\nsub $8, %rsp\nstmxcsr (%rsp)\nfnstcw 4(%rsp)\n"
        "mov %rsp, (%rdi)\nmov %rsi, %rsp\n"
        "ldmxcsr (%rsp)\nfldcw 4(%rsp)\nadd $8, %rsp\npop %r15\npop %r14\npop %r13\npop %r12\npop %rbx\npop %rbp\nret\n");
static void *main_side, *fiber_side;
static long fiber_count;
static void fiber_main(void) { for (;;) { fiber_count++; fiber_switch(&fiber_side, main_side); } }
static void test_fibers(void) {
  say("Now: fibers");
  enum { SIZE = 256 << 10, SWITCHES = 1000000 };
  uint8_t *stack = malloc(SIZE);
  if (!check(stack != NULL, "fiber stack")) return;
  uint64_t *top = (uint64_t *)((uintptr_t)(stack + SIZE) & ~(uintptr_t)15);
  *--top = 0;                     // so that the stack is aligned as after a call
  *--top = (uintptr_t)fiber_main; // where the first switch returns to
  for (int i = 0; i < 6; i++) *--top = 0;
  --top;
  uint32_t mxcsr; uint16_t fpu;
  __asm__("stmxcsr %0\nfnstcw %1" : "=m"(mxcsr), "=m"(fpu));
  *top = mxcsr | (uint64_t)fpu << 32;
  fiber_side = top;
  double start = now();
  for (int i = 0; i < SWITCHES; i++) fiber_switch(&main_side, fiber_side);
  double each = (now() - start) / SWITCHES / 2 * 1e9;
  check(fiber_count == SWITCHES, "%ld of %d visits to a fiber, %.0f ns for a switch", fiber_count, SWITCHES, each);
  free(stack);
}
#else
static void test_fibers(void) { say("Fibers are only for x86-64."); }
#endif

static void test_clock(void) {
  say("Now: clock");
  uint64_t frequency = sceKernelGetTscFrequency(), ticks = sceKernelReadTsc();
  double start = now();
  usleep(500000);
  double seconds = now() - start, counted = frequency ? (double)(sceKernelReadTsc() - ticks) / (double)frequency : 0;
  check(frequency && counted > seconds * 0.999 && counted < seconds * 1.001, "the CPU counter runs at %.3f MHz and agrees with the clock (%.6f s and %.6f s)", (double)frequency / 1e6, counted, seconds);
  double longest = 0, sum = 0;
  for (int i = 0; i < 200; i++) { start = now(); usleep(1000); double t = (now() - start) * 1000; sum += t; if (t > longest) longest = t; }
  check(sum / 200 < 2, "a sleep of 1 ms takes %.2f ms, at most %.2f ms", sum / 200, longest);
}

static void test_files(void) {
  say("Now: files in " FOLDER);
  const char *folder = FOLDER "/systest-files", *name = FOLDER "/systest-files/Data.bin", *moved = FOLDER "/systest-files/moved.bin";
  mkdir(folder, 0777);
  enum { BLOCK = 1 << 20, BLOCKS = 128 };
  uint32_t *data = malloc(BLOCK);
  int fd = open(name, O_RDWR | O_CREAT | O_TRUNC, 0666);
  if (!check(data && fd >= 0, "a file created%s%s", fd < 0 ? ": " : "", fd < 0 ? strerror(errno) : "")) { free(data); return; }
  double start = now();
  int written = 0;
  for (; written < BLOCKS; written++) {
    for (int i = 0; i < BLOCK / 4; i++) data[i] = (uint32_t)(written * (BLOCK / 4) + i) * 2654435761u;
    if (write(fd, data, BLOCK) != BLOCK) break;
  }
  int synced = fsync(fd);
  double end = now();
  check(written == BLOCKS && !synced, "%d of 128 MB written, %.0f MB/s", written, written / (end - start));
  int wrong = 0;
  start = now();
  for (int i = 0; i < 4000; i++) {
    uint32_t index = (uint32_t)i * 7919u % (BLOCKS * (BLOCK / 4096)), got[1024];
    if (pread(fd, got, 4096, (off_t)index * 4096) != 4096 || got[5] != (index * 1024 + 5) * 2654435761u) wrong++;
  }
  check(wrong == 0, "4000 reads at mixed places (%d wrong), %.0f microseconds each", wrong, (now() - start) / 4000 * 1e6);
  close(fd);
  free(data);
  struct stat info;
  bool same = !stat(FOLDER "/systest-files/data.BIN", &info);
  say("  Names %s between capital and small letters", same ? "do not differ" : "differ");
  int renamed = rename(name, moved), found = 0;
  DIR *list = opendir(folder);
  for (struct dirent *entry; list && (entry = readdir(list));) if (!strcmp(entry->d_name, "moved.bin")) found++;
  if (list) closedir(list);
  check(!renamed && found == 1 && !stat(moved, &info) && info.st_size == (off_t)BLOCKS * BLOCK, "the file renamed, listed and measured");
  check(!unlink(moved) && !rmdir(folder), "the test files removed");
}

int main(void) {
  mkdir(FOLDER, 0777);
  log_file = fopen(FOLDER "/systest.log", "w");
  unsigned system = kernel_get_fw_version();
  say("PS5 RecompForge system test, build %s, system %x.%02x", BUILD, system >> 24, system >> 16 & 0xff);
  say("Page size %d, %ld processors", getpagesize(), sysconf(_SC_NPROCESSORS_ONLN));
  if (!log_file) say("The log file could not be written. This text is the only record.");
  // The checks that are most likely to end the program come last.
  test_clock();
  test_files();
  test_threads();
  test_direct_memory();
  test_fibers();
  test_memory_types();
  test_guest_memory();
  test_faults();
  test_memory_amount();
  if (guest) for (int v = 0; v < VIEWS; v++) munmap(guest + views[v].start, views[v].size);
  if (guest_allocated) sceKernelReleaseDirectMemory(guest_physical, GUEST_SIZE);
  say("RESULT %d passed, %d FAILED", passed, failed);
  if (log_file) fclose(log_file);
  return failed != 0;
}

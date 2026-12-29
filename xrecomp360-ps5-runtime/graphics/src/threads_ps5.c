// SPDX-License-Identifier: GPL-3.0-or-later
// Part of PS5 RecompForge. Threads of an installed app get their stacks from the memory shared with graphics (--wrap).
// The console itself takes stacks from the app's own 403 MB. ReXGlue asks for 16 MB for each game thread, so N3 filled
// that memory with about 24 threads and the next ones could not start.
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/mman.h>

uint64_t ps5_map_memory(uint64_t size); // app_ps5.c
int __real_pthread_create(pthread_t* thread, const pthread_attr_t* attributes, void* (*function)(void*), void* argument);
int __real_pthread_join(pthread_t thread, void** result);
int __real_pthread_detach(pthread_t thread);
int __wrap_pthread_create(pthread_t* thread, const pthread_attr_t* attributes, void* (*function)(void*), void* argument);
int __wrap_pthread_join(pthread_t thread, void** result);
int __wrap_pthread_detach(pthread_t thread);
void ps5_count_stacks(unsigned* ours, unsigned* refused);

enum { kUsual = 4 << 20, kSmallest = 1 << 20, kGuard = 0x10000 };
#define kUnit ((size_t)2 << 20)

enum State { kFree, kRunning, kJoining };
struct Stack {
  struct Stack* next;
  void* memory;
  size_t size;
  pthread_t thread;
  void* (*function)(void*);
  void* argument;
  enum State state;
  bool detached, ended;
  int rounds;
};
static struct Stack* g_stacks; // never gets shorter: a free stack waits for the next thread that wants its size
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_once_t g_once = PTHREAD_ONCE_INIT;
static pthread_key_t g_key;
static bool g_has_key;
static unsigned g_refused;

/// Runs at the end of a thread, also after pthread_exit. Asks to be called again until the last round, after the other keys.
static void OnEnd(void* data) {
  struct Stack* stack = data;
  if (++stack->rounds < PTHREAD_DESTRUCTOR_ITERATIONS && pthread_setspecific(g_key, stack) == 0) return;
  pthread_mutex_lock(&g_lock);
  stack->ended = true;
  pthread_mutex_unlock(&g_lock);
}
static void MakeKey(void) { g_has_key = pthread_key_create(&g_key, OnEnd) == 0; }

static void* Run(void* data) {
  struct Stack* stack = data;
  void* (*function)(void*) = stack->function;
  void* argument = stack->argument;
  pthread_setspecific(g_key, stack);
  return function(argument);
}

/// Waits for detached threads that are at their end. They are joined, so their stacks are really out of use afterwards.
static void Collect(void) {
  for (;;) {
    pthread_mutex_lock(&g_lock);
    struct Stack* stack = g_stacks;
    while (stack && !(stack->state == kRunning && stack->detached && stack->ended)) stack = stack->next;
    if (stack) stack->state = kJoining;
    pthread_mutex_unlock(&g_lock);
    if (!stack) return;
    const bool joined = __real_pthread_join(stack->thread, NULL) == 0;
    pthread_mutex_lock(&g_lock);
    if (joined) stack->state = kFree; // otherwise it stays out of use
    pthread_mutex_unlock(&g_lock);
  }
}

/// A free stack of this size, or a new one. The lock is held.
static struct Stack* Get(size_t size) {
  for (struct Stack* stack = g_stacks; stack; stack = stack->next) {
    if (stack->state == kFree && stack->size == size) return stack;
  }
  struct Stack* stack = calloc(1, sizeof *stack);
  void* memory = stack ? (void*)ps5_map_memory(size) : NULL;
  if (!memory) return free(stack), NULL;
  mprotect(memory, kGuard, PROT_NONE); // a stack that is too deep stops here
  stack->memory = memory, stack->size = size, stack->next = g_stacks;
  return g_stacks = stack;
}

int __wrap_pthread_create(pthread_t* thread, const pthread_attr_t* attributes, void* (*function)(void*), void* argument) {
  size_t size = kUsual; // the console's usual stack is small, and the C++ library asks for no size
  int detached = PTHREAD_CREATE_JOINABLE;
  if (attributes) pthread_attr_getstacksize(attributes, &size), pthread_attr_getdetachstate(attributes, &detached);
  pthread_once(&g_once, MakeKey);
  pthread_attr_t own;
  int error = pthread_attr_init(&own);
  if (error) return error;
  if (size >= kSmallest && g_has_key) {
    Collect();
    pthread_mutex_lock(&g_lock); // kept until the thread is written down, because it can detach itself at once
    struct Stack* stack = Get((size + kUnit - 1) & ~(kUnit - 1));
    error = stack ? pthread_attr_setstack(&own, stack->memory, stack->size) : ENOMEM;
    if (!error) {
      stack->function = function, stack->argument = argument;
      stack->detached = detached == PTHREAD_CREATE_DETACHED, stack->ended = false, stack->rounds = 0;
      error = __real_pthread_create(&stack->thread, &own, Run, stack);
      if (!error) stack->state = kRunning, *thread = stack->thread;
    }
    if (error) ++g_refused;
    pthread_mutex_unlock(&g_lock);
    pthread_attr_destroy(&own);
    if (!error) return 0;
    if ((error = pthread_attr_init(&own))) return error; // the console's own stack is the second choice
  }
  if (!attributes) pthread_attr_setstacksize(&own, kUsual);
  error = __real_pthread_create(thread, attributes ? attributes : &own, function, argument);
  pthread_attr_destroy(&own);
  return error;
}

static struct Stack* Find(pthread_t thread) {
  struct Stack* stack = g_stacks;
  while (stack && !(stack->state == kRunning && !stack->detached && pthread_equal(stack->thread, thread))) stack = stack->next;
  return stack;
}

int __wrap_pthread_join(pthread_t thread, void** result) {
  pthread_mutex_lock(&g_lock);
  struct Stack* stack = pthread_equal(thread, pthread_self()) ? NULL : Find(thread);
  if (stack) stack->state = kJoining;
  pthread_mutex_unlock(&g_lock);
  const int error = __real_pthread_join(thread, result);
  if (stack) {
    pthread_mutex_lock(&g_lock);
    stack->state = error ? kRunning : kFree;
    pthread_mutex_unlock(&g_lock);
  }
  return error;
}

/// The thread is only marked, so that Collect can join it and use its stack again.
int __wrap_pthread_detach(pthread_t thread) {
  pthread_mutex_lock(&g_lock);
  struct Stack* stack = Find(thread);
  if (stack) stack->detached = true;
  pthread_mutex_unlock(&g_lock);
  return stack ? 0 : __real_pthread_detach(thread);
}

void ps5_count_stacks(unsigned* ours, unsigned* refused) {
  pthread_mutex_lock(&g_lock);
  *ours = 0, *refused = g_refused;
  for (struct Stack* stack = g_stacks; stack; stack = stack->next) *ours += stack->state != kFree;
  pthread_mutex_unlock(&g_lock);
}

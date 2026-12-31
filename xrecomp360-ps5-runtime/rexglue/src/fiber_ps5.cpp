// SPDX-License-Identifier: GPL-3.0-or-later
// Part of PS5 RecompForge. Takes the place of a file of ReXGlue 0.15.0 (BSD-3-Clause) on the PS5 and keeps its interface.
// swapcontext returns without switching on the console, so this switches the stack itself. Takes about 13 ns there.
#include <rex/platform/thread.h>

#include <cassert>
#include <cstdint>
#include <memory>

/// Saves the registers a called function must keep, stores the stack pointer in *save and continues at load.
extern "C" __attribute__((visibility("hidden"))) void rex_ps5_switch_stack(void** save, void* load);
__asm__(
    ".text\n.p2align 4\n.globl rex_ps5_switch_stack\n.hidden rex_ps5_switch_stack\n"
    ".type rex_ps5_switch_stack, @function\nrex_ps5_switch_stack:\n"
    "push %rbp\npush %rbx\npush %r12\npush %r13\npush %r14\npush %r15\n"
    "sub $8, %rsp\nstmxcsr (%rsp)\nfnstcw 4(%rsp)\n"
    "mov %rsp, (%rdi)\nmov %rsi, %rsp\n"
    "ldmxcsr (%rsp)\nfldcw 4(%rsp)\nadd $8, %rsp\n"
    "pop %r15\npop %r14\npop %r13\npop %r12\npop %rbx\npop %rbp\nret\n"
    ".size rex_ps5_switch_stack, .-rex_ps5_switch_stack\n");

namespace rex::platform {

namespace {
thread_local Fiber* g_current_fiber = nullptr;
}  // namespace

// A function that switches fibers can continue on another thread, so the thread variable is read in a call of its own.
__attribute__((noinline)) Fiber* Fiber::GetCurrent() {
  return g_current_fiber;
}

Fiber* Fiber::ConvertCurrentThread() {
  auto fiber = std::make_unique<Fiber>();
  fiber->is_thread_fiber_ = true;
  g_current_fiber = fiber.get();
  return fiber.release();
}

Fiber* Fiber::Create(size_t stack_size, void (*entry)(void*), void* arg) {
  auto fiber = std::make_unique<Fiber>();
  fiber->entry_ = entry;
  fiber->arg_ = arg;
  fiber->stack_.resize(stack_size);
  auto* top = reinterpret_cast<u64*>(
      reinterpret_cast<uintptr_t>(fiber->stack_.data() + stack_size) & ~uintptr_t{15});
  *--top = 0;  // no caller, and the stack is aligned as after a call
  *--top = reinterpret_cast<u64>(&Fiber::Trampoline);
  for (int i = 0; i < 6; ++i) {
    *--top = 0;
  }
  u32 vector_mode = 0;
  u16 float_mode = 0;
  __asm__("stmxcsr %0\nfnstcw %1" : "=m"(vector_mode), "=m"(float_mode));
  *--top = vector_mode | static_cast<u64>(float_mode) << 32;
  fiber->stack_pointer_ = top;
  return fiber.release();
}

/*static*/ void Fiber::Trampoline() {
  Fiber* fiber = GetCurrent();
  fiber->entry_(fiber->arg_);
  __builtin_trap();  // an entry function never returns
}

void Fiber::SwitchTo(Fiber* target) {
  Fiber* from = g_current_fiber;
  if (target == from) {
    // A title may switch a fiber to itself. The stack pointer kept for it is from its last switch, and the stack has changed since.
    return;
  }
  g_current_fiber = target;
  rex_ps5_switch_stack(&from->stack_pointer_, target->stack_pointer_);
}

void Fiber::Destroy() {
  if (is_thread_fiber_) {
    if (g_current_fiber == this) {
      g_current_fiber = nullptr;
    }
  } else {
    assert(this != g_current_fiber && "Destroy called on the currently running fiber");
  }
  delete this;
}

}  // namespace rex::platform

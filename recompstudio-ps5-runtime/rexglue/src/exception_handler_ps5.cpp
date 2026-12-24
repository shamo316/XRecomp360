// SPDX-License-Identifier: GPL-3.0-or-later
// Part of PS5 RecompForge. Takes the place of a file of ReXGlue 0.15.0 (BSD-3-Clause) on the PS5 and keeps its interface.
#include <rex/platform/exception_handler.h>

#include <array>
#include <cstring>

#include <signal.h>

#include <rex/assert.h>
#include <rex/platform.h>

#include "base/crash_report.h"
#include "base/signal_registers_ps5.h"

namespace rex::platform {

namespace {

constexpr std::array kSignals = {SIGILL, SIGSEGV, SIGBUS};
std::array<struct sigaction, kSignals.size()> g_original{};
bool g_installed = false;

struct HandlerSlot {
  ExceptionHandler::Handler fn = nullptr;
  void* data = nullptr;
};
constinit std::array<HandlerSlot, 8> g_handlers{};

void ForwardUnclaimed(int number, siginfo_t* info, void* context) {
  for (size_t i = 0; i < kSignals.size(); ++i) {
    if (kSignals[i] == number) {
      ForwardSignal(g_original[i], number, info, context);
      return;
    }
  }
}

void OnSignal(int number, siginfo_t* info, void* context) {
  detail::SignalRegisters& registers = detail::RegistersOf(context);
  // The vector registers are left at 0: where the console stores them has not been checked, and no handler of ReXGlue uses them.
  HostThreadContext thread{};
  thread.rip = static_cast<u64>(registers.mc_rip);
  thread.eflags = static_cast<u32>(registers.mc_rflags);
  u64 values[16];
  detail::ReadIntRegisters(registers, values);
  std::memcpy(thread.int_registers, values, sizeof(values));

  Exception exception;
  if (number == SIGILL) {
    exception.InitializeIllegalInstruction(&thread);
  } else {
    constexpr u64 kWriteBit = 2;  // of the processor's page fault code
    exception.InitializeAccessViolation(&thread, reinterpret_cast<u64>(info->si_addr),
                                        (static_cast<u64>(registers.mc_err) & kWriteBit)
                                            ? Exception::AccessViolationOperation::kWrite
                                            : Exception::AccessViolationOperation::kRead);
  }
  for (size_t i = 0; i < g_handlers.size() && g_handlers[i].fn; ++i) {
    if (!g_handlers[i].fn(&exception, g_handlers[i].data)) {
      continue;
    }
    registers.mc_rip = static_cast<__register_t>(thread.rip);
    registers.mc_rflags = static_cast<__register_t>(thread.eflags);
    for (u32 r = 0; r < 16; ++r) {
      if (exception.GetModifiedIntRegisters() >> r & 1) {
        registers.*detail::kIntRegisters[r] = static_cast<__register_t>(thread.int_registers[r]);
      }
    }
    REX_ASSERT(exception.GetModifiedXMMRegisters() == 0);
    return;
  }
  ForwardUnclaimed(number, info, context);
}

}  // namespace

void ExceptionHandler::Install(Handler fn, void* data) {
  if (!g_installed) {
    struct sigaction action{};
    action.sa_sigaction = OnSignal;
    action.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigemptyset(&action.sa_mask);
    for (size_t i = 0; i < kSignals.size(); ++i) {
      if (sigaction(kSignals[i], &action, &g_original[i]) != 0) {
        REX_ASSERT_ALWAYS("Failed to install a signal handler");
      }
    }
    g_installed = true;
  }
  for (HandlerSlot& slot : g_handlers) {
    if (!slot.fn) {
      slot = {fn, data};
      return;
    }
  }
  REX_ASSERT_ALWAYS("Too many exception handlers installed");
}

void ExceptionHandler::Uninstall(Handler fn, void* data) {
  for (size_t i = 0; i < g_handlers.size(); ++i) {
    if (g_handlers[i].fn == fn && g_handlers[i].data == data) {
      for (; i + 1 < g_handlers.size(); ++i) {
        g_handlers[i] = g_handlers[i + 1];
      }
      g_handlers[i] = {};
      break;
    }
  }
  if (!g_handlers[0].fn && g_installed) {
    for (size_t i = 0; i < kSignals.size(); ++i) {
      sigaction(kSignals[i], &g_original[i], nullptr);
    }
    g_installed = false;
  }
}

}  // namespace rex::platform

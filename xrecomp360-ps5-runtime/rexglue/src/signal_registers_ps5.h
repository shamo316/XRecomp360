// SPDX-License-Identifier: GPL-3.0-or-later
// Part of PS5 RecompForge. Takes the place of a file of ReXGlue 0.15.0 (BSD-3-Clause) on the PS5 and keeps its interface.
// The registers in the signal data. The console puts the FreeBSD machine context 48 bytes later than the public headers do.
// Checked on a 13.60 console: the instruction pointer is at byte 224.
#pragma once

#include <cstddef>

#include <ucontext.h>

#include <rex/types.h>

namespace rex::platform::detail {

using SignalRegisters = mcontext_t;
inline constexpr size_t kSignalRegistersOffset = 64;
static_assert(kSignalRegistersOffset + offsetof(SignalRegisters, mc_rip) == 224);
static_assert(kSignalRegistersOffset + offsetof(SignalRegisters, mc_rsp) == 248);

inline SignalRegisters& RegistersOf(void* signal_context) {
  return *reinterpret_cast<SignalRegisters*>(static_cast<u8*>(signal_context) + kSignalRegistersOffset);
}

/// The registers in the order of their numbers in the instruction encoding: rax, rcx, rdx, rbx, rsp, rbp, rsi, rdi, r8 to r15.
inline __register_t SignalRegisters::* const kIntRegisters[16] = {
    &SignalRegisters::mc_rax, &SignalRegisters::mc_rcx, &SignalRegisters::mc_rdx, &SignalRegisters::mc_rbx,
    &SignalRegisters::mc_rsp, &SignalRegisters::mc_rbp, &SignalRegisters::mc_rsi, &SignalRegisters::mc_rdi,
    &SignalRegisters::mc_r8,  &SignalRegisters::mc_r9,  &SignalRegisters::mc_r10, &SignalRegisters::mc_r11,
    &SignalRegisters::mc_r12, &SignalRegisters::mc_r13, &SignalRegisters::mc_r14, &SignalRegisters::mc_r15};

inline void ReadIntRegisters(const SignalRegisters& from, u64 (&to)[16]) {
  for (size_t i = 0; i < 16; ++i) to[i] = static_cast<u64>(from.*kIntRegisters[i]);
}

}  // namespace rex::platform::detail

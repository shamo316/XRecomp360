// SPDX-License-Identifier: GPL-3.0-or-later
// Part of XRecomp360. Puts Mihawk's trained network, model/network.fgw, into the program.
#include "model.h"

#include <cstddef>

#ifdef __APPLE__
#define SECTION ".section __TEXT,__const\n"
#define BACK ".text\n"
#define NAME(name) "_" name
#else
#define SECTION ".section .rodata,\"a\"\n"
#define BACK ".previous\n"
#define NAME(name) name
#endif
__asm__(SECTION ".balign 16\n.globl " NAME("mihawkgen_network") "\n" NAME("mihawkgen_network") ":\n.incbin \"" MIHAWKGEN_MODEL "\"\n.globl " NAME("mihawkgen_network_end") "\n" NAME("mihawkgen_network_end") ":\n.byte 0\n" BACK);

extern "C" const unsigned char mihawkgen_network[], mihawkgen_network_end[];
std::span<const unsigned char> MihawkGenNetwork() { return {mihawkgen_network, size_t(mihawkgen_network_end - mihawkgen_network)}; }

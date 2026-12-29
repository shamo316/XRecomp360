/* SPDX-License-Identifier: GPL-3.0-or-later */
/* Part of PS5 RecompForge. The layout of PS5_Vulkan with a section for recompiled game code, which ReXGlue finds by two names, */
/* and two names for the crash report. */
INCLUDE ps5-pie-unwind.ld
SECTIONS {
    rexguest : {
        PROVIDE_HIDDEN(__start_rexguest = .);
        *(rexguest)
        PROVIDE_HIDDEN(__stop_rexguest = .);
    } : text
} INSERT AFTER .text;
PROVIDE_HIDDEN(__image_start = ADDR(.text));
PROVIDE_HIDDEN(__text_end = ADDR(rexguest) + SIZEOF(rexguest));

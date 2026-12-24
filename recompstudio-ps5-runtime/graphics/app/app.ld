/* SPDX-License-Identifier: GPL-3.0-or-later */
/* Part of PS5 RecompForge. The layout of PS5_Vulkan with two names for the crash report. */
INCLUDE ps5-pie-unwind.ld
PROVIDE_HIDDEN(__image_start = ADDR(.text));
PROVIDE_HIDDEN(__text_end = ADDR(.text) + SIZEOF(.text));

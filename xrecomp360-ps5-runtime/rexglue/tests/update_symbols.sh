#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# app/update_start.c runs before the program's memory and constructors. So it may call only what is listed here. usage: update_symbols.sh <nm> <update_start.o>
ALLOWED="__error __errno_location _start chmod clock_gettime close fstat fsync memcmp memcpy memset open read sceKernelAvailableFlexibleMemorySize sceKernelGetModuleInfo sceKernelLoadStartModule snprintf strcmp unlink update_app_id update_build update_game_check update_imports update_imports_end update_maker update_title_id write _GLOBAL_OFFSET_TABLE_"
BAD=$("$1" --undefined-only "$2" | awk '{print $NF}' | sort -u | while IFS= read -r name; do case " $ALLOWED " in *" $name "*) ;; *) echo "$name" ;; esac; done)
[ -z "$BAD" ] || { echo "The check for an update calls something that is not allowed there:" $BAD; exit 1; }
echo "The check for an update calls only what is allowed before the program begins"

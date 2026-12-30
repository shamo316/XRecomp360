#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Tries every way in which a small update can be wrong, on Linux with a stand-in for the console's loader. usage: run.sh <new work folder>
set -e; H=$(cd "$(dirname "$0")/../.." && pwd); W=${1:?}; mkdir "$W"; cd "$W"
F="-O2 -fPIC -Wall -Wextra -Werror"; ID=PPSA99999; D="-DTITLE_ID=0x4D5307E7 -DGAME_CHECK=0x1122334455667788 -DMAKER=0x77 -DAPP_ID=\"$ID\""
clang-20 $F -DUPDATE_FOLDER="\"$W/updates\"" -DMARK_FOLDER="\"$W/own\"" -c "$H/app/update_start.c" -o start.o; clang-20 $F -c "$H/tests/fake_modules.c" -o fake.o; clang-20 $F -c "$H/app/update_module.c" -o module.o
clang-20 -O2 -msha -msse4.1 "$H/tests/sha256.c" -o sha; [ "$(./sha start.o | awk '{print $1}' | sort -u)" = "$(sha256sum start.o | cut -d' ' -f1)" ] && echo "ok    the checksum" || { echo "FAIL the checksum"; ./sha start.o; exit 1; }
for b in 5 6 7; do clang-20 $F $D -DBUILD_NUMBER=$b -c "$H/app/build_number.c" -o b$b.o; done
clang++-20 -std=c++20 $F -c "$H/tests/update/program.cpp" -o installed.o; clang++-20 -std=c++20 $F -DLOADED -c "$H/tests/update/program.cpp" -o loaded.o
imports() { printf '.section .data.rel.ro,"aw"\n.globl update_imports, update_imports_end\n.hidden update_imports, update_imports_end\nupdate_imports:\n.quad n, puts, m, %s\nupdate_imports_end:\n.section .rodata\nn: .asciz "puts"\nm: .asciz "sceMissing"\n.section .note.GNU-stack,"",@progbits\n' "$1" | clang-20 -fPIC -c -x assembler - -o "$2"; }
imports puts all.o; imports 0 one-missing.o
clang++-20 -o installed installed.o start.o b5.o fake.o all.o -ldl -lpthread; clang++-20 -o installed-missing installed.o start.o b5.o fake.o one-missing.o -ldl -lpthread
module() { clang++-20 -shared -Wl,-Bsymbolic -Wl,-z,defs -fuse-ld=lld-20 -Wl,--version-script="$H/app/update.map" -o $1.prx loaded.o module.o $2 $3 -lpthread; python3 "$H/tests/update/hide_init.py" $1.prx > /dev/null; }
module good b6.o all.o; module newer b7.o all.o; module missing b6.o one-missing.o
A=$W/updates/$ID; U=$A/update-6; M=$W/own/update-$ID.tries; L=$W/own/update-$ID.log; mkdir own; bad=0; P=installed
# The files of an update go together: each number has settings and names of its own.
info() { python3 "$H/tools/make_update_info.py" "$A" "${1:-$ID}" "${2:-4D5307E7}" "${5:-1122334455667788}" "${6:-77}" "${3:-5}" "${4:-6}"; }
put() { rm -rf updates own; mkdir own; fill "$@"; }
fill() { U=$A/update-${5:-6}; mkdir -p "$U"; cp $1.prx "$U/update.prx"; echo "# $1" > "$U/settings.txt"; echo "own=$1" >> "$U/settings.txt"; echo "names of $1" > "$U/names.bin"; info "${@:2}"; }
go() { ./$P $1 > out 2>&1 || true; }
expect() { local mark=no; [ -f "$M" ] && mark=yes; if grep -q "^$2, order abc, exception x, thread variable 5 6, " out && [ $mark = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: expected $2, mark $3, is $mark"; cat out; cat "$L" 2>/dev/null; bad=1; fi; }
rm -rf updates; go; expect "no folder" "installed build 5, answer 0 code 0" no; [ ! -e updates ] || { echo "FAIL a folder was made"; bad=1; }
mkdir -p "$A"; go; expect "an empty folder" "installed build 5, answer 0 code 0" no; [ -z "$(ls "$A")" ] || { echo "FAIL a file was made"; bad=1; }
put good; rm "$A/info.bin"; go; expect "no info yet" "installed build 5, answer 0 code 0" no
put good; go works; expect "a good update" "update build 6, answer 14 code 0" no; [ "$(grep -c ends out)" = 1 ] && grep -q "update ends" out || { echo "FAIL the end"; bad=1; }; grep -q ", works" out || { echo "FAIL words"; bad=1; }
go works; expect "and again" "update build 6, answer 14 code 0" no
put good; go; expect "no pictures yet, the mark stays" "update build 6, answer 14 code 0" yes; go; expect "so it gets a second try" "update build 6, answer 14 code 0" yes; go; expect "and no third" "installed build 5, answer 9 code 2" yes; go; expect "nor later" "installed build 5, answer 9 code 2" yes
touch -d "2001-01-01" "$U/update.prx"; go works; expect "copied anew it is tried again" "update build 6, answer 14 code 0" no
put good; go; go works; expect "good at the second try" "update build 6, answer 14 code 0" no; go; expect "which begins the count anew" "update build 6, answer 14 code 0" yes
for n in 2 3 4 5 6; do go; expect "it worked before, so early end $n does not stop it" "update build 6, answer 14 code 0" yes; done; go; expect "but not for ever" "installed build 5, answer 9 code 6" yes
put good; go works; go; go; go works; go; go; go; expect "the count begins anew when it works again" "update build 6, answer 14 code 0" yes
put good; go works; fill newer "" "" "" 7; go; go; go; expect "a newer update has to show its own pictures" "installed build 5, answer 9 code 2" yes
put good; FAKE_MODULES=refuse go; go; go; go; expect "refused by the console does not count as worked" "installed build 5, answer 9 code 2" yes
fill newer "" "" "" 7; go works; expect "but a newer one is" "update build 7, answer 14 code 0" no
put good; go crash; expect "a crash" "update build 6, answer 14 code 0" yes; go crash; expect "a second crash" "update build 6, answer 14 code 0" yes; go; expect "after two crashes" "installed build 5, answer 9 code 2" yes
put good; for n in 1 2; do FAKE_MODULES=crash go; done; go; expect "after two crashes while loading" "installed build 5, answer 9 code 2" yes
put good; head -c 40 "$A/info.bin" > x; cp x "$A/info.bin"; go; expect "half an info file" "installed build 5, answer 1 code 1" no
put good; echo >> "$A/info.bin"; go; expect "a longer info file" "installed build 5, answer 1 code 1" no
put good; for at in 0 9 40 60 93 130 183; do info; printf '\377' | dd of="$A/info.bin" bs=1 seek=$at conv=notrunc 2>/dev/null; go; expect "info file with a wrong byte at $at" "installed build 5, answer 1 code 2" no; done
put good PPSA88888; go; expect "for another app" "installed build 5, answer 2 code 0" no
put good "" 4D5307E8; go; expect "for another game" "installed build 5, answer 3 code 4d5307e8" no
put good "" "" "" "" 1122334455667789; go; expect "for another version of the game" "installed build 5, answer 3 code 1" no
put good "" "" "" "" "" 78; go; expect "made by another copy of XRecomp360" "installed build 5, answer 16 code 78" no
put good "" "" 6 7; go; expect "needs a newer installed program" "installed build 5, answer 4 code 6" no
put good "" "" 4 5; go; expect "the same build" "installed build 5, answer 5 code 5" no
put good "" "" 1 4; go; expect "an older build" "installed build 5, answer 5 code 4" no
put good; rm "$U/update.prx"; go; expect "no program file" "installed build 5, answer 6 code 2" no
put good; head -c 9000 good.prx > "$U/update.prx"; go; expect "too short" "installed build 5, answer 7 code 2328" no
put good; echo >> "$U/update.prx"; go; grep -q "answer 7 " out && echo "ok    too long" || { echo "FAIL too long"; bad=1; }
# The settings and the names belong to the update as much as the program does.
for name in settings.txt names.bin; do
  put good; rm "$U/$name"; go; expect "no $name" "installed build 5, answer 6 code 2" no; grep -q "^$name: " "$L" || { echo "FAIL the log does not name it"; bad=1; }
  put good; : > "$U/$name"; for n in 1 2 3; do go; done; expect "$name is empty" "installed build 5, answer 7 code 0" no
  put good; echo more >> "$U/$name"; go; grep -q "answer 7 " out && echo "ok    $name is longer" || { echo "FAIL $name"; bad=1; }
  put good; tr a-z A-Z < "$U/$name" > x; cp x "$U/$name"; go; expect "$name has other text" "installed build 5, answer 8 code 3e8" no
done
put good; go works; grep -q "^settings own=good$" out && echo "ok    the update has its own settings" || { echo "FAIL settings"; cat out; bad=1; }
rm -rf updates; go; grep -q "^settings of the package$" out && echo "ok    the installed program has the package's again" || { echo "FAIL settings"; cat out; bad=1; }
# A second update is copied next to the first one, one file after the other. info.bin goes last, and until then the first one runs. Whoever copies by hand
# may do it in another order. Then the installed program runs in between, and nothing counts as a try.
other_one() { put good; [ "$1" = 7 ] && { fill newer "" "" "" 7; rm -rf second; cp -R "$A" second; rm -rf second/update-6; put good; } || { rm -rf second; cp -R "$A" second; fill newer "" "" "" 7; }; mkdir -p "$A/update-$1"; }
steps() { # number of the new one, number and answer in between, files
  other_one $1; [ $1 = 7 ] && rm -f "$A"/update-7/* || rm -f "$A"/update-6/*; go works; local file n=0
  for file in $4; do
    case $file in info.bin) cp second/info.bin "$A/" ;; *) cp second/update-$1/$file "$A/update-$1/" ;; esac; n=$((n + 1)); [ $n = 4 ] && break
    for t in 1 2 3; do go ${5:-works}; done
    case " $3 " in *" $(sed -n 's/.* build \([0-9]\), answer \([0-9]*\) .*/\1:\2/p' out) "*) [ ! -f "$M" ] || { echo "FAIL counted as a try"; bad=1; } ;; *) echo "FAIL half copied, up to $file"; cat out; bad=1 ;; esac
  done
  go works; expect "update $1 next to the other one, copied as $4" "update build $1, answer 14 code 0" no
}
steps 7 x "6:14" "names.bin settings.txt update.prx info.bin"; steps 7 x "6:14 5:6" "update.prx info.bin settings.txt names.bin"; steps 7 x "5:6" "info.bin update.prx settings.txt names.bin"
steps 6 x "7:14" "settings.txt update.prx names.bin info.bin"; steps 6 x "5:6" "info.bin names.bin settings.txt update.prx"
[ "$(cd "$A" && echo *)" = "info.bin update-6 update-7" ] && echo "ok    both are there" || { echo "FAIL the folder"; ls "$A"; bad=1; }
put good; fill newer "" "" "" 7; for name in update.prx settings.txt names.bin; do cp "$A/update-7/$name" x; cp "$A/update-6/$name" "$A/update-7/"; go; grep -q "installed build 5, answer [78] " out && [ ! -f "$M" ] && echo "ok    $name of another update" || { echo "FAIL $name of another update"; cat out; bad=1; }; cp x "$A/update-7/$name"; done
go works; expect "and all of them right" "update build 7, answer 14 code 0" no
rm -rf "$A/update-7"; go; expect "the folder of the update is gone" "installed build 5, answer 6 code 2" no
# A new .pkg after the update, which is still on the console: the newer one of the two runs.
put good "" "" "" 6; clang++-20 -o installed-newer installed.o start.o b7.o fake.o all.o -ldl -lpthread; P=installed-newer; go; expect "a new .pkg after the update" "installed build 7, answer 5 code 6" no; P=installed
for at in 0 7000 $(($(stat -c %s good.prx) - 1)); do put good; printf '\125' | dd of="$U/update.prx" bs=1 seek=$at conv=notrunc 2>/dev/null; go; expect "damaged at $at" "installed build 5, answer 8 code 3e8" no; done
put good; mkdir "$M"; go; grep -q "installed build 5, answer 10 " out && echo "ok    the mark cannot be written" || { echo "FAIL mark"; bad=1; }
put good; rm -r own; go works; expect "the own folder is missing, the other one serves" "update build 6, answer 14 code 0" no; [ "$(ls updates | tr '\n' ' ')" = "$ID update-$ID.log update-$ID.started " ] || { echo "FAIL other folder"; ls updates; bad=1; }
put good; FAKE_MODULES=refuse go; expect "the console refuses it" "installed build 5, answer 11 code 8002000d" no
put good; FAKE_MODULES=no-table go; expect "no table in it" "installed build 5, answer 12 code 0" no
put good; FAKE_MODULES=wrong-place go; expect "it lies in the way" "installed build 5, answer 15 code 1" no
put missing; go; expect "a function is missing only for it" "installed build 5, answer 13 code 1" no; grep -q "^sceMissing" "$L" || { echo "FAIL the name is not in the log"; bad=1; }
P=installed-missing; put missing; go works; expect "missing for the installed one too" "update build 6, answer 14 code 0" no
P=installed
# While it is copied: info.bin may be there first, and update.prx grows. That never counts as a try.
put good; for part in 0 1000 9000; do head -c $part good.prx > "$U/update.prx"; for n in 1 2 3; do go; done; expect "copied up to $part, three starts" "installed build 5, answer 7 code $(printf %x $part)" no; done
head -c $(stat -c %s good.prx) /dev/zero > "$U/update.prx"; for n in 1 2 3; do go; done; expect "whole size but still empty, three starts" "installed build 5, answer 8 code 3e8" no
cp good.prx "$U/update.prx"; go works; expect "then copied completely" "update build 6, answer 14 code 0" no
# As on the console: the folder belongs to another user, and the game runs without root's rights.
other() { chown -R 0:0 updates; chmod 0755 updates "$A" "$U"; chmod "$1" "$U"/* "$A/info.bin"; chown -R 1234:1234 own; }
as_game() { chmod 0755 "$W" "$W"/installed; setpriv --reuid 1234 --regid 1234 --clear-groups ./$P $1 > out 2>&1 || true; }
if [ "$(id -u)" = 0 ]; then
  for mode in 0644 0755 0777; do put good; other $mode; : > out; chmod 0666 out
    setpriv --reuid 1234 --regid 1234 --clear-groups touch "$U/x" "$A/x" 2>/dev/null && { echo "FAIL the folder can be written"; bad=1; }
    as_game works; grep -q "The game could not change them, error: 1 " "$L" || [ $mode = 0777 ] || { echo "FAIL the log does not say that the permissions stay"; bad=1; }; expect "a folder of root in which the game cannot write, files $mode" "update build 6, answer 14 code 0" no; [ "$(ls "$U" | tr '\n' ' ')" = "names.bin settings.txt update.prx " ] || { echo "FAIL the folder was changed"; bad=1; }; done
  put good; other 0644; for n in 1 2; do as_game; done; as_game; expect "two tries there too" "installed build 5, answer 9 code 2" yes
  put good; other 0644; chmod 0555 own; as_game; grep -q "installed build 5, answer 10 " out && echo "ok    no folder for notes" || { echo "FAIL no folder for notes"; cat out; bad=1; }
  put good; other 0644; chmod 0600 "$A/info.bin"; as_game; expect "info.bin cannot be read" "installed build 5, answer 6 code d" no
  put good; other 0644; chmod 0600 "$U/settings.txt"; as_game; expect "settings.txt cannot be read" "installed build 5, answer 6 code d" no
  put good; other 0644; chmod 0600 "$U/update.prx"; as_game; expect "update.prx cannot be read" "installed build 5, answer 6 code d" no
  put good; other 0644; chmod 0700 "$U"; as_game; expect "the folder cannot be opened" "installed build 5, answer 6 code d" no
  put good; other 0666; for n in 1 2 3 4 5; do FAKE_MODULES=refuse as_game; done; expect "refused five times, for permissions that the game cannot change" "installed build 5, answer 11 code 8002000d" no
  grep -q "Set the permissions of update.prx to 777: 2147614733 " "$L" && [ ! -e own/update-$ID.started ] && echo "ok    the log says what to do" || { echo "FAIL the log"; cat "$L"; bad=1; }
  chmod 0777 "$U/update.prx"; as_game works; expect "and tried again when only its permissions were set" "update build 6, answer 14 code 0" no
else echo "FAIL these need root"; bad=1; fi
put good; chmod 0666 "$U/update.prx"; go works; grep -q "The game changed them to: 511 " "$L" && [ "$(stat -c %a "$U/update.prx")" = 777 ] && echo "ok    the game's own file gets every permission" || { echo "FAIL permissions"; bad=1; }
clang++-20 -std=c++23 -O2 -Wall -Wextra -Werror -fsanitize=address,undefined "$H/tests/update_notes.cpp" -o notes && ./notes "$W/notes-folder" || bad=1
exit $bad

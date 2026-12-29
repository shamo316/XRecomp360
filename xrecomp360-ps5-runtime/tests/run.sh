#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Runs the test program against the stand-in console, on a Mac or Linux. It cannot show that it works on a PS5.
cd "$(dirname "$0")" && D=$(mktemp -d) || exit 1; trap 'rm -rf "$D"' EXIT
${CC:-cc} -std=c11 -D_DEFAULT_SOURCE -Wall -Wextra -Werror -g -fsanitize=address,undefined -DBUILD='"fake"' -DCOLOR_SECONDS=0.1 -DCONTROLLER_SECONDS=20.0 -DHOLD_SECONDS=0.1 ../selftest/main.c fake_console.c -lpthread -o "$D/t" || exit 1
cd "$D"; bad=0
check() { # failing part, expected result line, expected exit code
  FAKE_FAIL=$1 ./t > out.txt 2>&1; code=$?
  if grep -qF "RESULT $2" out.txt && [ $code = "$3" ] && grep -qF "RESULT $2" selftest.log; then echo "ok   ${1:-normal}"; else echo "FAIL ${1:-normal} (exit $code)"; cat out.txt; bad=1; fi
}
check "" "screen=ok sound=ok controller=ok" 0
# The queue and the memory are released after the screen.
grep -q "16 of 16 buttons" out.txt && ! grep -q "time limit" out.txt && grep -q "\[fake\] 2 things still open" out.txt && grep -q "colour ff0000ff" out.txt && grep -q "colour ffff0000" out.txt || { echo "FAIL details"; cat out.txt; bad=1; }
check video "screen=FAILED sound=ok controller=ok" 1
check wait "screen=FAILED sound=ok controller=ok" 1
check audio "screen=ok sound=FAILED controller=ok" 1
check user "screen=ok sound=ok controller=FAILED" 1
exit $bad

#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Does the same random adds and deletes with the ORIGINAL program (NETDEMO.EXE in
# DOSBox-X, headless, keys typed by tests/mkkeys.py) and with MKBTF, on copies of
# one address book that MKBTF made, then checks both results and compares them.
#
#   tests/compare_original.sh <seed> <adds1> <dels> <adds2> [start-size]
#
# Slow: NETDEMO is typed at, about 3 seconds per operation.  Needs dosbox-x, python3.
# Work files go to a new folder under $TMPDIR (kept; its name is printed).
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
MKRTL=$(cd "$root" && . tools/mkrtl.sh && cd "$MKRTL" && pwd) || exit 1   # the base units project (absolute: the script is run from anywhere)
seed=$1; a1=$2; dels=$3; a2=$4; start=${5:-130}
[ -x "$root/build/mkdemo" ] || (cd "$root" && fpc -B -vewn -Fusrc -Fu"$MKRTL/src" -Fi"$MKRTL/src" -Fisrc -FUbuild -FEbuild tests/mkdemo.pas >/dev/null)
[ -x "$root/build/btfdump" ] || (cd "$root" && fpc -B -vewn -Fusrc -Fu"$MKRTL/src" -Fi"$MKRTL/src" -Fisrc -FUbuild -FEbuild tests/btfdump.pas >/dev/null)
w=$(mktemp -d); echo "work folder: $w"
mkdir "$w/start" "$w/mk"
"$root/build/mkdemo" fresh "$w/start" "$start" >/dev/null
python3 -I "$root/tests/mkscenario.py" "$w/sc" "$seed" "$a1" "$dels" "$a2" "$start"
cp "$w/start"/ADDRESS.* "$w/mk/"
"$root/build/mkdemo" replay "$w/mk" "$w/sc.ops"
TIMEOUT=${TIMEOUT:-3000} "$root/tests/netdemo_keys.sh" "$w/start" "$w/orig" 60 2 @"$w/sc.keys"
echo "original program:"; "$root/build/btfdump" "$w/orig/ADDRESS" | tail -2
echo "MKBTF:";            "$root/build/btfdump" "$w/mk/ADDRESS" | tail -2
python3 -I "$root/tests/btfcheck.py" --minfill "$w/orig/ADDRESS" "$w/mk/ADDRESS"
python3 -I "$root/tests/btfcmp.py" "$w/orig/ADDRESS" "$w/mk/ADDRESS"

#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# wincheck.sh - cross-compiles MKBTF (and MKFile, MKPlat, MKFileWin, MKString) and the test programs for win64, then runs the tests as Windows programs under wine.
# Needs the Free Pascal run-time library built for win64 (a fpcupdeluxe cross install) and mingw binutils; wine is optional (without it only the compile is checked).
# usage: tests/wincheck.sh [full] [dir of the win64 units]
#   default: compile everything, run testbtf.exe under wine, check the files it wrote with btfcheck.py (a few seconds)
#   full:    also the save-mode crash test (every 25th write) and the several-programs test (4 programs, 60 operations) under wine (about 10 minutes)
# The win64 units come from $MK_WIN64_UNITS (for example $HOME/fpcupdeluxe/fpcsrc/rtl/units/x86_64-win64); without them the check is skipped, exit 0.
# Wine is not Windows: its file locks are close to the real ones but the locking has not been tried on a real Windows.
FULL=0
if [ "$1" = full ]; then FULL=1; shift; fi
U=${1:-$MK_WIN64_UNITS}
if [ -z "$U" ] || [ ! -f "$U/sysutils.ppu" ]; then echo "wincheck: skipped (no win64 units; set MK_WIN64_UNITS)"; exit 0; fi
cd "$(dirname "$0")/.." || exit 1
ROOT=$(pwd)
. tools/mkrtl.sh || exit 1   # MKRTL: the base units (sibling ../mkrtl, the submodule mkrtl, or $MKRTL)
# the packages of the FPC source tree that the units use: the source tree is three folders above the units
SRC=$(cd "$U/../../.." 2>/dev/null && pwd)
PK="-Fu$SRC/packages/rtl-extra/src/win -Fu$SRC/packages/rtl-extra/src/inc -Fi$SRC/packages/rtl-extra/src/win -Fi$SRC/packages/rtl-extra/src/inc -Fu$SRC/packages/winunits-base/src -Fu$SRC/packages/hash/src -Fu$SRC/packages/fcl-base/src"
W=$ROOT/build/win
rm -rf "$W"; mkdir -p "$W/o" "$W/t" "$W/work"
fail=0
FPCW="fpc -Twin64 -Px86_64 -B -Fu$U $PK -Fusrc -Fu"$MKRTL/src" -Fi"$MKRTL/src" -Fisrc -FU$W/o -XPx86_64-w64-mingw32-"

for u in MKFileWin MKPlat MKString MKFile MKBTF; do
  f=src/$u.pas; [ -f "$f" ] || f="$MKRTL/src/$u.pas"
  if $FPCW -vewn -s $f > "$W/$u.log" 2>&1; then
    n=$(grep -c Warning "$W/$u.log")
    [ "$n" = 0 ] || { echo "wincheck: $u has warnings"; grep Warning "$W/$u.log" | head -3; }
  else echo "wincheck: $u FAILED"; grep -E "Error|Fatal" "$W/$u.log" | head -5; fail=1; fi
done
[ $fail = 0 ] && echo "wincheck: MKFileWin MKPlat MKString MKFile MKBTF compile for win64"

if [ $fail = 0 ]; then
  for t in testbtf testsave testnet btfdump mkdemo; do
    if ! $FPCW -FE"$W/t" -vew tests/$t.pas > "$W/$t.log" 2>&1; then echo "wincheck: $t did not compile"; grep -E "Error|Fatal" "$W/$t.log" | head -5; fail=1; fi
  done
  [ $fail = 0 ] && echo "wincheck: testbtf testsave testnet btfdump mkdemo build as win64 programs"
fi

if [ $fail = 0 ] && command -v wine > /dev/null 2>&1; then
  # the main tests, as a Windows program; the real ADDRESS files are copied (the program does not change the originals)
  [ -f original/ADDRESS.DAT ] && cp original/ADDRESS.DAT original/ADDRESS.IX "$W/work/"
  sample=-; [ -f "$W/work/ADDRESS.DAT" ] && sample=.
  r=$(cd "$W/work" && WINEDEBUG=-all timeout 600 wine ../t/testbtf.exe $sample keep 2>&1 | tr -d '\r' | grep -E "FAIL|checks passed")
  echo "wincheck: testbtf under wine: $r" | tr '\n' ' '; echo
  case "$r" in *" 0 failed"*) ;; *) fail=1;; esac
  if command -v python3 > /dev/null 2>&1 && [ -f "$W/work/testbtf.DAT" ]; then
    set -- "$W/work/testbtf"; [ -f "$W/work/ADDRCOPY.DAT" ] && set -- "$@" "$W/work/ADDRCOPY"
    c=$(python3 -I tests/btfcheck.py --minfill "$@" 2>&1)
    echo "$c" | sed 's/^/wincheck: structure check: /'
    echo "$c" | grep -q PROBLEMS && fail=1
    echo "$c" | grep -q Traceback && fail=1
  fi
else
  [ $fail = 0 ] && echo "wincheck: wine not found, the programs were not run"
fi

if [ $FULL = 1 ] && [ $fail = 0 ] && command -v wine > /dev/null 2>&1 && command -v python3 > /dev/null 2>&1; then
  # the Python drivers find their programs in <root>/build/<name>: a copy of them with wrappers that start the .exe files under wine
  R=$W/root; mkdir -p "$R/build" "$R/tests"; cp tests/*.py "$R/tests/"
  for t in testsave testnet; do
    printf '#!/bin/sh\nWINEDEBUG=-all exec wine %s/t/%s.exe "$@"\n' "$W" $t > "$R/build/$t"; chmod +x "$R/build/$t"
  done
  r=$(cd "$R" && python3 -I tests/savetest.py 300 25 2>&1 | tr -d '\r' | tail -2)
  echo "wincheck: save mode under wine: $r" | tr '\n' ' '; echo
  case "$r" in *" 0 problems"*) ;; *) fail=1;; esac
  r=$(cd "$R" && python3 -I tests/nettest.py 4 60 2>&1 | tr -d '\r')
  echo "wincheck: several programs under wine: $(echo "$r" | grep -c ': OK') parts OK, $(echo "$r" | grep -c FAIL) failed"
  echo "$r" | grep -q -e FAIL -e PROBLEMS -e Traceback && fail=1
fi

[ $fail = 0 ] && echo "wincheck: OK" || echo "wincheck: FAILED"
exit $fail

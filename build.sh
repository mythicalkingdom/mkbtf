#!/bin/sh
# Build the MKBTF unit and the test tools with Free Pascal.
#   ./build.sh           compile everything into build/
#   ./build.sh test      build, then run the tests: the real ADDRESS files in
#                        original/ (read only), a made-up fileblock, and the
#                        independent structure check (tests/btfcheck.py)
#   ./build.sh clean     remove build/ output
set -e
cd "$(dirname "$0")"
. tools/mkrtl.sh || exit 1   # MKRTL: the base units (sibling ../mkrtl, the submodule mkrtl, or $MKRTL)
mkdir -p build

case "$1" in
  clean)
    rm -f build/*
    exit 0 ;;
esac

# -B rebuilds every unit, so a stale .ppu can never hide a source change.
fpc -B -vewn -Fusrc -Fu"$MKRTL/src" -Fi"$MKRTL/src" -Fisrc -FUbuild -FEbuild tests/testbtf.pas

if [ "$1" = "test" ]; then
  root=$(pwd)
  sample="-"
  [ -f original/ADDRESS.DAT ] && sample="$root/original"
  before=$(find original -name 'ADDRESS.*' -exec md5sum {} + 2>/dev/null | sort)
  scratch=$(mktemp -d)
  (cd "$scratch" && "$root"/build/testbtf "$sample" keep) || { rm -rf "$scratch"; exit 1; }
  if command -v python3 >/dev/null 2>&1; then
    python3 -I tests/btfcheck.py "$root"/original/ADDRESS 2>/dev/null | grep -c ' OK$' | sed 's/$/ original file pair passes the independent structure check/'
    python3 -I tests/btfcheck.py --minfill "$scratch"/testbtf "$scratch"/ADDRCOPY | grep -c ' OK$' | sed 's/$/ files written or changed by MKBTF pass it too (with --minfill)/'
    if python3 -I tests/btfcheck.py --minfill "$scratch"/testbtf "$scratch"/ADDRCOPY | grep -q PROBLEMS; then
      python3 -I tests/btfcheck.py --minfill "$scratch"/testbtf "$scratch"/ADDRCOPY | grep -A8 PROBLEMS
      rm -rf "$scratch"; exit 1
    fi
  fi
  rm -rf "$scratch"
  # save mode: crash at about every 7th write, roll back, compare (about 10 seconds)
  fpc -B -vewn -Fusrc -Fu"$MKRTL/src" -Fi"$MKRTL/src" -Fisrc -FUbuild -FEbuild tests/testsave.pas >/dev/null
  python3 -I tests/savetest.py 300 7 || exit 1
  # several programs at once on one fileblock, and killed ones (about 15 seconds)
  fpc -B -vewn -Fusrc -Fu"$MKRTL/src" -Fi"$MKRTL/src" -Fisrc -FUbuild -FEbuild tests/testnet.pas >/dev/null
  python3 -I tests/nettest.py 6 150 || exit 1
  after=$(find original -name 'ADDRESS.*' -exec md5sum {} + 2>/dev/null | sort)
  [ "$before" = "$after" ] && echo "samples unchanged" || { echo "SAMPLES WERE MODIFIED"; exit 1; }
fi

# SPDX-License-Identifier: GPL-3.0-or-later
# mkrtl.sh - sourced by the build scripts (run from the top of the project): sets MKRTL to the base units project (mkrtl).
# Order: $MKRTL, a sibling checkout ../mkrtl (development), the git submodule ./mkrtl (git submodule update --init).
if [ -z "$MKRTL" ]; then
  if [ -f ../mkrtl/src/MKFile.pas ]; then MKRTL=../mkrtl
  else MKRTL=mkrtl; fi
fi
if [ ! -f "$MKRTL/src/MKFile.pas" ]; then echo "MKFile.pas not found in $MKRTL/src (the project mkrtl: run git submodule update --init, put it next to this one, or set MKRTL)" >&2; exit 1; fi
export MKRTL

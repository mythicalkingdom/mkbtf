#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Runs the ORIGINAL B-Tree Filer demo (original/NETDEMO.EXE) on a copy of a
# folder holding ADDRESS.DAT / ADDRESS.IX, typing the keys given with the help of
# tests/mkkeys.py, in DOSBox-X without a window (SDL dummy video driver).
#
#   tests/netdemo_keys.sh <folder> <outfolder> <delay-ticks> <pace-ticks> <key tokens...>
#
# <folder> is not changed; the files after the run are left in <outfolder>.
# The key tokens must end with the ones that quit the program ("esc y"), or the
# run is killed after $TIMEOUT seconds (default 300) and the files are not closed.
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
src=$1; out=$2; delay=$3; pace=$4; shift 4
rm -rf "$out"; mkdir -p "$out"
cp "$src"/ADDRESS.* "$out"/
work=$(mktemp -d)
cp "$root/original/NETDEMO.EXE" "$work/"
python3 -I "$root/tests/mkkeys.py" "$work/KEYS.COM" "$delay" "$pace" "$@"
mkdir "$work/fb"; cp "$out"/ADDRESS.* "$work/fb/"
(cd "$work" && SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy timeout -s KILL ${TIMEOUT:-300} dosbox-x -nogui -nomenu -fastlaunch -noconfig \
  -c "mount c ." -c "c:" -c "cd fb" -c "..\\KEYS.COM" -c "..\\NETDEMO.EXE /D" -c "exit" >/dev/null 2>&1 </dev/null) || true
cp "$work"/fb/ADDRESS.* "$out"/
rm -rf "$work"

#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Runs the ORIGINAL B-Tree Filer demo (original/NETDEMO.EXE, built with the
# original FILER unit) in DOSBox-X on a folder holding ADDRESS.DAT / ADDRESS.IX,
# typing keys into it with AUTOTYPE and saving screenshots of the DOSBox-X window.
#
#   KEYS="enter , , , , f9" tests/netdemo_run.sh <folder> <shot-prefix> <secs>...
#
# <folder> is used as it is (the program may change it); take a copy first.
# One screenshot is taken after each <secs> (counted from 5 s after the start);
# a screenshot fails if the program has already quit, which is fine.
# Keys: "enter" answers the Save mode question (default N), "f3 y" deletes the
# highlighted record, "f5" switches the key, "f9" is the status line,
# "pagedown", "esc y" quits (needed to close the files cleanly).
# Needs: dosbox-x, xwininfo, ImageMagick import, a display.  It opens a DOSBox-X
# window on the display for the time it runs.  PACE = seconds between keys.
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
cp "$root/original/NETDEMO.EXE" "$work/"
cp -r "$1" "$work/fb"
d=$work; shift; pre=$1; shift
(cd "$d" && timeout -s KILL 120 dosbox-x -nogui -nomenu -fastlaunch -noconfig \
  -c "mount c ." -c "c:" -c "cd fb" -c "autotype -w 9 -p ${PACE:-0.7} $KEYS" \
  -c "..\\NETDEMO.EXE /D" -c "exit" >/dev/null 2>&1 </dev/null) &
sleep 5
id=$(xwininfo -root -tree | grep 'DOSBox-X' | grep -v Xephyr | head -1 | awk '{print $1}')
for t in "$@"; do sleep "$t"; import -window "$id" "$pre$(date +%s).png" 2>/dev/null || true; done
wait
echo "files after the run are in $work/fb"

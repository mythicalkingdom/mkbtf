#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Crash test for save mode (the .DIA file) of MKBTF.

A fileblock is changed step by step in save mode.  The program is made to stop
dead after the n-th write to the files, for many n.  Opening the file again
must roll the unfinished step back: the contents must be exactly the state after
the steps before (or the state after the step in progress, if it was just
complete), the structure must pass tests/btfcheck.py, and the .DIA file must be
down to its one byte.

usage: savetest.py [steps] [stride]      (run from the project folder, after ./build.sh)
"""
import os, shutil, subprocess, sys, tempfile

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
tool = os.path.join(root, 'build', 'testsave')
check = os.path.join(root, 'tests', 'btfcheck.py')
steps = int(sys.argv[1]) if len(sys.argv) > 1 else 300
stride = int(sys.argv[2]) if len(sys.argv) > 2 else 1

def run(args, cwd, ok=(0,)):
    r = subprocess.run([tool] + args, cwd=cwd, capture_output=True, text=True)
    if r.returncode not in ok:
        print('FAILED', args, r.returncode, r.stdout[-300:], r.stderr[-300:])
        sys.exit(1)
    return r

tmp = tempfile.mkdtemp()
try:
    base = os.path.join(tmp, 'base')
    os.mkdir(base)
    run(['make', 'T'], base)
    r = run(['sigs', 'T', str(steps)], base)
    # the save mode run above changed base; make the base again
    for f in os.listdir(base): os.remove(os.path.join(base, f))
    run(['make', 'T'], base)
    r = run(['sigs', 'T', str(steps)], base)
    sig = {}
    for line in r.stdout.splitlines():
        a = line.split()
        if len(a) == 3 and a[1] == 'SIG':
            sig[int(a[0])] = a[2]
    assert len(sig) == steps + 1, len(sig)
    for f in os.listdir(base): os.remove(os.path.join(base, f))
    run(['make', 'T'], base)
    w = run(['writes', 'T', '1', str(steps)], base)
    total = int(w.stdout.split()[1])
    for f in os.listdir(base): os.remove(os.path.join(base, f))
    run(['make', 'T'], base)
    print('%d steps, %d writes; crash at every %d. write' % (steps, total, stride))
    work = os.path.join(tmp, 'work')
    bad = 0
    rolled = 0
    tested = 0
    for n in range(1, total + 1, stride):
        if os.path.exists(work): shutil.rmtree(work)
        shutil.copytree(base, work)
        r = run(['run', 'T', '1', str(steps), str(n)], work, ok=(0, 99))
        if r.returncode == 0:
            continue
        cur = int(open(os.path.join(work, 'T.PRG')).read().split()[0])
        s = run(['sig', 'T'], work, ok=(0, 2))   # Open repairs only read/write; sig opens read only
        # a leftover .DIA must be repaired by a normal open: do that with a no-step save run
        run(['run', 'T', '1', '0', '0'], work)
        s = run(['sig', 'T'], work)
        got = s.stdout.split()[1]
        dia = [f for f in os.listdir(work) if f.upper() == 'T.DIA']
        dlen = os.path.getsize(os.path.join(work, dia[0])) if dia else -1
        tested += 1
        if got == sig[cur - 1]:
            rolled += 1
        elif got != sig[cur]:
            bad += 1
            print('crash at write %d (step %d): state is neither before nor after' % (n, cur))
        if dlen != 1:
            bad += 1
            print('crash at write %d: .DIA is %d bytes' % (n, dlen))
        c = subprocess.run([sys.executable, '-I', check, os.path.join(work, 'T')], capture_output=True, text=True)
        if 'PROBLEMS' in c.stdout or c.returncode != 0:
            bad += 1
            print('crash at write %d (step %d): structure check\n%s' % (n, cur, c.stdout[-600:]))
        if bad > 10: break
    print('%d crashes tested, %d rolled back, %d problems' % (tested, rolled, bad))
    sys.exit(1 if bad else 0)
finally:
    shutil.rmtree(tmp, ignore_errors=True)

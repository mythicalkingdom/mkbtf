#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""mkscenario.py - a random run of adds and deletes on the address book made by
`mkdemo fresh <folder> START` (START, default 130, people Fresh001...), written twice:

  OUT.ops   one operation per line, for `mkdemo replay` (MKBTF does them)
  OUT.keys  the same operations as key tokens for tests/mkkeys.py, so that the
            original NETDEMO.EXE does them

Usage: mkscenario.py OUT SEED ADDS1 DELS ADDS2 [START]
  ADDS1 people are added, then DELS people (picked at random) are deleted, then
  ADDS2 more are added.  Names are made of letters only and never repeat.
  ops lines:  A first last zip     (zip '-' = none)      D first last
"""
import random, sys

out, seed, a1, dels, a2 = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5])
start = int(sys.argv[6]) if len(sys.argv) > 6 else 130
rnd = random.Random(seed)
people = {}                       # (first,last) lower case -> zip
for i in range(1, start + 1):
    people[('first%03d' % i, 'fresh%03d' % i)] = None
used = set(people)
ops = []

def word(lo, hi):
    return ''.join(rnd.choice('abcdefghijklmnopqrstuvwxyz') for _ in range(rnd.randint(lo, hi)))

def add():
    while True:
        # a few common letters at the front make clusters, so some pages fill up
        last = rnd.choice(['m', 'ma', 'mar', 'b', 'st', '']) + word(2, 6)
        first = word(1, 4)
        if (first, last) not in used: break
    used.add((first, last))
    zip_ = rnd.choice(['-', '-', '10001', '10002', '10003', '20001', '30001', '99999'])
    people[(first, last)] = zip_
    ops.append(('A', first, last, zip_))

def delete():
    k = rnd.choice(sorted(people))
    del people[k]
    ops.append(('D', k[0], k[1], ''))

for _ in range(a1): add()
for _ in range(dels): delete()
for _ in range(a2): add()

with open(out + '.ops', 'w') as f:
    for o in ops: f.write(' '.join(x for x in o if x) + '\n')
tok = ['enter', 'wait:20']          # answer the save mode question, let the browser start
for o in ops:
    if o[0] == 'A':
        tok += ['f2', 'wait:2', 'text:' + o[1], 'enter', 'text:' + o[2]]
        if o[3] != '-':
            tok += ['enter'] * 5 + ['text:' + o[3]]
        tok += ['ctrl-enter', 'wait:3']
    else:
        tok += ['f4', 'wait:2', 'text:' + o[1], 'enter', 'text:' + o[2], 'ctrl-enter', 'wait:3',
                'f3', 'wait:2', 'y', 'wait:3']
tok += ['wait:5', 'esc', 'wait:2', 'y']
with open(out + '.keys', 'w') as f:
    for i in range(0, len(tok), 12): f.write(' '.join(tok[i:i + 12]) + '\n')
print('%d operations, %d people at the end' % (len(ops), len(people)))

#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""btfcmp.py - compares two fileblocks (written by the original program and by
MKBTF from the same operations).

Usage: btfcmp.py NAME1 NAME2        (names without extension)
Compared: the .IX file page by page (header records, item counts, links, data refs
and key text; not the padding after a key's length byte, the stale bytes after the
last item of a page, or the unused rest of a free page); of the .DAT file the length, the
header record, and the first four bytes of every record on the free chain
(the record contents differ, the two programs do not write the same text).
Exit code 1 if they differ."""
import struct, sys

def load(n):
    return open(n + '.DAT', 'rb').read(), open(n + '.IX', 'rb').read()

(d1, x1), (d2, x2) = load(sys.argv[1]), load(sys.argv[2])
bad = []
if d1[:21] != d2[:21]:
    bad.append('DAT headers differ: %s / %s' % (d1[:21].hex(' '), d2[:21].hex(' ')))
if len(d1) != len(d2): bad.append('DAT lengths %d / %d' % (len(d1), len(d2)))
lr = struct.unpack_from('<i', d1, 12)[0]
def chain(d):
    out = []; r = struct.unpack_from('<i', d, 0)[0]
    while r != -1 and len(out) < 100000:
        nxt = struct.unpack_from('<i', d, r * lr)[0]; out.append((r, nxt)); r = nxt
    return out
if chain(d1) != chain(d2): bad.append('free record chains differ: %s / %s' % (chain(d1)[:6], chain(d2)[:6]))
if len(x1) != len(x2): bad.append('IX lengths %d / %d' % (len(x1), len(x2)))
else:
    nk = struct.unpack_from('<i', d1, 16)[0]; ofs = []; o = 0
    for k in range(nk):
        l = struct.unpack_from('<i', x1, o + 12)[0]; ofs.append((o, l)); o += l
    bl = o
    ignored = 0
    for k, (o, l) in enumerate(ofs, 1):
        kl = (l - 6) // 62 - 9; sz = kl + 9
        info1, info2 = x1[o:o + 26], x2[o:o + 26]
        if info1[:21] + info1[22:] != info2[:21] + info2[22:]: bad.append('key %d info records differ: %s / %s' % (k, info1.hex(' '), info2.hex(' ')))
        nr, ff = struct.unpack_from('<ii', x1, o + 8)[1], struct.unpack_from('<i', x1, o)[0]
        free = set(); r = ff
        while r != -1 and len(free) <= nr:
            free.add(r); r = struct.unpack_from('<i', x1, r * bl + o)[0]
        for row in range(1, len(x1) // bl):
            s1, s2 = x1[row * bl + o: row * bl + o + l], x2[row * bl + o: row * bl + o + l]
            if row in free:
                if s1[:4] != s2[:4]: bad.append('key %d free page %d: link differs' % (k, row))
                ignored += sum(1 for i in range(4, l) if s1[i] != s2[i]); continue
            n1 = struct.unpack_from('<H', s1, 0)[0]; n2 = struct.unpack_from('<H', s2, 0)[0]
            if n1 != n2 or s1[2:6] != s2[2:6]:
                bad.append('key %d page %d: item count / left link differ (%d / %d)' % (k, row, n1, n2)); continue
            for i in range(n1):
                it = 6 + i * sz
                L = s1[it + 8]
                if s1[it:it + 9 + min(L, kl)] != s2[it:it + 9 + min(L, kl)] or s2[it + 8] != L:
                    bad.append('key %d page %d item %d differs' % (k, row, i + 1)); break
                ignored += sum(1 for j in range(it + 9 + L, it + sz) if s1[j] != s2[j])
            ignored += sum(1 for j in range(6 + n1 * sz, l) if s1[j] != s2[j])
    if ignored: print('(%d bytes of key padding, stale page tails and free page contents differ; they are not read)' % ignored)
if bad:
    print('DIFFERENT'); print('\n'.join(bad)); sys.exit(1)
print('IDENTICAL (IX page by page; DAT header and free chain)')

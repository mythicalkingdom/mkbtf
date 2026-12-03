#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""btfcheck.py - independent structure check of B-Tree Filer 5.21 fileblocks.

Usage: btfcheck.py [--minfill] NAME [NAME ...]     (NAME with or without .DAT / .IX)

Written from FORMAT.md without using MKBTF.  Checks, for the data file: header
fields, file length, free record chain.  For each key: info record, KeyLen,
every page reachable exactly once, all leaves at one depth, keys in order
(duplicates by record number), item count against the info record, free page
chain, and that every page is either in the tree or on the free chain.
--minfill also requires every page except the root to be at least half full
(31 items), which holds for files changed by the original's own algorithms.
Exit code 1 if any file has problems."""
import struct, sys, os

PAGE = 62

def find(name, ext):
    base = name
    for e in ('.DAT', '.dat', '.IX', '.ix'):
        if base.endswith(e):
            base = base[:-len(e)]
    for cand in (base + '.' + ext, base + '.' + ext.lower()):
        if os.path.exists(cand):
            return cand
    return None

def check(name, minfill):
    probs = []
    dn, xn = find(name, 'DAT'), find(name, 'IX')
    if not dn:
        return ['no DAT file']
    d = open(dn, 'rb').read()
    ff, nfree, nrec, lenrec, nkeys = struct.unpack_from('<iiiii', d, 0)
    flag = d[20]
    if flag != 0: probs.append('modified mark is set (%d)' % flag)
    if lenrec < 21: probs.append('LenRec %d < 21' % lenrec); return probs
    if len(d) != (nrec + 1) * lenrec:
        probs.append('DAT length %d, expected %d' % (len(d), (nrec + 1) * lenrec))
    # free record chain
    seen = set(); r = ff
    while r != -1 and len(seen) <= nrec:
        if r < 1 or r > nrec or r in seen: probs.append('bad free record chain at %d' % r); break
        seen.add(r)
        r = struct.unpack_from('<i', d, r * lenrec)[0]
    if len(seen) != nfree: probs.append('free records %d, header says %d' % (len(seen), nfree))
    if nkeys == 0:
        return probs
    if not xn: return probs + ['no IX file']
    x = open(xn, 'rb').read()
    infos = []; ofs = 0
    for k in range(nkeys):
        f, nf, nr, lr, root, adk, fill, ku = struct.unpack_from('<iiiiiBBi', x, ofs)
        t = (lr - 6)
        if t % PAGE or t // PAGE - 9 < 1 or t // PAGE - 9 > 30:
            probs.append('key %d: bad LenRec %d' % (k + 1, lr)); return probs
        infos.append(dict(ofs=ofs, ff=f, nf=nf, nr=nr, lr=lr, root=root, adk=adk, ku=ku, kl=t // PAGE - 9))
        # the filler byte is not initialised by the original (it writes junk after a
        # roll back), so any value is fine
        ofs += lr
    bl = ofs
    maxp = max(i['nr'] for i in infos)
    # longer is fine: DeleteAllKeys (and a rolled back change) leave unused rows
    if len(x) < (maxp + 1) * bl or len(x) % bl:
        probs.append('IX length %d, expected %d' % (len(x), (maxp + 1) * bl))
    for k, I in enumerate(infos, 1):
        kl = I['kl']; sz = kl + 9
        def page(p):
            b = p * bl + I['ofs']
            n, back = struct.unpack_from('<Hi', x, b)
            items = []
            for j in range(n):
                o = b + 6 + j * sz
                dr, pr = struct.unpack_from('<ii', x, o)
                L = x[o + 8]
                if L > kl: probs.append('key %d page %d: key length byte %d > %d' % (k, p, L, kl))
                items.append((x[o + 9:o + 9 + min(L, kl)], dr, pr))
            return n, back, items
        reached = {}; leafdepth = []; keys = []
        def walk(p, depth, root):
            if p < 1 or p > I['nr']: probs.append('key %d: bad page ref %d' % (k, p)); return
            if p in reached: probs.append('key %d: page %d reached twice' % (k, p)); return
            reached[p] = 1
            n, back, items = page(p)
            if n > PAGE: probs.append('key %d page %d: %d items' % (k, p, n)); return
            if n < 1 and not root: probs.append('key %d page %d empty' % (k, p))
            if minfill and not root and n < PAGE // 2: probs.append('key %d page %d only %d items' % (k, p, n))
            kids = [back] + [it[2] for it in items]
            if all(c == 0 for c in kids): leafdepth.append(depth)
            elif any(c == 0 for c in kids): probs.append('key %d page %d: mixed leaf and branch' % (k, p))
            if back: walk(back, depth + 1, False)
            for key, dr, pr in items:
                keys.append((key, dr))
                if pr: walk(pr, depth + 1, False)
        if I['root']: walk(I['root'], 1, True)
        if len(set(leafdepth)) > 1: probs.append('key %d: leaves at depths %s' % (k, sorted(set(leafdepth))))
        if len(keys) != I['ku']: probs.append('key %d: %d keys in the tree, info says %d' % (k, len(keys), I['ku']))
        for a, b in zip(keys, keys[1:]):
            ok = a[0] < b[0] or (a[0] == b[0] and I['adk'] and a[1] < b[1])
            if not ok: probs.append('key %d: out of order %r,%d then %r,%d' % (k, a[0], a[1], b[0], b[1])); break
        for key, dr in keys:
            if dr < 1 or dr > nrec: probs.append('key %d: data ref %d outside the data file' % (k, dr)); break
        free = set(); r = I['ff']
        while r != -1 and len(free) <= I['nr']:
            if r < 1 or r > I['nr'] or r in free or r in reached:
                probs.append('key %d: bad free page chain at %d' % (k, r)); break
            free.add(r)
            r = struct.unpack_from('<i', x, r * bl + I['ofs'])[0]
        if len(free) != I['nf']: probs.append('key %d: free pages %d, info says %d' % (k, len(free), I['nf']))
        lost = I['nr'] - len(reached) - len(free)
        if lost: probs.append('key %d: %d pages neither in the tree nor free' % (k, lost))
    return probs

def main():
    args = sys.argv[1:]
    minfill = False
    if args and args[0] == '--minfill':
        minfill = True; args = args[1:]
    bad = 0
    for n in args:
        p = check(n, minfill)
        if p:
            bad += 1
            print('%s: PROBLEMS' % n)
            for q in p[:8]: print('   ', q)
        else:
            print('%s: OK' % n)
    sys.exit(1 if bad else 0)

main()

#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""mkkeys.py - makes KEYS.COM, a DOS TSR that types a list of keys into whatever
program runs after it, by putting them into the BIOS keyboard buffer (INT 16h
function 5) from the timer interrupt.  Unlike DOSBox-X's AUTOTYPE it can send
Ctrl+Enter, and DOSBox-X can run without a window.

Usage: mkkeys.py OUT.COM DELAY_TICKS PACE_TICKS TOKEN...
  A tick is 1/18.2 s.  Nothing is typed for DELAY ticks after KEYS.COM is
  loaded, then one key every PACE ticks.
Tokens: enter ctrl-enter esc tab space up down home end pageup pagedown f1..f10
        y n (a single character is typed as it is)
        text:ABC (each letter, digit, space or - typed in turn)
        @file    (more tokens, whitespace separated, read from a file)
        wait:N   (N extra PACE intervals with no key)
"""
import sys, struct

SC = {}
for i, c in enumerate('1234567890'): SC[c] = 0x02 + i
for c, s in zip('qwertyuiop', range(0x10, 0x1A)): SC[c] = s
for c, s in zip('asdfghjkl', range(0x1E, 0x27)): SC[c] = s
for c, s in zip('zxcvbnm', range(0x2C, 0x33)): SC[c] = s
SC[' '] = 0x39; SC['-'] = 0x0C

SPECIAL = {'enter': 0x1C0D, 'ctrl-enter': 0x1C0A, 'esc': 0x011B, 'tab': 0x0F09,
           'space': 0x3920, 'up': 0x4800, 'down': 0x5000, 'home': 0x4700,
           'end': 0x4F00, 'pageup': 0x4900, 'pagedown': 0x5100}
for n in range(1, 11): SPECIAL['f%d' % n] = ((0x3B + n - 1) << 8)

def keys_for(tok):
    if tok in SPECIAL: return [SPECIAL[tok]]
    if len(tok) == 1: return keys_for('text:' + tok)
    if tok.startswith('wait:'): return [1] * int(tok[5:])
    if tok.startswith('text:'):
        out = []
        for ch in tok[5:]:
            lo = ch.lower()
            if lo not in SC: sys.exit('cannot type %r' % ch)
            out.append((SC[lo] << 8) | ord(ch))
        return out
    sys.exit('unknown token %r' % tok)

def main():
    out, delay, pace = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    keys = []
    toks = []
    for t in sys.argv[4:]:
        if t.startswith('@'): toks += open(t[1:]).read().split()
        else: toks.append(t)
    for t in toks: keys += keys_for(t)
    keys.append(0)
    P = lambda w: struct.pack('<H', w)
    init_len = 29
    keys_off = 0x46 + init_len
    code = bytearray()
    code += b'\xE9' + P(0x46 - 3)                  # 00 jmp init
    code += b'\0\0\0\0'                            # 03 old INT 1Ch
    code += P(delay)                               # 07 count
    code += P(0x100 + keys_off)                    # 09 pointer
    code += bytes([0x50, 0x53, 0x51, 0x1E, 0x0E, 0x1F])        # 0B push ax bx cx ds; push cs; pop ds
    code += bytes([0xFF, 0x0E, 0x07, 0x01])        # 11 dec word [0107]
    code += bytes([0x75, 0x26])                    # 15 jnz done
    code += bytes([0xC7, 0x06, 0x07, 0x01]) + P(pace)           # 17 mov [0107],pace
    code += bytes([0x8B, 0x1E, 0x09, 0x01])        # 1D mov bx,[0109]
    code += bytes([0x8B, 0x0F])                    # 21 mov cx,[bx]
    code += bytes([0x85, 0xC9])                    # 23 test cx,cx
    code += bytes([0x74, 0x10])                    # 25 jz finished
    code += bytes([0x83, 0x06, 0x09, 0x01, 0x02])  # 27 add word [0109],2
    code += bytes([0x83, 0xF9, 0x01])              # 2C cmp cx,1
    code += bytes([0x74, 0x0C])                    # 2F je done
    code += bytes([0xB4, 0x05, 0xCD, 0x16])        # 31 mov ah,5; int 16h
    code += bytes([0xEB, 0x06])                    # 35 jmp done
    code += bytes([0xC7, 0x06, 0x07, 0x01, 0xFF, 0xFF])         # 37 finished: count = FFFF
    code += bytes([0x1F, 0x59, 0x5B, 0x58])        # 3D done: pop ds cx bx ax
    code += bytes([0x2E, 0xFF, 0x2E, 0x03, 0x01])  # 41 jmp far [cs:0103]
    assert len(code) == 0x46, hex(len(code))
    init = bytearray()
    init += bytes([0xB8, 0x1C, 0x35, 0xCD, 0x21])              # get INT 1Ch
    init += bytes([0x89, 0x1E, 0x03, 0x01, 0x8C, 0x06, 0x05, 0x01])
    init += bytes([0xBA, 0x0B, 0x01, 0xB8, 0x1C, 0x25, 0xCD, 0x21])   # set INT 1Ch
    total = 0x46 + init_len + 2 * len(keys)
    paras = (0x100 + total + 15) >> 4
    init += bytes([0xBA]) + P(paras) + bytes([0xB8, 0x00, 0x31, 0xCD, 0x21])  # TSR
    assert len(init) == init_len, len(init)
    data = bytes(code) + bytes(init) + b''.join(P(k) for k in keys)
    open(out, 'wb').write(data)

main()

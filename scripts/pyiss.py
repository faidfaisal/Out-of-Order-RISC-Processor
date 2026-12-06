#!/usr/bin/env python3
"""
pyiss.py - second, independently written ISA model (Python).

Used for differential testing of the C++ golden model (tb/cpp/iss.h): both
models run the same program and must agree on every retired instruction.
This guards against a bug in the reference model masking an RTL bug.

usage: pyiss.py prog.imem.hex prog.dmem.hex  -> prints one line per retirement
"""
import sys

M = 0xFFFFFFFF


def sx(v, bits):
    v &= (1 << bits) - 1
    return v - (1 << bits) if v >> (bits - 1) else v


def s32(v):
    return sx(v, 32)


def load(path, words, fill):
    mem = [fill] * words
    i = 0
    for line in open(path):
        line = line.split("//")[0]
        for tok in line.split():
            if tok.startswith("@"):
                i = int(tok[1:], 16)
                continue
            if i < words:
                mem[i] = int(tok, 16)
            i += 1
    return mem


def run(imem, dmem, max_steps=10_000_000):
    x = [0] * 32
    pc = 0
    trace = []
    for _ in range(max_steps):
        ins = imem[(pc >> 2) & 4095]
        op, rd, f3 = ins & 0x7F, (ins >> 7) & 31, (ins >> 12) & 7
        rs1, rs2, f7 = (ins >> 15) & 31, (ins >> 20) & 31, ins >> 25
        a, b = x[rs1], x[rs2]
        iI = sx(ins >> 20, 12)
        iS = sx(((ins >> 25) << 5) | ((ins >> 7) & 31), 12)
        iB = sx((((ins >> 31) & 1) << 12) | (((ins >> 7) & 1) << 11) |
                (((ins >> 25) & 0x3F) << 5) | (((ins >> 8) & 0xF) << 1), 13)
        iJ = sx((((ins >> 31) & 1) << 20) | (((ins >> 12) & 0xFF) << 12) |
                (((ins >> 20) & 1) << 11) | (((ins >> 21) & 0x3FF) << 1), 21)
        nxt, val, store, halt = (pc + 4) & M, None, None, False
        if op == 0x37:
            val = ins & 0xFFFFF000
        elif op == 0x17:
            val = (pc + (ins & 0xFFFFF000)) & M
        elif op == 0x6F:
            val, nxt = (pc + 4) & M, (pc + iJ) & M
        elif op == 0x67:
            val, nxt = (pc + 4) & M, (a + iI) & M & ~1
        elif op == 0x63:
            cond = {0: a == b, 1: a != b, 4: s32(a) < s32(b), 5: s32(a) >= s32(b),
                    6: a < b, 7: a >= b}.get(f3)
            if cond:
                nxt = (pc + iB) & M
        elif op == 0x03 and f3 == 2:
            val = dmem[((a + iI) & M) >> 2 & 16383]
        elif op == 0x23 and f3 == 2:
            addr = (a + iS) & M & ~3
            dmem[addr >> 2 & 16383] = b
            store = (addr, b)
        elif op == 0x13:
            sh = iI & 31
            val = {0: a + iI, 2: int(s32(a) < iI), 3: int(a < (iI & M)), 4: a ^ (iI & M),
                   6: a | (iI & M), 7: a & (iI & M), 1: a << sh,
                   5: (s32(a) >> sh) if f7 & 0x20 else (a >> sh)}[f3] & M
        elif op == 0x33:
            if f7 == 1:
                if f3 < 4:
                    val = {0: s32(a) * s32(b), 1: (s32(a) * s32(b)) >> 32,
                           2: (s32(a) * b) >> 32, 3: (a * b) >> 32}[f3] & M
            else:
                sh = b & 31
                val = {0: (a - b) if f7 & 0x20 else (a + b), 1: a << sh,
                       2: int(s32(a) < s32(b)), 3: int(a < b), 4: a ^ b,
                       5: (s32(a) >> sh) if f7 & 0x20 else (a >> sh),
                       6: a | b, 7: a & b}[f3] & M
        elif op == 0x73:
            halt, nxt = True, pc
        rec = f"{pc:08x}"
        if val is not None and rd != 0:
            x[rd] = val
            rec += f" x{rd}={val:08x}"
        if store:
            rec += f" [{store[0]:08x}]={store[1]:08x}"
        trace.append(rec)
        pc = nxt
        if halt:
            break
    return trace, x, dmem


if __name__ == "__main__":
    im = load(sys.argv[1], 4096, 0x13)
    dm = load(sys.argv[2], 16384, 0) if len(sys.argv) > 2 else [0] * 16384
    tr, _, _ = run(im, dm)
    print("\n".join(tr))

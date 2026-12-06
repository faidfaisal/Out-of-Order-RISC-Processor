#!/usr/bin/env python3
"""
expected.py - independent Python reference results for each benchmark.

Used by `make iss-check` to validate the golden ISS (and the assembler)
before they are trusted as the reference for RTL co-simulation.
"""
M = 0xFFFFFFFF


def s32(v):
    v &= M
    return v - (1 << 32) if v & 0x80000000 else v


def vector_sum():
    return sum(3 * i + 1 for i in range(256)) & M


def memcpy():
    x, src = 12345, []
    for _ in range(512):
        x = (x * 1103515245 + 1234) & M
        src.append(x)
    acc = 0
    for i, v in enumerate(src):
        rot = ((v << 1) | (v >> 31)) & M
        acc = (acc + (rot ^ i)) & M
    return acc


def matmul():
    n = 12
    A = [[i + 2 * j + 1 for j in range(n)] for i in range(n)]
    B = [[3 * i - j for j in range(n)] for i in range(n)]
    return sum(A[i][k] * B[k][j] for i in range(n) for j in range(n) for k in range(n)) & M


def bubble_sort():
    x, arr = 7, []
    for _ in range(64):
        x = (x * 1664525 + 1013904223) & M
        arr.append(x >> 16)
    arr.sort()
    return 1  # a0 = sorted flag


def fib_recursive():
    a, b = 0, 1
    for _ in range(16):
        a, b = b, a + b
    return a


def ilp_mix():
    a1, a2, a3, a4, a5, s1 = 3, 1, 2, 3, 4, 5
    for t0 in range(200):
        a1 = (a1 * a1) & M
        a1 = (a1 + 7) & M
        a6 = (a1 * s1) & M
        a2 = (a2 + t0) & M
        a3 ^= a2
        a4 = (a4 + 5) & M
        a5 |= a4
        a2 = (a2 - a5) & M
        a3 = (a3 + a6) & M
        a4 = (a4 << 1) & M
        a4 >>= 1
        a5 &= 1023
    a0 = (a1 + a2) & M
    a0 ^= a3
    a0 = (a0 + a4 + a5) & M
    return a0


def dep_chain():
    a0 = 1
    for t0 in range(300):
        a0 = (a0 + 3) & M
        a0 ^= t0
        a0 = (a0 << 1) & M
        a0 >>= 1
        a0 = (a0 + a0) & M
        a0 = (a0 - t0) & M
    return a0


def pointer_chase():
    return (4 * sum(k + 100 for k in range(96))) & M


def cache_conflict():
    a0 = 64 * (10 + 20)
    A, B, C = 10, 20, 30
    for _ in range(64):
        A += 1
        B += 2
        C += 3
        a0 += A + B + C
    return a0 & M


EXPECTED = {
    "vector_sum": vector_sum,
    "memcpy": memcpy,
    "matmul": matmul,
    "bubble_sort": bubble_sort,
    "fib_recursive": fib_recursive,
    "ilp_mix": ilp_mix,
    "dep_chain": dep_chain,
    "pointer_chase": pointer_chase,
    "cache_conflict": cache_conflict,
}

if __name__ == "__main__":
    for k, f in EXPECTED.items():
        print(f"{k:16s} {f():#010x}")

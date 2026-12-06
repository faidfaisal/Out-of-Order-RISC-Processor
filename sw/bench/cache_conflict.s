# cache_conflict.s - demonstrates 2-way associativity and LRU replacement.
# Phase 1: two lines that map to the same set alternate -> they coexist
#          in the two ways, so all but the first accesses hit.
# Phase 2: three lines in the same set rotate -> LRU always evicts the line
#          needed next, so every access misses (and dirty lines write back).
# Set stride = SETS * 16 B = 256 B for the default 16-set cache.
        .equ ITERS, 64
        .text
main:   la    s0, BUF
        li    s1, ITERS
        li    a0, 0
        # ---- phase 1: A, B (same set)
        li    t0, 0
p1:     lw    t1, 0(s0)
        lw    t2, 256(s0)
        add   a0, a0, t1
        add   a0, a0, t2
        addi  t0, t0, 1
        blt   t0, s1, p1
        # ---- phase 2: A, B, C (same set), read-modify-write
        li    t0, 0
p2:     lw    t1, 0(s0)
        addi  t1, t1, 1
        sw    t1, 0(s0)
        lw    t2, 256(s0)
        addi  t2, t2, 2
        sw    t2, 256(s0)
        lw    t3, 512(s0)
        addi  t3, t3, 3
        sw    t3, 512(s0)
        add   a0, a0, t1
        add   a0, a0, t2
        add   a0, a0, t3
        addi  t0, t0, 1
        blt   t0, s1, p2
        halt

        .data
BUF:    .word 10
        .space 252
        .word 20
        .space 252
        .word 30
        .space 252

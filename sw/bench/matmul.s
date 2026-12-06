# matmul.s - C = A x B for 12x12 integer matrices (row-major).
# A[i][j] = i + 2j + 1, B[i][j] = 3i - j. a0 = sum of all C entries.
# Mix of loads, multiplies and adds with plenty of independent work.
        .equ N, 12
        .text
main:   la    s0, A
        la    s1, B
        la    s2, C
        li    s3, N
        # ---- initialise A and B
        li    t0, 0              # i
initi:  li    t1, 0              # j
initj:  mul   t2, t0, s3
        add   t2, t2, t1
        slli  t2, t2, 2          # byte offset of [i][j]
        slli  t3, t1, 1
        add   t3, t3, t0
        addi  t3, t3, 1          # i + 2j + 1
        add   t4, s0, t2
        sw    t3, 0(t4)
        slli  t3, t0, 1
        add   t3, t3, t0
        sub   t3, t3, t1         # 3i - j
        add   t4, s1, t2
        sw    t3, 0(t4)
        addi  t1, t1, 1
        blt   t1, s3, initj
        addi  t0, t0, 1
        blt   t0, s3, initi
        # ---- multiply
        slli  s4, s3, 2          # row stride in bytes
        li    a0, 0
        li    t0, 0              # i
mi:     li    t1, 0              # j
mj:     li    t5, 0              # acc
        mul   t2, t0, s4
        add   t2, s0, t2         # &A[i][0]
        slli  t3, t1, 2
        add   t3, s1, t3         # &B[0][j]
        li    t4, 0              # k
mk:     lw    a1, 0(t2)
        lw    a2, 0(t3)
        mul   a3, a1, a2
        add   t5, t5, a3
        addi  t2, t2, 4
        add   t3, t3, s4
        addi  t4, t4, 1
        blt   t4, s3, mk
        mul   a4, t0, s4
        add   a4, s2, a4
        slli  a5, t1, 2
        add   a4, a4, a5
        sw    t5, 0(a4)
        add   a0, a0, t5
        addi  t1, t1, 1
        blt   t1, s3, mj
        addi  t0, t0, 1
        blt   t0, s3, mi
        halt

        .data
A:      .space 576
B:      .space 576
C:      .space 576

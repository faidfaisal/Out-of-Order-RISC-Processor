# vector_sum.s - fill A[i] = 3*i + 1 (N = 256), then reduce.
# Streaming loads/stores with a short loop-carried dependency.
# Expected: a0 = 3 * (255*256/2) + 256 = 98176
        .equ N, 256
        .text
main:   la    s0, A
        li    t0, 0              # i
        li    t1, N
        li    t2, 1              # value = 3*i + 1
fill:   slli  t3, t0, 2
        add   t3, s0, t3
        sw    t2, 0(t3)
        addi  t2, t2, 3
        addi  t0, t0, 1
        blt   t0, t1, fill

        li    a0, 0
        mv    t3, s0
        slli  t4, t1, 2
        add   t4, s0, t4         # end pointer
sum:    lw    t5, 0(t3)
        lw    t6, 4(t3)          # unrolled x2
        add   a0, a0, t5
        add   a0, a0, t6
        addi  t3, t3, 8
        bltu  t3, t4, sum
        halt

        .data
A:      .space 1024

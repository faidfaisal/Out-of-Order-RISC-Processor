# bubble_sort.s - sort 64 pseudo-random words ascending.
# Data-dependent branches stress the predictor and mispredict recovery.
# a0 = 1 if the result is sorted, plus a position-weighted checksum in a1.
        .equ N, 64
        .text
main:   la    s0, ARR
        li    s1, N
        li    t2, 7                  # LCG state
        li    s2, 1664525
        li    s3, 1013904223
        li    t0, 0
gen:    mul   t2, t2, s2
        add   t2, t2, s3
        srli  t3, t2, 16             # keep values positive
        slli  t4, t0, 2
        add   t4, s0, t4
        sw    t3, 0(t4)
        addi  t0, t0, 1
        blt   t0, s1, gen

        addi  s4, s1, -1             # outer bound
outer:  li    t0, 0
        li    t6, 0                  # swapped flag
        mv    t1, s0
inner:  lw    a1, 0(t1)
        lw    a2, 4(t1)
        ble   a1, a2, noswap
        sw    a2, 0(t1)
        sw    a1, 4(t1)
        li    t6, 1
noswap: addi  t1, t1, 4
        addi  t0, t0, 1
        blt   t0, s4, inner
        addi  s4, s4, -1
        beqz  t6, done
        bgtz  s4, outer

done:   li    a0, 1                  # verify ordering, build checksum
        li    a1, 0
        li    t0, 0
        mv    t1, s0
        addi  s4, s1, -1
check:  lw    a2, 0(t1)
        lw    a3, 4(t1)
        mul   a4, a2, t0
        add   a1, a1, a4
        ble   a2, a3, ok
        li    a0, 0
ok:     addi  t1, t1, 4
        addi  t0, t0, 1
        blt   t0, s4, check
        halt

        .data
ARR:    .space 256

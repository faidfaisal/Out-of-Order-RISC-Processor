# memcpy.s - generate 512 pseudo-random words (LCG), copy them, checksum copy.
# Expected a0 is computed by the golden model (see scripts/expected.py).
        .equ N, 512
        .text
main:   la    s0, SRC
        la    s1, DST
        li    t1, N
        li    t2, 12345          # LCG state
        li    s2, 1103515245
        li    t0, 0
gen:    mul   t2, t2, s2
        addi  t2, t2, 1234
        slli  t3, t0, 2
        add   t3, s0, t3
        sw    t2, 0(t3)
        addi  t0, t0, 1
        blt   t0, t1, gen

        li    t0, 0              # copy, unrolled by 4
copy:   slli  t3, t0, 2
        add   t4, s0, t3
        add   t5, s1, t3
        lw    a1, 0(t4)
        lw    a2, 4(t4)
        lw    a3, 8(t4)
        lw    a4, 12(t4)
        sw    a1, 0(t5)
        sw    a2, 4(t5)
        sw    a3, 8(t5)
        sw    a4, 12(t5)
        addi  t0, t0, 4
        blt   t0, t1, copy

        li    a0, 0              # checksum = sum(rotl(x, 1) ^ i)
        li    t0, 0
chk:    slli  t3, t0, 2
        add   t3, s1, t3
        lw    a1, 0(t3)
        slli  a2, a1, 1
        srli  a3, a1, 31
        or    a2, a2, a3
        xor   a2, a2, t0
        add   a0, a0, a2
        addi  t0, t0, 1
        blt   t0, t1, chk
        halt

        .data
SRC:    .space 2048
DST:    .space 2048

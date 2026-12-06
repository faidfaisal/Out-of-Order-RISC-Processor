# ilp_mix.s - a long-latency multiply chain interleaved with independent
# ALU work. An out-of-order core overlaps the ALU work with the multiplies;
# an in-order-issue core stalls behind each multiply.
        .equ ITERS, 200
        .text
main:   li    s0, ITERS
        li    t0, 0
        li    a1, 3                  # multiply chain
        li    a2, 1
        li    a3, 2
        li    a4, 3
        li    a5, 4
        li    s1, 5
loop:   mul   a1, a1, a1             # serial MUL chain (loop carried)
        addi  a1, a1, 7
        mul   a6, a1, s1             # depends on chain
        add   a2, a2, t0             # independent ALU work ...
        xor   a3, a3, a2
        addi  a4, a4, 5
        or    a5, a5, a4
        sub   a2, a2, a5
        add   a3, a3, a6             # consumer of the multiply
        slli  a4, a4, 1
        srli  a4, a4, 1
        andi  a5, a5, 1023
        addi  t0, t0, 1
        blt   t0, s0, loop
        add   a0, a1, a2
        xor   a0, a0, a3
        add   a0, a0, a4
        add   a0, a0, a5
        halt

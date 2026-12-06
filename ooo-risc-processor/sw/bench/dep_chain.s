# dep_chain.s - fully serial dependency chain (no ILP).
# Out-of-order execution cannot help here: a useful lower bound on IPC gain.
        .equ ITERS, 300
        .text
main:   li    s0, ITERS
        li    t0, 0
        li    a0, 1
loop:   addi  a0, a0, 3
        xor   a0, a0, t0
        slli  a0, a0, 1
        srli  a0, a0, 1
        add   a0, a0, a0
        sub   a0, a0, t0
        addi  t0, t0, 1
        blt   t0, s0, loop
        halt

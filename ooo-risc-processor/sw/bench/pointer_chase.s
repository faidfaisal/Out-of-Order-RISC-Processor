# pointer_chase.s - build a 96-node linked list whose nodes are scattered
# with a 52-byte stride (permuted order), then walk it 4 times.
# Each load address depends on the previous load: memory-latency bound.
        .equ NODES, 96
        .text
main:   la    s0, POOL
        li    s1, NODES
        li    s2, 37                 # permutation step (coprime with NODES)
        # node k lives at POOL + perm(k)*52, perm(k) = (k*37) mod 96
        li    t0, 0
build:  mul   t1, t0, s2
        remloop:
        blt   t1, s1, inrange
        sub   t1, t1, s1
        j     remloop
inrange:
        addi  t2, t0, 1              # next node index (wraps to 0)
        blt   t2, s1, nowrap
        li    t2, 0
nowrap: mul   t3, t2, s2
rem2:   blt   t3, s1, in2
        sub   t3, t3, s1
        j     rem2
in2:    li    t4, 52
        mul   t5, t1, t4
        add   t5, s0, t5             # &node[k]
        mul   t6, t3, t4
        add   t6, s0, t6             # &node[k+1]
        sw    t6, 0(t5)              # next pointer
        addi  a1, t0, 100
        sw    a1, 4(t5)              # payload
        addi  t0, t0, 1
        blt   t0, s1, build

        li    a0, 0
        li    s3, 4                  # passes
        mv    t0, s0                 # start at node 0 (perm(0) = 0)
pass:   mv    t1, s1
walk:   lw    t2, 4(t0)
        lw    t0, 0(t0)
        add   a0, a0, t2
        addi  t1, t1, -1
        bnez  t1, walk
        addi  s3, s3, -1
        bnez  s3, pass
        halt

        .data
POOL:   .space 5120

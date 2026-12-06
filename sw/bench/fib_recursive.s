# fib_recursive.s - naive recursive Fibonacci, fib(16) = 987.
# Exercises JAL/JALR, a software stack (loads/stores) and return mispredicts.
        .text
main:   li    sp, 0x10000            # top of 64 KiB data memory
        li    a0, 16
        call  fib
        halt

fib:    li    t0, 2
        blt   a0, t0, base
        addi  sp, sp, -12
        sw    ra, 0(sp)
        sw    a0, 4(sp)
        addi  a0, a0, -1
        call  fib
        sw    a0, 8(sp)              # fib(n-1)
        lw    a0, 4(sp)
        addi  a0, a0, -2
        call  fib
        lw    t1, 8(sp)
        add   a0, a0, t1
        lw    ra, 0(sp)
        addi  sp, sp, 12
base:   ret

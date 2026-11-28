# Repeated loads/stores over a 16 KiB L1-resident array mixed with integer work.
# The initialization pass is outside the measure window.

    lui  x20, 0x80
    addi x1, x0, 0
    addi x2, x0, 1
    lui  x3, 1
initialize:
    slli x4, x1, 2
    add  x4, x20, x4
    sw   x2, 0(x4)
    addi x2, x2, 3
    addi x1, x1, 1
    addi x3, x3, -1
    bne  x3, x0, initialize

    addi x1, x0, 0
    lui  x2, 1
    addi x3, x0, 0
measure_start:
loop:
    slli x4, x1, 2
    add  x4, x20, x4
    lw   x5, 0(x4)
    add  x3, x3, x5
    xor  x3, x3, x1
    addi x5, x5, 1
    sw   x5, 0(x4)
    addi x1, x1, 1
    addi x2, x2, -1
    bne  x2, x0, loop
measure_end:
    lui x22, 0x84
    sw x3, 0(x22)
done: jal x0, done

# Dependent pointer chase over a 512 KiB ring: one pointer at the start of
# each 64-byte line. Initialization is sequential; each chase pass follows
# the loaded pointer and therefore has one outstanding dependent load.

    lui  x20, 0x80               # current node
    addi x21, x20, 64            # next node
    lui  x22, 2
    addi x22, x22, -1            # initialize nodes 0 through 8190
    lui  x23, 0x80               # ring base
init_loop:
    sw   x21, 0(x20)
    addi x20, x20, 64
    addi x21, x21, 64
    addi x22, x22, -1
    bne  x22, x0, init_loop
    sw   x23, 0(x20)             # node 8191 links back to base

    lui  x20, 0x80
    lui  x21, 2
warmup_loop:
    lw   x20, 0(x20)
    addi x21, x21, -1
    bne  x21, x0, warmup_loop

    lui  x20, 0x80
    lui  x21, 2
measure_start:
measure_loop:
    lw   x20, 0(x20)
    addi x21, x21, -1
    bne  x21, x0, measure_loop
measure_end:
    nop
done:
    jal  x0, done

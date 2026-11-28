# L2-resident locality: 2048 cache lines (128 KiB), beyond L1D capacity.
# Data is initialized and one full pass warms the hierarchy before measurement.

    lui  x20, 0x80
    lui  x21, 8                 # 32768 >> 4 = 2048 lines
    srli x21, x21, 4
    addi x22, x0, 1
init_loop:
    sw   x22, 0(x20)
    addi x22, x22, 1
    addi x20, x20, 64
    addi x21, x21, -1
    bne  x21, x0, init_loop

    lui  x20, 0x80
    lui  x21, 8
    srli x21, x21, 4
warmup_loop:
    lw   x23, 0(x20)
    addi x20, x20, 64
    addi x21, x21, -1
    bne  x21, x0, warmup_loop

    addi x22, x0, 0
    addi x24, x0, 3
measure_start:
measure_pass:
    lui  x20, 0x80
    lui  x21, 8
    srli x21, x21, 4
measure_loop:
    lw   x23, 0(x20)
    add  x22, x22, x23
    sw   x22, 0(x20)
    addi x20, x20, 64
    addi x21, x21, -1
    bne  x21, x0, measure_loop
    addi x24, x24, -1
    bne  x24, x0, measure_pass
measure_end:
    nop
done:
    jal  x0, done

# L1-resident streaming locality: a 16 KiB working set in 64-byte lines.
# Initialization and the warm-up pass are outside measure_start/measure_end.

    lui  x20, 0x80
    lui  x21, 1                 # 4096 words = 16 KiB
    addi x22, x0, 1
init_loop:
    sw   x22, 0(x20)
    addi x22, x22, 1
    addi x20, x20, 4
    addi x21, x21, -1
    bne  x21, x0, init_loop

    lui  x20, 0x80
    lui  x21, 1
warmup_loop:
    lw   x23, 0(x20)
    addi x20, x20, 4
    addi x21, x21, -1
    bne  x21, x0, warmup_loop

    lui  x20, 0x80
    lui  x21, 1
    addi x22, x0, 0
measure_start:
measure_loop:
    lw   x23, 0(x20)
    add  x22, x22, x23
    addi x23, x23, 1
    sw   x23, 0(x20)
    addi x20, x20, 4
    addi x21, x21, -1
    bne  x21, x0, measure_loop
measure_end:
    nop
done:
    jal  x0, done

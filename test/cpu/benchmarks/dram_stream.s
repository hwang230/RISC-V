# Sequential scan of 8192 lines (512 KiB), larger than the 256 KiB L2.
# A warm-up pass precedes a measured read/compute/store pass. Each loop
# touches one word per line to keep the dynamic instruction count bounded.

    lui  x20, 0x80
    lui  x21, 2                 # 8192 lines
    addi x22, x0, 0
warmup_loop:
    lw   x23, 0(x20)
    add  x22, x22, x23
    addi x20, x20, 64
    addi x21, x21, -1
    bne  x21, x0, warmup_loop

    lui  x20, 0x80
    lui  x21, 2
measure_start:
measure_loop:
    lw   x23, 0(x20)
    add  x22, x22, x23
    addi x23, x23, 1
    sw   x23, 0(x20)
    addi x20, x20, 64
    addi x21, x21, -1
    bne  x21, x0, measure_loop
measure_end:
    nop
done:
    jal  x0, done

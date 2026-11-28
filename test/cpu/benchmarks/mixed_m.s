# Mixed RV32M workload with dependent and independent multiply/MAC/divide.
# The fixed nonzero divisor keeps DIV/REM behavior deterministic.

    addi x1, x0, 97
    addi x2, x0, 31
    addi x3, x0, 7
    addi x4, x0, 300
    addi x5, x0, 1

measure_start:
loop:
    mul   x6, x1, x2
    mulh  x7, x1, x2
    mac   x3, x1, x2
    add   x1, x6, x3
    div   x8, x1, x2
    remu  x9, x6, x2
    xor   x1, x8, x9
    addi  x2, x2, 1
    sltiu x10, x2, 64
    bne   x10, x0, divisor_ok
    addi  x2, x0, 31
divisor_ok:
    addi x4, x4, -1
    bne  x4, x0, loop
measure_end:
    add x11, x3, x7
done: jal x0, done

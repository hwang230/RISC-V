# Integer mix: dependent and independent adds, logic, shifts and compares.
# 1000 iterations keep the dynamic trace bounded while amortizing startup.

    addi x1, x0, 13
    addi x2, x0, 77
    addi x3, x0, 3
    addi x4, x0, 1000
    addi x5, x0, 0
    addi x6, x0, 0

measure_start:
loop:
    add  x5, x5, x3
    xor  x2, x2, x5
    slli x6, x2, 3
    srl  x6, x6, x3
    sltu x7, x5, x6
    and  x2, x2, x7
    addi x1, x1, 1
    addi x4, x4, -1
    bne  x4, x0, loop
measure_end:
    add  x8, x1, x2
done: jal x0, done

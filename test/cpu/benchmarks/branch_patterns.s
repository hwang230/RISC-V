# Biased loop branch, alternating branch outcomes, and nested loops.
# This covers stable backward branches as well as rapidly changing outcomes.

    addi x1, x0, 1000
    addi x2, x0, 0
    addi x3, x0, 0
    addi x4, x0, 0
    addi x5, x0, 0
    addi x6, x0, 20
    addi x7, x0, 0

measure_start:
biased_loop:
    addi x2, x2, 1
    addi x1, x1, -1
    bne  x1, x0, biased_loop

    addi x1, x0, 1000
alternating_loop:
    xori x3, x3, 1
    beq  x3, x0, alternating_taken
    addi x5, x5, 1
    jal  x0, alternating_join
alternating_taken:
    addi x4, x4, 1
alternating_join:
    addi x1, x1, -1
    bne  x1, x0, alternating_loop

nested_outer:
    addi x8, x0, 40
nested_inner:
    addi x7, x7, 1
    addi x8, x8, -1
    bne  x8, x0, nested_inner
    addi x6, x6, -1
    bne  x6, x0, nested_outer
measure_end:
    add x9, x2, x7
done: jal x0, done

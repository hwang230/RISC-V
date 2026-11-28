# RV32 UVM verification

This directory contains a Questa UVM environment for standalone ALU units and
the in-order and OOO cores. Both full cache/DRAM hierarchies are elaborated in
the core tests so their controller FSMs receive Questa FSM code coverage. It is
separate from `test/cpu`; the existing Verilator regression and its locally
modified files are preserved.

## Structure

- `rv32_observation_if.sv` is the simulator-facing observation contract. A
  backend wrapper maps retirement ports and OOO event pulses onto it.
- `rv32_uvm_pkg.sv` defines typed retirement and OOO-event transactions, a
  constrained-random ALU item, a clocked retirement monitor, a coverage
  subscriber for ALU and architectural events, an ALU sequencer/driver/agent,
  a retirement scoreboard, and the UVM environment and test.
- `rv32_uvm_tb.sv` instantiates either backend, standalone ALU and divider,
  binds internal OOO event observations, initializes the DRAM image, and runs
  the UVM test.
- `run_questa.py` builds the selected backends, runs assembly programs against
  the existing independent RV32 reference traces, and merges UCDB reports.
- `rv32_retire_assertions.sv` contains interface-level safety properties.
- `coverage.md` is the functional coverage closure checklist and code coverage
  policy.

The core tests load the image into the integrated DRAM model and use the
existing independent retirement/store traces as the scoreboard oracle. The
runner also passes the reference stop PC. The scoreboard checks it on the
first retirement after the final trace row, then allows the standalone ALU
sequence to finish while the program remains in its terminal loop. The OOO
wrapper translates scheduler and ROB events into semantic event IDs and
normalized occupancy so coverage bins work with different queue capacities.

## Questa integration

Run from the repository root on a Questa host with its `uvm-1.2` library
available:

```sh
python3 src/verification/uvm/run_questa.py --backend both
```

The runner compiles UVM/testbench code into `work` without code coverage and
the CPU, caches, and DRAM into `rtl_cov` with statement, branch, condition,
expression, toggle, and FSM coverage enabled. By default it runs directed
CPU/OOO cases, all `assembly_files/*.s`, and all
`test/cpu/benchmarks/*.s` programs. Pass `--program assembly_files/program8.s`
to select programs, repeat the flag for a multi-program set, and adjust OOO
capacities or cache/DRAM latencies with the runner options. `--seed` controls
the constrained-random ALU sequence. The OOO full suite adds a tight-capacity
stress profile (ROB16/physical40/queues4/2/1/2) to reach resource-pressure bins.
The ROB pressure program warms the instruction cache before blocking
retirement on a data miss. The default configuration targets near-full and
full ROB bins, and the smaller configuration targets physical register pressure.
Each backend runs the exhaustive directed ALU sweep once. Every program still
runs the constrained-random ALU sequence, and the runner checks the merged
functional bins for closure.
UCDB databases and reports are written to
`src/verification/uvm/build/`. The current container has no Questa `vlog`,
`vsim`, or `vcover` executables, so the UVM code cannot be compiled or run here.

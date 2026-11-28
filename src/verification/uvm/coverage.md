# Coverage model and closure

## Functional coverage

The observation wrapper publishes one ALU sample per accepted execution
request and one retirement sample per valid retirement lane. `alu_op` values
use `cpu_pkg::alu_op_e`: 0–24 include every arithmetic, logical, shift,
comparison, branch, multiply, divide/remainder, and MAC operation. ALU request
coverage crosses each operation group with lhs/rhs edge classes (zero, one,
signed minimum/maximum, all ones, equal, and randomized), plus immediate/PC
source selection. This measures operation-level behavior for the top ALU and
its seven instantiated functional units.

Retirement coverage samples opcode class, each exact ALU operation, backend,
register-write presence, and trap outcome. Crosses retain backend distinctions
so in-order and OOO execution each demonstrate the operations and instruction
classes they support.

The wrapper emits semantic OOO events for one/two-wide dispatch, issue and
retirement; ROB near-full/full; issue-queue and physical-register pressure;
out-of-order completion; branch and exception recovery; and serialized CSR
execution. OOO event coverage crosses event type with execution unit and
normalized ROB occupancy bands (empty, low, medium, high, full). Emit one event
per event occurrence and sample current ROB occupancy as `0..100` percent.

The in-order core and fetch path do not expose a central FSM enum. Functional
coverage therefore observes redirects, stalls, flushes, branches, traps, and
memory waits as events. The UVM top elaborates the full L1I/L1D/L2/DRAM hierarchy.
The testbench has a functional bin for every declared L1I, L1D, L2, and DRAM
state. Questa separately reports extracted FSM state and transition coverage
alongside statement, branch, condition, expression, and toggle coverage.

## Code coverage and assertions

Enable Questa statement, branch, condition, expression, toggle, and FSM
coverage on the selected RTL. Compile UVM, testbench, and assertions without
DUT code coverage. Assertions run during all directed and
constrained-random tests. Constrained-random stimulus supplies legal ALU
operations and edge-case operand distributions; SVA properties check
architectural invariants such as no x0 write, second-lane ordering, and no
faulting side effects. The random constraints generate stimuli; assertions
check consequences and do not themselves create randomized behavior.

## Closure criteria

- The UVM test fails unless the direct ALU/divider functional coverage reaches
  100%, including every operation, operand-class cross, and source-mode cross.
- Hit every planned retirement and OOO event bin across the merged backend
  regression. Unsupported bins must be excluded with a documented reason
  rather than silently waived.
- Reach all OOO event bins and cross them with relevant execution-unit and
  occupancy categories through directed and constrained-random stress tests.
- Publish merged Questa code-coverage reports and functional coverage reports
  per backend and for the combined regression. Code coverage has no numeric
  pass threshold in this first rollout; uncovered code is reviewed and
  documented.
- Record random seeds and preserve a reproducible command line for every
  failure and coverage-closing run.

## Reviewing Verilator code coverage gaps

Merge passing runs from the same RTL revision with `verilator_coverage`.
Generate exact native point counts and a CSV with source, point type, and
instance for every zero-hit point. Run from `src`:

```sh
python3 verification/uvm/report_verilator.py /path/to/merged.dat --gaps /tmp/rtl-gaps.csv
```

The coverage points remain distinct across elaborated instances and parameter
profiles. Inspect a per-profile report to distinguish untaken behavior from
points disabled by elaboration parameters. The default in-order fetch ties
`consume_second` low, while the OOO regression exercises that path. The default
L1 latency uses combinational cache hits. The `slow_l1` profile runs the cache
conflict workload at latency 3 to exercise delayed hits and counter increments.
The reserved-encoding workload exercises rejected register, shift-immediate,
and branch encodings through decode and the architectural scoreboard.

Keep the raw counts visible. An uncovered point should remain in the gap report
until a passing case exercises it or its exclusion is supported by the RTL and
the configuration. For example, the decoder selects from all eight binary
`funct3` values under RV32M, so its inner `default` cannot be selected in
two-state simulation. Questa condition and extracted FSM coverage are tracked
separately from Verilator expression and functional state coverage.

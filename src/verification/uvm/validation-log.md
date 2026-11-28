# Verification issues and fixes

| Observed issue | Proposed solution and applied fix | Evidence |
| --- | --- | --- |
| Verilator rejected the OOO bin name `medium`, a reserved SystemVerilog keyword. | Rename the bin to `mid_occupancy`. | Both default backends elaborated. |
| Both smoke tests stopped at UVM startup because the run phase started after reset. | Call `run_test()` at time zero and release reset independently. Hold ALU traffic until reset is released. | Both rebuilt simulations reached transaction checking. |
| Verilator could not randomize ALU transactions without a solver. | Run with Z3 on the simulator's PATH. | Z3 passed a direct solver check. Both Z3-backed smoke tests reached the terminal PC after matching 27 retirement rows. |
| Both scoreboards read a spurious zero row at EOF and rejected the terminal instruction. | Read and parse each complete line. Pass the reference stop PC and validate the first retirement after the trace. | Both patched binaries built. Smoke retest is pending. |

Reference generation succeeded for all 24 in-order and 35 OOO default programs.
Final coverage and OpenROAD timing results are pending.

## OpenROAD preflight

The repository uses Docker Desktop for the pinned OpenROAD Flow Scripts
container. The Docker client is installed, but the Desktop socket was absent
during preflight. Start Docker Desktop and confirm the server responds before
launching the flow after verification passes. Collect post-route setup and hold
slack, total negative slack, violation counts, and unconstrained path checks
under the checked-in constraints for both CPU configurations.

Both stop-PC retests advanced to standalone division. The driver reported
zero for signed division by zero, despite the RTL's explicit all-ones
special case. The driver had sampled the result after an already-ready
response could be consumed. The fix holds response ready low until the
driver captures and checks the response through its clocking block, then
acknowledges it. Retest pending.

The original stress executable returned status zero after a UVM fatal.
The Questa runner checks the transcript for simulator errors and UVM
diagnostics as well as nonzero UVM error and fatal summary counts.

After the divider fix, both default smoke tests completed the ALU result
checks and reached the coverage gate. Verilator reported 4.74% via the
covergroup API. The gate now checks the explicit required operation and
cross masks, which also drive regression closure. The next run must verify
those masks and reconcile the native report before coverage signoff.

The stress run exposed that fetch redirects can update the instruction
address while the integrated L1I holds the old address internally. Fetch
discards that response. The stability assertion now permits the address
change after a redirect and continues checking other stalled requests.
Both changes require a retest.

Both corrected `program1.s` smoke tests passed with Verilator 5.052 and Z3.
Each hit 25/25 operation bins, 175/175 in each operand cross, and 75/75
in the source cross. Native covergroup API reporting still disagrees with
these explicit masks. RTL-only Verilator points with at least one hit:

| Backend | Line | Branch | Expression | Toggle |
| --- | ---: | ---: | ---: | ---: |
| In-order | 268/430 | 278/496 | 731/1332 | 20606/56822 |
| OOO | 316/499 | 383/640 | 913/1669 | 20383/62414 |

These are single-program results and count instrumented points per instance.
Full regression closure remains pending.

The smaller OOO configuration passed `ooo_resource_wraparound` and
`ooo_completion_pressure` with the corrected fetch assertion and divider
handshake. Together they exercised all four execution unit categories.
Docker Desktop's server responded with version 29.9.3 when checked outside
the sandbox. Synthesis still awaits the verification regression.

The third tight-capacity OOO test, `ooo_random_m`, passed. All three
stress programs now have functional counters and native coverage data.
The full suite runs the exhaustive ALU sweep once per backend and keeps
constrained random ALU checks on each program. The Verilator launcher
uses the simulation watchdog after the previous wall-clock limit
interfered with long runs on this host.

Inspecting the native ALU coverage data found 64 auto bins for each
seven-value operand enum and 1,600 bins for each operation/operand cross.
Only one auto bin per operand was hit. Both operands now declare their
seven enum values explicitly so the native coverage model has the same
denominator as the portable masks. Retest pending.

Verilator lint passed with the explicit ALU bins. A focused simulation
compiled the same covergroup definition, sampled all planned operation,
operand class, and source bins, and returned 100.00% from the native
coverage API. Integrated regression retest is pending.

The directed ROB pressure case passed on default OOO with zero UVM errors
or fatals. It hit all five occupancy bands. Combined with the three
tight-capacity stress tests, the reports hit 12/14 OOO events, 4/4 units,
5/5 occupancy bands, and 8/8 issue-event/unit bins. Exception recovery
and CSR serialization remain for the directed trap and CSR programs.

The directed `ooo_traps_all` run passed with zero UVM errors or fatals.
It hit exception recovery and CSR serialization. Together with the
pressure and stress tests, all 14 OOO event bins are now observed.
The ROB pressure program also passed on the smaller configuration.

The first four programs in the scaled Verilator regression passed on
in-order: `program1`, `program3`, `program10`, and `program11`. Their merged
RTL counts are 272/430 line, 292/496 branch, 741/1332 expression, and
18343/56822 toggle points. The full suite is still in progress.

The dirty-eviction program passed on both backends with no UVM errors
or fatals. Each run reached every monitored memory controller state:
4/4 L1I, 8/8 L1D, 8/8 L2, and 5/5 DRAM.

The in-order `control_flow` test hit the source cross's illegal bin on
AUIPC, which legally selects PC and immediate together. The standalone
cross now excludes that core-specific combination, while a separate
core cover property records it. The portable three-mode mask also
excludes simultaneous PC and immediate so it cannot miscount the event.
Retest pending.

The corrected `control_flow` retest passed on both backends with zero
UVM errors or fatals. Its retirement report includes all six branch
operations. The merged in-order report now passes the configured
functional coverage gates.

Both rebuilt exhaustive smoke tests passed and reported native standalone
ALU coverage of 100.00%, matching the explicit operation and cross masks.
Both reported zero UVM errors and fatals.

In-order verification passed all 24 original regression programs after the
corrected control-flow retest, plus the directed dirty-eviction test. Both
backends passed the configured merged functional gates. The first physical
flow is the in-order ORFS `finish` target at the checked-in 10 ns period.
Docker access was denied in the sandbox, so the flow was relaunched with
socket access and the container started. The remaining OOO regression
cases were resumed with the corrected simulator after the original session
handle disappeared.

The final in-order Verilator merge, including the corrected control-flow
run and dirty-eviction test, hit 354/430 RTL line points, 425/496 branch
points, 910/1332 expression points, and 34029/56822 toggle points.

The in-order Nangate45 OpenROAD `finish` flow completed at the checked-in
10 ns clock period. Final extracted timing is 4.5913 ns critical-path delay
and 5.4392 ns worst slack, with 0 setup violations, 0 hold violations, and
0 routed DRCs. The final report still lists 7 max-capacitance violations;
this is recorded for follow-up rather than counted as complete electrical
signoff. The OOO benchmark regression remains in progress.

An ad hoc OOO rerun initially omitted the Z3 solver from `PATH` and then
used a hard-coded stop PC. The runner already supplies Z3 and derives the
stop PC from the reference program; the corrective action is to reuse those
runner-generated arguments for manual reruns. The formal regression itself
continues to pass completed cases.

The pinned ORFS scripts expose `CAP_MARGIN` through `repair_design`.
An in-order retry uses `CAP_MARGIN=20` in a separate work directory,
`asic/work/uvm_inorder_cap_margin`, with the original 10 ns SDC. The final
extracted capacitance, setup, hold, and routing reports will determine
whether the repair succeeded.

The first retry failed elaboration. A direct Slang run identified 15
references to signals declared later in `core.sv`. Retrying with
`SYNTH_SLANG_ARGS=--allow-use-before-declare` completed elaboration and
advanced into technology mapping without changing the RTL.

Matching passing results against the current runner's distinct program
names gives 25/25 in-order and 36/37 default OOO programs. The original
OOO `dram_stream` job completed successfully while the repeat was running.
The remaining default OOO case is `pointer_chase`.

The repeated OOO `dram_stream` run also passed using the corrected build.
The in-order resizer applied `-cap_margin 20` and buffered 193 nets at
placement. This stage uses estimated parasitics, so its repair count does
not establish the final extracted capacitance result.

After global routing, the margin run reported zero max-capacitance
violations and +5.49167 ns worst setup slack. One hold endpoint remained
at -0.000027145 ns on estimated parasitics. Detailed routing and extracted
STA are required before judging whether a hold margin is needed.

macOS reported low disk space. Completed temporary simulator builds were
removed while preserving regression data and active inputs. The in-order
routing session subsequently disappeared and the Docker socket was absent.
No disk write error appeared in the flow logs. Docker Desktop was restarted
and the same OpenROAD command relaunched using the existing work directory.
The restart loaded `5_1_grt.odb` and `5_1_grt.sdc`, confirming that detailed
routing resumed from the completed global routing stage.

OOO `pointer_chase` passed, bringing the default regression to 37/37.
The first OOO OpenROAD attempts failed because Slang could not read
`decoder.sv` and `imm_gen.sv` through the Docker bind mount. A container
read also returned an I/O error. The retry adds a fallback include path
with byte-identical copies verified by `cmp`. Slang then passed elaboration
and entered synthesis at the existing 10 ns constraint.

The completed Verilator merge passed both functional gates. Counting exact
native RTL coverage point types and excluding UVM, testbench and simulator
sources gives the following totals (hit/total). These exact-type counts
supersede the earlier interim in-order summary above.

| Backend | Line | Branch | Expression | Toggle |
| --- | ---: | ---: | ---: | ---: |
| In-order | 335/367 | 424/466 | 909/1314 | 34029/56822 |
| OOO | 492/536 | 783/870 | 1654/2263 | 59142/95414 |

The in-order rerun with `CAP_MARGIN=20` closed extracted Nangate45 setup
and hold at 10 ns. Worst slack was +5.44366 ns for setup and +0.000129285 ns
for hold, with zero TNS, setup violations, hold violations, and max-capacitance
violations. Detailed routing and antenna checks reported zero violations,
and the final netlist passed logic equivalence. Evidence is in
`asic/work/uvm_inorder_cap_margin/logs/nangate45/riscv_core/base/6_report.json`.

The OOO container disconnected with `unexpected EOF` while running the
optional post-CTS backend path report, before the CTS checkpoint was saved.
Docker Desktop was reopened and the flow relaunched with `POST_CTS_TCL=`
to bypass that extra report. The standard timing reports, timing repair,
and 10 ns constraints still apply.

The requested target subsequently changed to 1 GHz. Both CPU SDCs now use
a 1 ns period. New finish runs use `uvm_inorder_1ghz` and `uvm_ooo_1ghz`.
The existing provisional 1 ns maximum input and output delays each consume
an entire target cycle before setup uncertainty and internal cell or wire
delay. Assess interface timing separately from internal critical paths.
Any revised interface budget must be backed by an integration contract or
an interface redesign that is itself timed.

The 100 MHz reference reports identify internal paths that also need work
for 1 GHz, independent of the external timing budget. The in-order routed
register path from `d_addr[1]` to `id_ex_rs1_val[8]` arrives at 3.77 ns.
The OOO clock tree report shows a register path ending at `rob[3][134]`
with a 10.17 ns arrival timestamp. The 1 GHz reports will be used to
identify the dominant logic cones after remapping at the new target.

OpenROAD STA reapplied the 1 ns SDC to the existing routed in-order
database with its extracted SPEF and propagated clock. Baseline setup
slack was -3.5563 ns from `d_waitrequest` to `id_ex_rs1_val[8]`,
-2.7440 ns from `d_addr[1]` to that same register, and -1.8435 ns on
the worst output path, from `rst_n` to `retire_mem_we`. The register path
confirms the deficit persists independently of the external delay budget.
Candidate fixes are to register the data-memory response before operand
capture and isolate retirement output qualification from the reset input.
The new mapped and routed runs are required to measure any improvement.

The in-order response boundary needs a completion bit as well as a data
register. On `d_read || d_write` with `d_waitrequest` low, capture the
response and mark it complete. Keep EX/MEM metadata stable until the
following edge, and suppress the external request while complete so a
store cannot be accepted twice. Drive operand forwarding and advancement
from the saved response. Include byte and halfword loads, a dependent
instruction, a wait-state response, and store counting in verification
of this change. Registering waitrequest alone would leave the data path
and can replay a completed request.

The first 1 GHz in-order floorplan reports -2.98314 ns setup WNS and
-0.0748869 ns hold WNS. Its worst setup path is `d_rdata[26]` to `d_addr[30]`,
which confirms that the direct load bypass reaches a subsequent address
calculation. `REGISTER_DMEM_RESPONSE=1` captures one aligned and extended
response word plus the completion bit. Forwarding and writeback share
the formatted result, so synthesis can drop the writeback formatter.
The response boundary adds one cycle per accepted data-memory request.
The enabled RTL passed Verilator lint.
The registered variant passed four focused Verilator/UVM regressions
with no UVM errors or fatals: `program10`, `load_store_lanes`,
`random_dependencies`, and `uvm_dirty_evictions`.
Mapped standard-cell area increased from 88,003.2 to 88,471.1 µm²
(+0.53%). At floorplan the worst setup path moved to `retire_rd[4]`
through the core to the fetch queue count, with about −1.99 ns slack.
The Questa runner exposes the candidate as `--register-dmem-response`.
For the matching ASIC configuration, pass `REGISTER_DMEM_RESPONSE=1`
to `asic/run.sh` with `asic/config.mk` and a fresh work directory. Both
entry points default to the direct response for baseline comparisons.

The direct-response 1 GHz global placement reports 95,820.9 µm² of
standard-cell area and −2.81852 ns setup WNS. Its first timing-driven
repair added 8,780.4 µm² to the movable area estimate (+9.62%). The
post-resizer report identifies `d_rdata[23]` to the fetch address register
as the worst setup path, and `d_addr[1]` to that register as the worst
register-to-register setup path (−1.93 ns). For the redirect path,
try using the existing ALU branch comparator output for conditional
branches and the arithmetic result for JALR so the redirect can bypass
the general ALU result mux. This candidate adds no pipeline state.
If the path still needs a pipeline boundary, consider registering the
redirect at the cost of an extra recovery cycle. Compare variants at
the same placement stage and with the same SDC.

For the out-of-order core, one area-saving candidate is to evaluate
issue eligibility from the existing registered `iq[].ready*` bits.
Writeback already sets those bits. Deferring issue until they update
would remove the same-cycle writeback tag comparisons from eligibility
and the same-cycle operand bypass from both issue lanes. This can add
one cycle to a dependent issue, so compare dependency-heavy benchmark
cycle counts as well as mapped area and setup slack.

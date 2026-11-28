#!/usr/bin/env python3
"""Build and run retirement-trace UVM tests with Questa and merge UCDBs."""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys


SRC = Path(__file__).resolve().parents[2]
ROOT = SRC.parent
CPU_TEST = ROOT / "test" / "cpu"
UVM_DIR = SRC / "verification" / "uvm"
sys.path.insert(0, str(CPU_TEST))
import rv32  # noqa: E402
import core_cases  # noqa: E402
import ooo_cases  # noqa: E402


def run(args: list[str], cwd: Path, log: Path | None = None) -> str:
    result = subprocess.run(args, cwd=cwd, text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    if log:
        log.parent.mkdir(parents=True, exist_ok=True)
        log.write_text(result.stdout)
    if result.returncode:
        raise RuntimeError(f"command failed ({result.returncode}): {' '.join(args)}\n{result.stdout[-10000:]}")
    return result.stdout


def questa_tool(name: str) -> str:
    found = shutil.which(name)
    if not found:
        raise RuntimeError(f"{name} is not on PATH; install Questa and configure its UVM library first")
    return found


def compile_backend(backend: str, build: Path, args: argparse.Namespace) -> None:
    build.mkdir(parents=True, exist_ok=True)
    if not (build / "work").exists():
        run([questa_tool("vlib"), "work"], build)
    if not (build / "rtl_cov").exists():
        run([questa_tool("vlib"), "rtl_cov"], build)
    run([questa_tool("vmap"), "rtl_cov", "rtl_cov"], build)
    uvm_include = os.environ.get("UVM_HOME")
    if uvm_include:
        uvm_root = Path(uvm_include).resolve()
        uvm_include = str(uvm_root if uvm_root.name == "src" else uvm_root / "src")
    else:
        questa_home = os.environ.get("QUESTA_HOME")
        candidates = [Path(questa_home) / "verilog_src" / "uvm-1.2" / "src"] if questa_home else []
        vlog_path = Path(questa_tool("vlog")).resolve()
        candidates.extend([vlog_path.parent.parent / "verilog_src" / "uvm-1.2" / "src",
                           vlog_path.parent.parent / "verilog_src" / "uvm-1.1d" / "src"])
        uvm_include = str(next((p for p in candidates if p.is_dir()), UVM_DIR))
    include_arg = f"+incdir+{SRC}+{SRC / 'alu'}+{SRC / 'memory'}+{UVM_DIR}+{uvm_include}"
    base_vlog = [questa_tool("vlog"), "-sv", "-mfcu", "-L", args.uvm_library, include_arg]
    interface_pkg = [UVM_DIR / "rv32_observation_if.sv",
                     UVM_DIR / "rv32_alu_if.sv",
                     UVM_DIR / "rv32_uvm_pkg.sv"]
    run(base_vlog + ["-work", "work", *[str(path) for path in interface_pkg]],
        build, build / "uvm_compile.log")

    rtl_vlog = [questa_tool("vlog"), "-sv", "-mfcu", "-cover", "sbceft",
                "-work", "rtl_cov", include_arg]
    rtl_sources = [SRC / ("ooo_core.sv" if backend == "ooo" else "core.sv")]
    if backend == "ooo":
        rtl_vlog.append("+define+UVM_EXTERNAL_DIV")
        rtl_sources.insert(0, SRC / "alu" / "alu.sv")
    run(rtl_vlog + [str(path) for path in rtl_sources], build, build / "rtl_compile.log")

    tb_vlog = [questa_tool("vlog"), "-sv", "-mfcu", "-work", "work",
               "-L", args.uvm_library, "-L", "rtl_cov", include_arg]
    if backend == "ooo":
        tb_vlog.append("+define+UVM_OOO")
    tb_sources = [UVM_DIR / "rv32_retire_assertions.sv", UVM_DIR / "rv32_uvm_tb.sv"]
    run(tb_vlog + [str(path) for path in tb_sources], build, build / "tb_compile.log")


def simulate(backend: str, assembly: Path, build: Path, out: Path,
             args: argparse.Namespace, profile: dict[str, int], profile_name: str,
             run_alu_sweep: bool) -> tuple[Path, Path]:
    machine = backend == "ooo"
    image, trace, stores, _, _, stop_pc, _, _ = rv32.image_files(
        assembly, out / "images" / backend, machine=machine)
    ucdb = out / f"{backend}_{profile_name}_{assembly.stem}.ucdb"
    functional_report = out / f"{backend}_{profile_name}_{assembly.stem}.functional"
    # A failed rerun must never be credited with coverage from an earlier run.
    ucdb.unlink(missing_ok=True)
    functional_report.unlink(missing_ok=True)
    plusargs = [f"+image={image}", f"+trace={trace}", f"+stores={stores}", f"+stop_pc={stop_pc:x}",
                f"+functional_report={functional_report}"]
    if not run_alu_sweep:
        plusargs.append("+skip_alu_sweep")
    do = f"coverage save -onexit {ucdb}; run -all; quit -f"
    sim_cmd = [questa_tool("vsim"), "-c", "-coverage", "-L", args.uvm_library,
               "-L", "rtl_cov",
               "-gROB_ENTRIES=" + str(profile["ROB_ENTRIES"]),
               "-gPHYS_REGS=" + str(profile["PHYS_REGS"]),
               "-gINT_ENTRIES=" + str(profile["INT_ENTRIES"]),
               "-gMUL_ENTRIES=" + str(profile["MUL_ENTRIES"]),
               "-gDIV_ENTRIES=" + str(profile["DIV_ENTRIES"]),
               "-gMEM_ENTRIES=" + str(profile["MEM_ENTRIES"]),
               "-gL1_LATENCY=" + str(profile.get("L1_LATENCY", args.l1_latency)),
               "-gL2_LATENCY=" + str(args.l2_latency),
               "-gDRAM_LATENCY=" + str(args.dram_latency),
               "-gREGISTER_DMEM_RESPONSE=" + str(int(args.register_dmem_response)),
               "-sv_seed", str(args.seed),
               "work.rv32_uvm_tb", f"+UVM_TESTNAME=rv32_core_test", *plusargs,
               "-do", do]
    sim_output = run(sim_cmd, build, out / f"{backend}_{profile_name}_{assembly.stem}.log")
    if (re.search(r"UVM_(?:FATAL|ERROR)\s+.*?@\s*\d", sim_output)
            or re.search(r"(?m)^\s*(?:#\s*)?UVM_(?:FATAL|ERROR)\s*:\s*[1-9]\d*", sim_output)
            or re.search(r"(?m)^\s*(?:#\s*)?\*\*\s*(?:Error|Fatal):", sim_output)):
        raise RuntimeError(f"Simulation reported an error in {backend}/{assembly.stem}")
    if "RV32 UVM core and ALU checks completed" not in sim_output:
        raise RuntimeError(f"UVM did not report completion for {backend}/{assembly.stem}")
    if not ucdb.is_file() or ucdb.stat().st_size == 0:
        raise RuntimeError(f"Questa did not produce coverage database: {ucdb}")
    if not functional_report.is_file():
        raise RuntimeError(f"UVM did not produce functional coverage counters: {functional_report}")
    return ucdb, functional_report


def regression_programs(backend: str, out: Path, selected: list[Path] | None) -> list[Path]:
    if selected:
        return selected
    programs = (sorted((ROOT / "assembly_files").glob("*.s")) +
                sorted((CPU_TEST / "benchmarks").glob("*.s")))
    if backend == "inorder":
        cases = list(core_cases.cases())
    else:
        shared = list(core_cases.cases())
        cases = [(name, source) for name, source in shared if name != "illegal"]
        cases.append(("illegal_with_handler", ooo_cases.with_trap_handler(
            next(source for name, source in shared if name == "illegal"))))
        cases.extend(ooo_cases.cases())
        # The first pass warms the instruction cache and one data line.
        # The second pass misses in the data cache with a warm instruction
        # stream, so independent younger writes can fill the ROB or free list.
        cases.append(("uvm_ooo_rob_pressure", "\n".join([
            "lui x20,0x80", "addi x21,x0,2", "loop: lw x22,0(x20)",
            *["addi x23,x0,1"] * 48,
            "addi x20,x20,256", "addi x21,x21,-1", "bne x21,x0,loop",
            "done: jal x0,done",
        ])))
    # Reserved funct7 for each RV32I register operation, reserved SRLI/SRAI
    # funct7, and both reserved branch funct3 values.
    illegal = [f".word {0x042080b3 | (funct3 << 12):#010x}" for funct3 in range(8)]
    illegal += [".word 0x0410d093", ".word 0x00002463", ".word 0x00003463"]
    if backend == "ooo":
        illegal.append(".word 0x00004073")  # Reserved SYSTEM funct3.
    illegal += ["addi x1,x0,17", "done: jal x0,done"]
    source = "\n".join(illegal) + "\n"
    if backend == "ooo":
        source = ooo_cases.with_trap_handler(source)
    cases.append(("uvm_reserved_encodings", source))

    # Five instruction lines, each 16 KiB apart, fill and evict the same
    # set of the four-way L1I. Non-MRU instruction and data hits exercise
    # rank updates, including the delayed hit paths in the slow L1 profile.
    cache = ["lui x20,0x80", "lui x21,0x4", "add x22,x20,x21",
             "addi x1,x0,-1", "sw x1,0(x20)", "sw x1,0(x22)",
             "lw x2,0(x20)", "lw x3,0(x22)", "sb x0,1(x20)",
             "lw x4,0(x20)", "jal x0,line1"]
    for line in range(1, 5):
        cache.extend(["nop"] * (line * (16 * 1024 // 4) - len(cache)))
        cache += [f"line{line}: addi x5,x5,1", "addi x6,x5,1"]
        if line == 2:
            cache += ["bne x7,x0,after_revisit", "addi x7,x0,1", "jal x0,line1",
                      "after_revisit: jal x0,line3"]
        else:
            target = "done" if line == 4 else f"line{line + 1}"
            cache.append(f"jal x0,{target}")
    cache.append("done: jal x0,done")
    cases.append(("uvm_cache_way_conflicts", "\n".join(cache)))

    # Same L1D and L2 set, distinct tags. Dirty lines must be written back
    # once the accesses exceed the four ways in the default hierarchy.
    cases.append(("uvm_dirty_evictions", "\n".join([
        "lui x20,0x80", "lui x21,0x10", "addi x22,x0,6",
        "loop: sw x22,0(x20)", "add x20,x20,x21",
        "addi x22,x22,-1", "bne x22,x0,loop",
        "lui x20,0x80", "lw x23,0(x20)", "done: jal x0,done",
    ])))
    generated_dir = out / "generated" / backend
    generated_dir.mkdir(parents=True, exist_ok=True)
    for name, source in cases:
        case_path = generated_dir / f"{name}.s"
        case_path.write_text(source)
        programs.append(case_path)
    return programs


def merge_functional_coverage(backend: str, reports: list[Path], out: Path,
                              close_core: bool) -> dict[str, int]:
    merged: dict[str, int] = {}
    for report in reports:
        if not report.is_file():
            raise RuntimeError(f"missing functional coverage counters: {report}")
        for line in report.read_text().splitlines():
            key, value = line.split("=", 1)
            merged[key] = merged.get(key, 0) | int(value, 16)
    (out / f"{backend}_functional_coverage.json").write_text(
        json.dumps({key: f"0x{value:x}" for key, value in sorted(merged.items())}, indent=2) + "\n")

    alu_bins = (1 << 25) - 1
    lhs_bins = (1 << 175) - 1
    source_bins = (1 << 75) - 1
    required = {
        "alu_ops": alu_bins,
        "alu_lhs_cross": lhs_bins,
        "alu_rhs_cross": lhs_bins,
        "alu_source_cross": source_bins,
    }
    if close_core:
        required.update({
            "retire_alu_ops": alu_bins,
            "retire_backends": 1 if backend == "inorder" else 2,
        })
        if backend == "inorder":
            required["retire_opcodes"] = (1 << 9) - 1
        else:
            required["retire_opcodes"] = (1 << 10) - 1
            required["ooo_events"] = (1 << 14) - 1
            required["ooo_units"] = (1 << 4) - 1
            required["ooo_occupancy"] = (1 << 5) - 1
            required["ooo_issue_unit"] = (1 << 8) - 1
    missing = {key: expected & ~merged.get(key, 0) for key, expected in required.items()
               if (merged.get(key, 0) & expected) != expected}
    if missing:
        detail = ", ".join(f"{key}=0x{mask:x}" for key, mask in missing.items())
        raise RuntimeError(f"{backend} functional coverage closure failed; uncovered bins: {detail}")
    return merged


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--backend", choices=("inorder", "ooo", "both"), default="both")
    parser.add_argument("--register-dmem-response", action="store_true",
                        help="enable the registered data response on the in-order core")
    parser.add_argument("--program", type=Path, action="append",
                        help="assembly program; repeat to run a coverage suite")
    parser.add_argument("--output", type=Path, default=UVM_DIR / "build")
    parser.add_argument("--uvm-library", default=os.environ.get("QUESTA_UVM_LIBRARY", "uvm-1.2"))
    parser.add_argument("--rob-entries", type=int, default=32)
    parser.add_argument("--phys-regs", type=int, default=64)
    parser.add_argument("--int-entries", type=int, default=8)
    parser.add_argument("--mul-entries", type=int, default=4)
    parser.add_argument("--div-entries", type=int, default=2)
    parser.add_argument("--mem-entries", type=int, default=4)
    parser.add_argument("--l1-latency", type=int, default=1)
    parser.add_argument("--l2-latency", type=int, default=5)
    parser.add_argument("--dram-latency", type=int, default=80)
    parser.add_argument("--seed", type=int, default=1,
                        help="Questa SystemVerilog random seed for constrained-random ALU requests")
    args = parser.parse_args()

    selected = [p.resolve() for p in args.program] if args.program else None
    if selected is None and not list((ROOT / "assembly_files").glob("*.s")):
        parser.error("no assembly files found; provide --program")
    missing = [p for p in (selected or []) if not p.is_file()]
    if missing:
        parser.error("missing program(s): " + ", ".join(str(p) for p in missing))

    backends = ("inorder", "ooo") if args.backend == "both" else (args.backend,)
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    all_ucdb: list[Path] = []
    for backend in backends:
        build = out / "compile" / backend
        compile_backend(backend, build, args)
        programs = regression_programs(backend, out, selected)
        default_profile = {
            "ROB_ENTRIES": args.rob_entries, "PHYS_REGS": args.phys_regs,
            "INT_ENTRIES": args.int_entries, "MUL_ENTRIES": args.mul_entries,
            "DIV_ENTRIES": args.div_entries, "MEM_ENTRIES": args.mem_entries,
        }
        profiles = [("default", default_profile, programs)]
        if selected is None and args.l1_latency == 1:
            slow_l1 = {**default_profile, "L1_LATENCY": 3}
            profiles.append(("slow_l1", slow_l1, [
                p for p in programs if p.stem == "uvm_cache_way_conflicts"]))
        if backend == "ooo" and selected is None:
            stress_profile = {"ROB_ENTRIES": 16, "PHYS_REGS": 40,
                              "INT_ENTRIES": 4, "MUL_ENTRIES": 2,
                              "DIV_ENTRIES": 1, "MEM_ENTRIES": 2}
            profiles.append(("stress", stress_profile, programs))
        run_ucdbs: list[Path] = []
        functional_files: list[Path] = []
        for profile_name, profile, profile_programs in profiles:
            for program in profile_programs:
                ucdb, functional = simulate(backend, program, build, out, args,
                                            profile, profile_name, run_alu_sweep=not run_ucdbs)
                run_ucdbs.append(ucdb)
                functional_files.append(functional)
        merged = out / f"{backend}_merged.ucdb"
        run([questa_tool("vcover"), "merge", "-out", str(merged),
             *[str(path) for path in run_ucdbs]], out)
        run([questa_tool("vcover"), "report", "-details", "-output",
             str(out / f"{backend}_coverage.txt"), str(merged)], out)
        merge_functional_coverage(backend, functional_files, out, close_core=selected is None)
        all_ucdb.append(merged)

    combined = out / "combined_coverage.ucdb"
    run([questa_tool("vcover"), "merge", "-out", str(combined),
         *[str(path) for path in all_ucdb]], out)
    run([questa_tool("vcover"), "report", "-details", "-output",
         str(out / "combined_coverage.txt"), str(combined)], out)
    print(f"Merged Questa coverage: {out / 'combined_coverage.txt'}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except RuntimeError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        raise SystemExit(1)

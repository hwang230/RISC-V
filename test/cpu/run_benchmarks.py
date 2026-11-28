#!/usr/bin/env python3
"""Run matched general-behavior IPC workloads on three core variants."""
import argparse
import csv
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from benchmark_manifest import ANCHOR_PROGRAMS, WORKLOADS
from rv32 import assemble, reference

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
BENCH_DIR = HERE / "benchmarks"


def run(command, log_path, cwd=ROOT):
    log_path.parent.mkdir(parents=True, exist_ok=True)
    tail = []
    with log_path.open("w") as log:
        process = subprocess.Popen([str(arg) for arg in command], cwd=cwd, text=True,
                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                   bufsize=1)
        assert process.stdout is not None
        for line in process.stdout:
            log.write(line)
            log.flush()
            print(line, end="", flush=True)
            tail.append(line)
            if len(tail) > 200:
                tail.pop(0)
        return_code = process.wait()
    if return_code:
        raise RuntimeError(f"command failed ({return_code}); see {log_path}\n"+
                           "".join(tail)[-12000:])


def program_paths():
    benchmarks = sorted(BENCH_DIR.glob("*.s"))
    anchors = [ROOT / "assembly_files" / f"{name}.s" for name in ANCHOR_PROGRAMS]
    paths = anchors + benchmarks
    if len(paths) != len(WORKLOADS):
        raise RuntimeError(f"manifest lists {len(WORKLOADS)} workloads but found {len(paths)} sources")
    missing = [path for path in paths if path.stem not in WORKLOADS]
    if missing:
        raise RuntimeError("benchmark sources missing manifest entries: " +
                           ", ".join(path.stem for path in missing))
    for path in paths:
        words, labels = assemble(path.read_text())
        if "measure_start" not in labels or "measure_end" not in labels:
            raise RuntimeError(f"{path.name} needs measure_start and measure_end labels")
        trace, _, _, _ = reference(words, labels.get("done", len(words) * 4), machine=True)
        if len(trace) > 100000:
            raise RuntimeError(f"{path.name} has {len(trace)} instructions; limit is 100000")
    return paths


def category_for(instruction):
    opcode = instruction & 0x7f
    funct7 = instruction >> 25
    if opcode == 0x63:
        return "branch"
    if opcode in (0x6f, 0x67):
        return "jump"
    if opcode == 0x03:
        return "load"
    if opcode == 0x23:
        return "store"
    if opcode == 0x0b or (opcode == 0x33 and funct7 == 1):
        return "multiply_divide_mac"
    if opcode in (0x13, 0x33, 0x17, 0x37):
        return "integer_alu"
    if opcode == 0x73 or opcode == 0x0f:
        return "system_fence"
    return "other"


def workload_mix(path):
    words, labels = assemble(path.read_text())
    trace, _, _, _ = reference(words, labels.get("done", len(words) * 4), machine=True)
    start_pc, end_pc = labels["measure_start"], labels["measure_end"]
    active = False
    counts = {name: 0 for name in ("integer_alu", "multiply_divide_mac", "branch",
                                    "jump", "load", "store", "system_fence", "other")}
    for event in trace:
        pc, instruction = event[0], event[3]
        if pc == end_pc:
            break
        if pc == start_pc:
            active = True
        if active:
            counts[category_for(instruction)] += 1
    count = sum(counts.values())
    if count == 0:
        raise RuntimeError(f"empty measurement window in {path.name}")
    return counts, count


def invoke_backend(run_root, backend, args, scalar_baseline=False, script_path=None,
                   cwd=ROOT, workloads=None):
    script_path = script_path or (HERE / "run_core.py")
    command = [sys.executable, script_path, "--backend", backend,
               "--suite", "benchmarks", "--build-root", run_root,
               "--max-cycles", str(args.max_cycles),
               "--l1-size", str(args.l1_size), "--l2-size", str(args.l2_size),
               "--l1-ways", str(args.l1_ways), "--l2-ways", str(args.l2_ways),
               "--l1-latency", str(args.l1_latency), "--l2-latency", str(args.l2_latency),
               "--dram-latency", str(args.dram_latency)]
    if scalar_baseline:
        command.append("--ooo-scalar-baseline")
    for workload in (workloads or []):
        command += ["--benchmark-workload", workload]
    run(command, Path(run_root) / f"{backend}.log", cwd=cwd)


def install_baseline_overlay(worktree):
    """Put only the new runner/scoreboard/benchmark sources in the temporary worktree."""
    target_cpu = worktree / "test" / "cpu"
    target_assembly = worktree / "assembly_files"
    target_assembly.mkdir(parents=True, exist_ok=True)
    # assembly_files/ is intentionally ignored by git in this checkout, so the
    # three existing anchor programs are user-local inputs rather than files
    # present in the scalar baseline commit. Copy the exact same sources into
    # the detached worktree for a matched run.
    for name in ANCHOR_PROGRAMS:
        shutil.copy2(ROOT / "assembly_files" / f"{name}.s",
                     target_assembly / f"{name}.s")
    shutil.copy2(HERE / "run_core.py", target_cpu / "run_core.py")
    shutil.copy2(HERE / "tb_core_program.sv", target_cpu / "tb_core_program.sv")
    shutil.copy2(HERE / "benchmark_manifest.py", target_cpu / "benchmark_manifest.py")
    shutil.rmtree(target_cpu / "benchmarks", ignore_errors=True)
    shutil.copytree(BENCH_DIR, target_cpu / "benchmarks")
    return target_cpu / "run_core.py"


def load_metrics(run_root, backend, paths):
    backend_dir = Path(run_root) / backend
    rows = {}
    for path in paths:
        metrics_path = backend_dir / f"real_{path.stem}.metrics.json"
        if not metrics_path.is_file():
            raise RuntimeError(f"missing metrics file {metrics_path}")
        metrics = json.loads(metrics_path.read_text())
        mix, mix_count = workload_mix(path)
        measured_retired = metrics.get("benchmark_retired", metrics.get("bench_retired"))
        measured_cycles = metrics.get("benchmark_cycles", metrics.get("bench_cycles"))
        measured_ipc = metrics.get("benchmark_ipc", metrics.get("bench_ipc"))
        if measured_retired is None or measured_cycles is None or measured_ipc is None:
            raise RuntimeError(f"{metrics_path} is missing measured-window counters")
        if measured_retired != mix_count:
            raise RuntimeError(f"{path.stem}: retirement window {measured_retired} does not match "
                               f"reference window {mix_count}")
        rows[path.stem] = {
            **WORKLOADS[path.stem],
            "cycles": measured_cycles,
            "retired": measured_retired,
            "ipc": measured_ipc,
            "instruction_mix": mix,
            "i_wait": metrics.get("benchmark_i_wait", 0),
            "d_wait": metrics.get("benchmark_d_wait", 0),
            "branches": mix.get("branch", 0),
            "branch_mispredictions": metrics.get("benchmark_branch_mispredictions", 0),
            "dispatch_two_wide_cycles": metrics.get("benchmark_dispatch_two_wide_cycles", 0),
            "issue_two_wide_cycles": metrics.get("benchmark_issue_two_wide_cycles", 0),
            "retire_two_wide_cycles": metrics.get("benchmark_retire_two_wide_cycles", 0),
        }
    return rows


def summarize(out_dir, paths, inorder, scalar_ooo, superscalar_ooo):
    rows = []
    per_core_ipc = {"inorder": [], "scalar_ooo": [], "superscalar_ooo": []}
    per_core_speedups = {"scalar_ooo_vs_inorder": [], "superscalar_ooo_vs_inorder": [],
                         "superscalar_ooo_vs_scalar": []}
    for path in paths:
        name = path.stem
        i, s, u = inorder[name], scalar_ooo[name], superscalar_ooo[name]
        for core, value in (("inorder", i["ipc"]), ("scalar_ooo", s["ipc"]),
                            ("superscalar_ooo", u["ipc"])):
            per_core_ipc[core].append(value)
        per_core_speedups["scalar_ooo_vs_inorder"].append(s["ipc"] / i["ipc"])
        per_core_speedups["superscalar_ooo_vs_inorder"].append(u["ipc"] / i["ipc"])
        per_core_speedups["superscalar_ooo_vs_scalar"].append(u["ipc"] / s["ipc"])
        mix = i["instruction_mix"]
        rows.append({
            "workload": name,
            "category": i["category"],
            "working_set_bytes": i["working_set_bytes"],
            "measured_instructions": i["retired"],
            "instruction_mix": json.dumps(mix, sort_keys=True, separators=(",", ":")),
            "inorder_cycles": i["cycles"], "inorder_ipc": i["ipc"],
            "scalar_ooo_cycles": s["cycles"], "scalar_ooo_ipc": s["ipc"],
            "superscalar_ooo_cycles": u["cycles"], "superscalar_ooo_ipc": u["ipc"],
            "scalar_ooo_speedup_vs_inorder": s["ipc"] / i["ipc"],
            "superscalar_speedup_vs_inorder": u["ipc"] / i["ipc"],
            "superscalar_speedup_vs_scalar": u["ipc"] / s["ipc"],
            "inorder_branches": i["branches"],
            "inorder_branch_mispredictions": i["branch_mispredictions"],
            "inorder_i_wait": i["i_wait"], "inorder_d_wait": i["d_wait"],
            "scalar_ooo_branch_mispredictions": s["branch_mispredictions"],
            "scalar_ooo_i_wait": s["i_wait"], "scalar_ooo_d_wait": s["d_wait"],
            "superscalar_branches": u["branches"],
            "superscalar_branch_mispredictions": u["branch_mispredictions"],
            "superscalar_i_wait": u["i_wait"], "superscalar_d_wait": u["d_wait"],
            "dispatch_two_wide_cycles": u["dispatch_two_wide_cycles"],
            "issue_two_wide_cycles": u["issue_two_wide_cycles"],
            "retire_two_wide_cycles": u["retire_two_wide_cycles"],
        })
    csv_path = out_dir / "benchmark_comparison.csv"
    csv_path.parent.mkdir(parents=True, exist_ok=True)
    with csv_path.open("w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)
    summary = {
        "workloads": [path.stem for path in paths],
        "workload_count": len(paths),
        "aggregation": "arithmetic mean of per-workload IPC; every workload has equal weight",
        "equal_weight_mean_ipc": {key: sum(values) / len(values)
                                  for key, values in per_core_ipc.items()},
        "equal_weight_mean_speedup": {key: sum(values) / len(values)
                                      for key, values in per_core_speedups.items()},
        "per_workload_csv": str(csv_path),
    }
    (out_dir / "benchmark_summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    return summary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build-root", type=Path, default=HERE / "build" / "benchmarks")
    parser.add_argument("--baseline-branch", default="codex/ooo-design")
    parser.add_argument("--workload", action="append", choices=sorted(WORKLOADS),
                        help="run only this workload (repeat to select several; default: all)")
    parser.add_argument("--max-cycles", type=int, default=8_000_000)
    parser.add_argument("--l1-size", type=int, default=64 * 1024)
    parser.add_argument("--l2-size", type=int, default=256 * 1024)
    parser.add_argument("--l1-ways", type=int, default=4)
    parser.add_argument("--l2-ways", type=int, default=4)
    parser.add_argument("--l1-latency", type=int, default=1)
    parser.add_argument("--l2-latency", type=int, default=5)
    parser.add_argument("--dram-latency", type=int, default=80)
    args = parser.parse_args()
    out_dir = args.build_root.resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    paths = program_paths()
    if args.workload:
        selected = set(args.workload)
        paths = [path for path in paths if path.stem in selected]
        if {path.stem for path in paths} != selected:
            raise RuntimeError("one or more requested workloads have no source file")

    # Run current in-order and superscalar designs using their shared, committed
    # test harness. Every run uses the same source images and memory geometry.
    selected_workloads = [path.stem for path in paths]
    invoke_backend(out_dir / "current", "inorder", args, workloads=selected_workloads)
    invoke_backend(out_dir / "current", "ooo", args, workloads=selected_workloads)

    # The scalar baseline is a detached temporary worktree. Overlay only the
    # benchmark runner, its compatibility scoreboard and the workload sources.
    with tempfile.TemporaryDirectory(prefix="riscv-bench-ooo-") as parent_text:
        parent = Path(parent_text)
        worktree = parent / "scalar-ooo"
        run(["git", "worktree", "add", "--detach", worktree, args.baseline_branch],
            out_dir / "scalar_worktree_add.log")
        try:
            baseline_runner = install_baseline_overlay(worktree)
            invoke_backend(out_dir / "scalar", "ooo", args, scalar_baseline=True,
                           script_path=baseline_runner, cwd=worktree,
                           workloads=selected_workloads)
        finally:
            subprocess.run(["git", "worktree", "remove", "--force", str(worktree)],
                           cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           text=True)

    inorder = load_metrics(out_dir / "current", "inorder", paths)
    superscalar = load_metrics(out_dir / "current", "ooo", paths)
    scalar = load_metrics(out_dir / "scalar", "ooo", paths)
    summary = summarize(out_dir, paths, inorder, scalar, superscalar)
    print("Equal-weight mean IPC:")
    for core, ipc in summary["equal_weight_mean_ipc"].items():
        print(f"  {core}: {ipc:.6f}")
    print(f"Per-workload comparison: {out_dir / 'benchmark_comparison.csv'}")
    print(f"Summary: {out_dir / 'benchmark_summary.json'}")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError, FileNotFoundError) as error:
        print("FAIL:", error, file=sys.stderr)
        sys.exit(1)

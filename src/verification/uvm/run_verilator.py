#!/usr/bin/env python3
"""Run a Verilated UVM executable on the shared reference-trace suite."""
from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import subprocess

from run_questa import merge_functional_coverage, regression_programs, rv32


def simulate(executable: Path, program: Path, directory: Path, backend: str,
             seed: int, alu_sweep: bool) -> Path:
    directory.mkdir(exist_ok=True)
    image, trace, stores, _, _, stop, _, _ = rv32.image_files(
        program, directory, machine=backend == "ooo")
    code = directory / "coverage.dat"
    functional = directory / "coverage.functional"
    code.unlink(missing_ok=True)
    functional.unlink(missing_ok=True)
    command = [str(executable), f"+image={image}", f"+trace={trace}", f"+stores={stores}",
               f"+stop_pc={stop:x}", f"+functional_report={functional}",
               f"+verilator+coverage+file+{code}", f"+verilator+seed+{seed}"]
    if not alu_sweep:
        command.append("+skip_alu_sweep")
    log = directory / "run.log"
    with log.open("w") as stream:
        result = subprocess.run(command, cwd=directory, stdout=stream, stderr=subprocess.STDOUT)
    output = log.read_text()
    if (result.returncode or "RV32 UVM core and ALU checks completed" not in output
            or re.search(r"(?m)^UVM_(?:ERROR|FATAL)\s*:\s*[1-9]\d*", output)
            or re.search(r"(?m)^UVM_(?:ERROR|FATAL)\s+.*?@\s*\d", output)
            or not code.is_file() or not functional.is_file()):
        raise RuntimeError(f"{backend}/{program.stem} failed. See {log}")
    print(f"PASS {backend}/{program.stem}", flush=True)
    return code


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--backend", choices=("inorder", "ooo"), required=True)
    parser.add_argument("--executable", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--case", action="append", help="program stem from the shared suite")
    parser.add_argument("--skip-alu-sweep", action="store_true")
    parser.add_argument("--jobs", type=int, default=1)
    parser.add_argument("--seed", type=int, default=1)
    args = parser.parse_args()
    if args.jobs < 1 or args.seed < 1:
        parser.error("--jobs and --seed must be positive")
    executable = args.executable.resolve()
    if not executable.is_file():
        parser.error(f"missing simulator {executable}")

    out = args.output.resolve()
    programs = regression_programs(args.backend, out, None)
    if args.case:
        selected = set(args.case)
        programs = [program for program in programs if program.stem in selected]
        missing = selected - {program.stem for program in programs}
        if missing:
            parser.error(f"unknown program stems: {', '.join(sorted(missing))}")

    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        runs = [pool.submit(simulate, executable, program, out / program.stem, args.backend,
                            args.seed, index == 0 and not args.skip_alu_sweep)
                for index, program in enumerate(programs)]
        databases = [run.result() for run in runs]
    merged = out / "merged.dat"
    subprocess.run(["verilator_coverage", "--write", str(merged), *map(str, databases)], check=True)
    if not args.skip_alu_sweep:
        # OOO functional closure also includes the separate tight-capacity build.
        merge_functional_coverage(args.backend, [p.with_suffix(".functional") for p in databases],
                                  out, close_core=args.backend == "inorder" and not args.case)
    print(f"Merged Verilator coverage written to {merged}")


if __name__ == "__main__":
    main()

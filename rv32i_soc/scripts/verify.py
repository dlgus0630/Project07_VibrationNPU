#!/usr/bin/env python3
"""Run the RV32I verification gate with Vivado XSim, independently of V1."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build" / "m1"
MARKER = BUILD / "pass.json"
ISA = ROOT / "verification" / "isa"
sys.path.insert(0, str(ISA))

from golden_model import Machine
from programs import WORDS, suite

PACKAGE = "rtl/cpu/rv32_pkg.sv"
UNITS = {
    "alu": "rtl/cpu/rv32_alu.sv",
    "immediate": "rtl/cpu/rv32_immediate.sv",
    "decoder": "rtl/cpu/rv32_decoder.sv",
    "regfile": "rtl/cpu/rv32_regfile.sv",
    "lsu": "rtl/cpu/rv32_lsu.sv",
    "sync_bram": "rtl/memory/rv32_sync_bram.sv",
}
CORE = "rtl/cpu/rv32_reference_core.sv"
UNIT_BENCHES = [f"verification/unit/tb_{unit}.sv" for unit in UNITS]
CORE_BENCH = "verification/isa/tb_reference_core.sv"
INPUTS = (
    PACKAGE, *UNITS.values(), CORE, *UNIT_BENCHES, CORE_BENCH,
    "verification/isa/golden_model.py", "verification/isa/programs.py", "scripts/verify.py",
)
RV32I_INSTRUCTIONS = set("""
ADD SUB SLL SLT SLTU XOR SRL SRA OR AND
ADDI SLLI SLTI SLTIU XORI SRLI SRAI ORI ANDI
LUI AUIPC JAL JALR BEQ BNE BLT BGE BLTU BGEU
LB LH LW LBU LHU SB SH SW FENCE ECALL EBREAK
""".split())
BRANCHES = "BEQ BNE BLT BGE BLTU BGEU".split()


def fingerprint():
    files = {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest() for name in INPUTS}
    digest = hashlib.sha256(json.dumps(files, sort_keys=True).encode()).hexdigest()
    return digest, files


def run_tool(workdir, log_name, name, *args):
    vivado_bin = os.environ.get("VIVADO_BIN")
    executable = str(Path(vivado_bin).resolve() / name) if vivado_bin else name
    result = subprocess.run(
        [executable, *map(str, args)], cwd=workdir, text=True,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180,
    )
    log = workdir / log_name
    log.write_text(result.stdout, encoding="utf-8")
    if result.returncode or re.search(r"^\s*(ERROR:|Error:|Fatal:|FATAL:)", result.stdout, re.M):
        raise RuntimeError(f"{name} failed. See {log}\n{result.stdout[-2400:]}")
    return result.stdout


def simulate(workdir, snapshot, case):
    output = run_tool(workdir, f"{case}.log", "xsim", snapshot, "-runall", "-onerror", "quit")
    if f"PASS {snapshot}" not in output:
        raise RuntimeError(f"{case} did not reach the PASS marker. See {workdir / (case + '.log')}")
    return output


def compare(workdir, case, program, coverage):
    machine = Machine(program, WORDS)
    expected = machine.run()
    coverage.update(machine.coverage)
    (workdir / "program.mem").write_text(
        "".join(f"{word:08x}\n" for word in program + [0] * (WORDS - len(program))),
        encoding="ascii",
    )
    output = simulate(workdir, "tb_reference_core", case)
    actual = [
        tuple(int(token, 16) for token in line.split()[1:])
        for line in output.splitlines() if line.startswith("TRACE ")
    ]
    if len(actual) != len(expected):
        raise AssertionError(f"{case}: expected {len(expected)} trace events, got {len(actual)}")
    for index, (rtl, reference) in enumerate(zip(actual, expected)):
        if rtl != reference.values():
            raise AssertionError(f"{case} event {index}: expected {reference}, got {rtl}")

    counts = re.search(r"^BUS (\d+) (\d+) (\d+) (\d+) (\d+)$", output, re.M)
    if not counts:
        raise AssertionError(f"{case}: missing transaction counts")
    fetches, data_accesses, stores, request_waits, response_waits = map(int, counts.groups())
    memory = [
        event for event in expected
        if event.instruction & 0x7F in (0x03, 0x23) and (not event.trap or event.cause in (5, 7))
    ]
    expected_stores = sum(event.instruction & 0x7F == 0x23 for event in memory)
    if (fetches, data_accesses, stores) != (len(expected), len(memory), expected_stores):
        raise AssertionError(f"{case}: unexpected bus handshakes {counts.groups()}")
    return {
        "trace_events": len(actual), "retired": len(actual) - 1, "cause": expected[-1].cause,
        "fetches": fetches, "data_accesses": data_accesses, "stores": stores,
        "request_wait_cycles": request_waits, "response_wait_cycles": response_waits,
    }


def run():
    BUILD.mkdir(parents=True, exist_ok=True)
    MARKER.unlink(missing_ok=True)
    initial, files = fingerprint()
    workdir = Path(tempfile.mkdtemp(prefix="run_", dir=BUILD))
    print(f"XSim work directory: {workdir}", flush=True)
    run_tool(workdir, "compile_units.log", "xvlog", "-sv",
             *(ROOT / file for file in (PACKAGE, *UNITS.values(), *UNIT_BENCHES)))
    unit_pass = []
    for unit in UNITS:
        snapshot = f"tb_{unit}"
        run_tool(workdir, f"{snapshot}.elab.log", "xelab", snapshot, "-s", snapshot)
        simulate(workdir, snapshot, snapshot)
        unit_pass.append(unit)
        print(f"PASS unit {unit}", flush=True)

    run_tool(workdir, "compile_core.log", "xvlog", "-sv", ROOT / CORE, ROOT / CORE_BENCH)
    run_tool(workdir, "elaborate_core.log", "xelab", "tb_reference_core", "-s", "tb_reference_core")
    coverage = set()
    results = {}
    for case, program in suite().items():
        results[case] = compare(workdir, case, program, coverage)
        print(f"PASS ISA {case} ({results[case]['trace_events']} trace events)", flush=True)

    required = RV32I_INSTRUCTIONS | {
        f"{name}:{outcome}" for name in BRANCHES for outcome in ("taken", "not-taken")
    }
    if required - coverage:
        raise AssertionError(f"Missing exercised operations: {sorted(required - coverage)}")
    if not all(results["directed"][metric] for metric in ("request_wait_cycles", "response_wait_cycles")):
        raise AssertionError("Directed program did not exercise both wait paths")
    if fingerprint()[0] != initial:
        raise RuntimeError("Verification sources changed while tests ran")
    report = {
        "status": "PASS", "suite": "m1", "source_digest": initial, "input_sha256": files,
        "unit_tests": unit_pass, "isa_cases": results,
        "architectural_instruction_bins": sorted(RV32I_INSTRUCTIONS & coverage),
        "branch_outcomes": sorted(bin_name for bin_name in coverage if ":" in bin_name),
        "workdir": str(workdir),
    }
    for path in (workdir / "validation.json", MARKER):
        temporary = path.with_suffix(".tmp")
        temporary.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        temporary.replace(path)
    print(f"PASS gate M1: {len(unit_pass)} unit tests, {len(results)} architectural programs. {MARKER}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("run", "check"))
    args = parser.parse_args()
    if args.action == "run":
        run()
    else:
        if not MARKER.is_file():
            raise RuntimeError(f"No verification marker. Run {Path(__file__).name} run.")
        report = json.loads(MARKER.read_text())
        if report.get("status") != "PASS" or report.get("source_digest") != fingerprint()[0]:
            raise RuntimeError("RV32I gate is stale. Rerun verification on the current sources.")
        print(f"PASS current M1 gate: {MARKER}")


if __name__ == "__main__":
    try:
        main()
    except (AssertionError, OSError, RuntimeError, subprocess.TimeoutExpired, ValueError) as error:
        sys.exit(f"FAIL: {error}")

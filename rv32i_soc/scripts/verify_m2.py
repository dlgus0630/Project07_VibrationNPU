#!/usr/bin/env python3
"""Pipeline regression and independently versioned M2 gate."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile

from verify import ISA, PACKAGE, ROOT, UNITS, run_tool, simulate

sys.path.insert(0, str(ISA))
from golden_model import MASK32, Machine, signed

sys.path.insert(0, str(ROOT / "verification/pipeline"))
from programs_m2 import WORDS, cases

BUILD = ROOT / "build/m2"
MARKER = BUILD / "pass.json"
PIPELINE = {
    "forwarding": "rtl/pipeline/rv32_forwarding.sv",
    "fetch": "rtl/pipeline/rv32_fetch.sv",
    "execute": "rtl/pipeline/rv32_execute.sv",
}
CORE = "rtl/pipeline/rv32_pipeline_core.sv"
TB = "verification/pipeline/tb_pipeline.sv"
UNIT_BENCHES = [f"verification/unit/tb_{unit}.sv" for unit in PIPELINE]
UVM_SOURCES = [
    f"verification/uvm/{module}.sv"
    for module in ("native_mem_if", "native_mem_agent_pkg", "bram_uvm_test_pkg", "tb_native_mem")
]
INPUTS = (
    PACKAGE, *UNITS.values(), *PIPELINE.values(), CORE, TB, *UNIT_BENCHES, *UVM_SOURCES,
    "verification/isa/golden_model.py", "verification/isa/programs.py",
    "verification/pipeline/programs_m2.py", "scripts/verify.py", "scripts/verify_m2.py",
)
PROFILES = ("native", "data_wait", "if_and_data_wait", "reset_during_load")
HAZARDS = (
    "ex_mem_forward", "mem_wb_forward", "load_use_bubble", "redirect",
    "discarded_fetch_response", "branch_held_by_memory", "mem_fault_beats_redirect",
)


def fingerprint():
    manifest = {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest() for name in INPUTS}
    digest = hashlib.sha256(json.dumps(manifest, sort_keys=True).encode()).hexdigest()
    return digest, manifest


class TraceModel(Machine):
    """Expose the architectural model's byte accesses at the native port boundary."""

    def __init__(self, program):
        super().__init__(program, WORDS)
        self.transactions = []

    def step(self):
        # Capture pre-instruction operands, even for a trapped bus access.
        word = self.program[self.pc // 4] if self.pc % 4 == 0 and self.pc // 4 < len(self.program) else 0
        base = self.registers[(word >> 15) & 31]
        operand = self.registers[(word >> 20) & 31]
        event = super().step()
        is_store = word & 0x7F == 0x23
        if (word & 0x7F) not in (0x03, 0x23) or (event.trap and event.cause not in (5, 7)):
            return event
        if is_store:
            displacement = ((word >> 25) << 5) | ((word >> 7) & 31)
        else:
            displacement = word >> 20
        address = (base + signed(displacement, 12)) & MASK32
        word_address = address - address % 4
        payload, mask = 0, 0
        if is_store:
            size = 2 ** ((word >> 12) & 3)
            payload = (operand % (256 ** size)) << (8 * (address % 4))
            mask = ((1 << size) - 1) << (address % 4)
        self.transactions.append((word_address, payload, mask))
        return event


def write_programs(workdir):
    runs, manifest = [], []
    for case, program in cases().items():
        model = TraceModel(program)
        events = [event.values() for event in model.run()]
        image = workdir / f"{case}.mem"
        image.write_text("".join(f"{word:08x}\n" for word in program + [0] * (WORDS - len(program))))
        for profile_number, profile in enumerate(PROFILES):
            if profile == "reset_during_load" and case != "mem_wait_branch":
                continue
            manifest.append(f"{len(runs)} {profile_number} {image.name}")
            runs.append((f"{case}/{profile}", events, model.transactions))
    (workdir / "pipeline_suite.txt").write_text(f"{len(runs)}\n" + "\n".join(manifest) + "\n")
    return runs


def compare(workdir, output, runs):
    traces, transactions, counts = {}, {}, {}
    reset_cases = set()
    current = None
    for line in output.splitlines():
        if line.startswith("CASE "):
            current = int(line.split()[1])
            if current in traces:
                raise AssertionError(f"Duplicate simulation case {current}")
            traces[current], transactions[current] = [], []
        elif line.startswith("RESET_ABORT "):
            reset_cases.add(int(line.split()[1]))
        elif line.startswith("TRACE "):
            traces[current].append(tuple(int(token, 16) for token in line.split()[1:]))
        elif line.startswith("DATA "):
            transactions[current].append(tuple(int(token, 16) for token in line.split()[1:]))
        elif line.startswith("HAZARDS "):
            counts[current] = dict(zip(HAZARDS, map(int, line.split()[1:]), strict=True))

    expected_reset = {index for index, (case, _, _) in enumerate(runs) if case.endswith("/reset_during_load")}
    if reset_cases != expected_reset:
        raise AssertionError("The pending-load reset sequence did not complete")
    if len(traces) != len(runs) or len(counts) != len(runs):
        raise AssertionError(f"Incomplete cases. See {workdir / 'pipeline.log'}")
    result = {}
    for index, (case, expected_events, expected_transactions) in enumerate(runs):
        for label, actual, expected in (
            ("retire", traces[index], expected_events),
            ("data bus", transactions[index], expected_transactions),
        ):
            for event_index, (observed, golden) in enumerate(zip(actual, expected)):
                if observed != golden:
                    raise AssertionError(
                        f"{case} {label} #{event_index}: actual {observed}, expected {golden}"
                    )
            if len(actual) != len(expected):
                raise AssertionError(f"{case} {label}: expected {len(expected)}, received {len(actual)}")
        result[case] = {
            "trace_events": len(expected_events), "data_transactions": len(expected_transactions),
            **counts[index],
        }
    totals = {key: sum(result[name][key] for name in result) for key in result[next(iter(result))]}
    if missing := [key for key in HAZARDS if not totals[key]]:
        raise AssertionError(f"Pipeline scenario not exercised: {', '.join(missing)}")
    return result, totals


def verify_uvm(workdir):
    bench = "tb_native_mem"
    run_tool(workdir, "compile_uvm.log", "xvlog", "-sv", "-L", "uvm",
             *(ROOT / file for file in UVM_SOURCES))
    run_tool(workdir, "elaborate_uvm.log", "xelab", "-L", "uvm", bench, "-s", bench)
    output = run_tool(workdir, "bram_uvm.log", "xsim", bench, "-runall", "-onerror", "quit")
    match = re.search(r"UVM_NATIVE (\d+) (\d+) (\d+) (\d+) (\d+) (\d+)", output)
    if (not match or not re.search(r"^UVM_ERROR\s*:\s*0\s*$", output, re.M) or
            not re.search(r"^UVM_FATAL\s*:\s*0\s*$", output, re.M)):
        raise AssertionError(f"UVM BRAM scoreboard rejected the run. See {workdir / 'bram_uvm.log'}")
    keys = ("requests", "responses", "reads", "writes", "error_responses", "wait_cycles")
    return dict(zip(keys, map(int, match.groups()), strict=True))


def check():
    if not MARKER.is_file():
        raise RuntimeError("Missing M2 gate. Run verify_m2.py run.")
    report = json.loads(MARKER.read_text())
    if report.get("status") != "PASS" or report.get("source_digest") != fingerprint()[0]:
        raise RuntimeError("M2 gate is stale. Run verify_m2.py run.")
    print(f"PASS current M2 gate: {MARKER}")


def run():
    BUILD.mkdir(parents=True, exist_ok=True)
    MARKER.unlink(missing_ok=True)
    digest, files = fingerprint()
    workdir = Path(tempfile.mkdtemp(prefix="run_", dir=BUILD))
    print(f"M2 XSim work directory: {workdir}", flush=True)
    sources = (PACKAGE, *UNITS.values(), *PIPELINE.values())
    run_tool(workdir, "compile_units.log", "xvlog", "-sv", *(ROOT / file for file in (*sources, *UNIT_BENCHES)))
    for unit in PIPELINE:
        bench = f"tb_{unit}"
        run_tool(workdir, f"{bench}.elab.log", "xelab", bench, "-s", bench)
        simulate(workdir, bench, bench)
        print(f"PASS unit {unit}", flush=True)

    runs = write_programs(workdir)
    run_tool(workdir, "compile_pipeline.log", "xvlog", "-sv", ROOT / CORE, ROOT / TB)
    run_tool(workdir, "elaborate_pipeline.log", "xelab", "tb_pipeline", "-s", "tb_pipeline")
    results, totals = compare(workdir, simulate(workdir, "tb_pipeline", "pipeline"), runs)
    print(f"PASS {len(results)} ISA/profile runs, {totals['trace_events']} trace events", flush=True)
    uvm_report = verify_uvm(workdir)
    print(f"PASS UVM BRAM scoreboard, {uvm_report['responses']} responses", flush=True)
    if fingerprint()[0] != digest:
        raise RuntimeError("M2 verification inputs changed during simulation")
    report = {
        "status": "PASS", "suite": "m2", "source_digest": digest, "input_sha256": files,
        "unit_tests": list(PIPELINE), "pipeline_cases": results, "pipeline_totals": totals,
        "uvm_native_memory": uvm_report, "reset_during_load": "PASS",
        "workdir": str(workdir),
    }
    payload = json.dumps(report, indent=2) + "\n"
    for path in (workdir / "validation.json", MARKER):
        temporary = path.with_suffix(".tmp")
        temporary.write_text(payload, encoding="utf-8")
        temporary.replace(path)
    print(f"PASS M2 gate: {MARKER}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("run", "check"))
    try:
        if parser.parse_args().action == "run":
            run()
        else:
            check()
    except (AssertionError, OSError, RuntimeError, subprocess.TimeoutExpired, ValueError) as error:
        sys.exit(f"FAIL: {error}")

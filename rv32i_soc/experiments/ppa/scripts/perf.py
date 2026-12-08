#!/usr/bin/env python3
"""Cycle measurement of M1 (multi-cycle) and M2 (5-stage) under identical memory.

  perf.py run    program x condition x core matrix -> results/perf.csv, perf_geomean.csv
  perf.py waves  three short scenarios per core -> waves/*.vcd and *_cycles.txt

Every run is checked against the independent golden model (retire trace:
PC/instruction/trap/GPR write/store, and the data-port transaction list).
A mismatch aborts the script, so no unchecked run reaches the CSV.
"""

import argparse
import csv
import math
import re
import sys
from pathlib import Path

import ppa_common as pc
import workloads as wl

sys.path.insert(0, str(pc.ROOT / "scripts"))
from verify_m2 import TraceModel  # noqa: E402  (golden_model.Machine + data-port projection)

CONDITIONS = {
    # name: (if_req_period, if_resp_period, data_req_period, data_resp_period); 0 = no wait
    "C0": (0, 0, 0, 0),
    "C1": (0, 0, 5, 13),
    "C2": (4, 5, 5, 13),
}
STEP_LIMIT = 20000
COMMON_FIELDS = [
    "cycles", "retired", "if_req", "if_req_wait", "if_resp_wait", "if_resp_hold",
    "data_req", "data_store", "data_req_wait", "data_resp_wait", "data_resp_hold",
]
CORE_FIELDS = {
    "m1": ["st_fetch_req", "st_fetch_resp", "st_execute", "st_data_req", "st_data_resp"],
    "m2": ["ex_issue", "ex_mem_hold", "ex_load_use", "ex_other_hold", "ex_empty_startup",
           "ex_empty_refill", "ex_empty_fetch", "load_use_mem_wait", "mem_busy", "mem_ops",
           "redirects", "redirect_branch", "flushed_ifid", "fetch_discard", "ex_forward", "wb_forward"],
}
MIX_FIELDS = ["mix_load", "mix_store", "mix_branch_taken", "mix_branch_not_taken", "mix_jal", "mix_jalr", "mix_other"]
CSV_FIELDS = (["variant", "program", "group", "core", "condition", "verified", "trace_events", "retired",
               "cycles", "cpi", "ipc"] + MIX_FIELDS + COMMON_FIELDS[2:] +
              [f"m1_{name}" for name in CORE_FIELDS["m1"]] + [f"m2_{name}" for name in CORE_FIELDS["m2"]])


def golden(program):
    model = TraceModel(program)
    events = []
    for _ in range(STEP_LIMIT):
        event = model.step()
        events.append(event)
        if event.trap:
            return model, events
    raise ValueError("Golden model step limit exceeded")


def instruction_mix(events):
    mix = dict.fromkeys(MIX_FIELDS, 0)
    for previous, event in zip(events, events[1:] + [None]):
        if previous.trap:
            continue
        opcode = previous.instruction & 0x7F
        if opcode == 0x03:
            mix["mix_load"] += 1
        elif opcode == 0x23:
            mix["mix_store"] += 1
        elif opcode == 0x63:
            taken = event is not None and event.pc != previous.pc + 4
            mix["mix_branch_taken" if taken else "mix_branch_not_taken"] += 1
        elif opcode == 0x6F:
            mix["mix_jal"] += 1
        elif opcode == 0x67:
            mix["mix_jalr"] += 1
        else:
            mix["mix_other"] += 1
    return mix


def build(core, workdir, rtl_dir):
    workdir.mkdir(parents=True, exist_ok=True)
    files = pc.core_sources(core, rtl_dir, with_bram=True)
    files += [pc.EXP / "tb" / "ppa_wait_gate.sv", pc.EXP / "tb" / "tb_ppa_perf.sv"]
    defines = ["-d", "PPA_CORE_M2"] if core == "m2" else []
    pc.run([pc.tool("xvlog"), "-sv", *defines, *files], workdir, workdir / "xvlog.log", 600)
    pc.run([pc.tool("xelab"), "tb_ppa_perf", "-s", "tb_ppa_perf"], workdir, workdir / "xelab.log", 600)
    return files


def simulate(workdir, runs, log_name, plusargs=()):
    """runs: list of (image_name, program, condition, flags). Returns parsed per-run data."""
    lines = [str(len(runs))]
    for index, (image, program, condition, flags) in enumerate(runs):
        (workdir / image).write_text("".join(f"{word:08x}\n" for word in program + [0] * (wl.WORDS - len(program))))
        lines.append(" ".join(map(str, (index, *CONDITIONS[condition], flags, image))))
    (workdir / "perf_suite.txt").write_text("\n".join(lines) + "\n")
    extra = []
    for plusarg in plusargs:
        extra += ["-testplusarg", plusarg]
    output = pc.run([pc.tool("xsim"), "tb_ppa_perf", "-runall", "-onerror", "quit", *extra],
                    workdir, workdir / log_name, 3600)
    if "PASS tb_ppa_perf" not in output or re.search(r"^(Fatal|FATAL|Error|ERROR)", output, re.M):
        raise RuntimeError(f"Simulation failed. See {workdir / log_name}")
    parsed, current = {}, None
    for line in output.splitlines():
        if line.startswith("CASE "):
            current = int(line.split()[1])
            parsed[current] = {"trace": [], "data": [], "cyc": [], "stats": None}
        elif line.startswith("TRACE "):
            parsed[current]["trace"].append(tuple(int(token, 16) for token in line.split()[1:]))
        elif line.startswith("DATA "):
            parsed[current]["data"].append(tuple(int(token, 16) for token in line.split()[1:]))
        elif line.startswith("CYC "):
            parsed[current]["cyc"].append(line)
        elif line.startswith("STATS "):
            tokens = line.split()
            assert int(tokens[1]) == current
            parsed[current]["stats"] = {
                key: (value if key == "core" else int(value))
                for key, value in (token.split("=") for token in tokens[2:])
            }
    if len(parsed) != len(runs) or any(entry["stats"] is None for entry in parsed.values()):
        raise RuntimeError(f"Incomplete simulation output. See {workdir / log_name}")
    return parsed


def check(label, entry, model, events):
    expected = [event.values() for event in events]
    if entry["trace"] != expected:
        for index, (actual, golden_event) in enumerate(zip(entry["trace"], expected)):
            if actual != golden_event:
                raise AssertionError(f"{label}: retire #{index} actual {actual} expected {golden_event}")
        raise AssertionError(f"{label}: {len(entry['trace'])} retire events, expected {len(expected)}")
    if entry["data"] != model.transactions:
        raise AssertionError(f"{label}: data-port transactions differ from the golden model")
    retired = sum(1 for event in events if not event.trap)
    if entry["stats"]["retired"] != retired:
        raise AssertionError(f"{label}: bench retired {entry['stats']['retired']} != golden {retired}")


def geomean(values):
    values = [value for value in values if value > 0]
    return math.exp(sum(map(math.log, values)) / len(values)) if values else float("nan")


def command_run(args):
    workloads = wl.performance_workloads()
    goldens = {}
    for name, (group, program) in workloads.items():
        model, events = golden(program)
        if group == "kernel":
            wl.check_kernel(name, model)
        goldens[name] = (model, events)
    rows = []
    for core in args.cores:
        workdir = pc.BUILD / "sim" / args.variant / core
        files = build(core, workdir, args.rtl_dir)
        runs, keys = [], []
        for name, (group, program) in workloads.items():
            for condition in CONDITIONS:
                runs.append((f"{name}.mem", program, condition, 0))
                keys.append((name, group, condition))
        parsed = simulate(workdir, runs, "perf_xsim.log")
        for index, (name, group, condition) in enumerate(keys):
            entry = parsed[index]
            model, events = goldens[name]
            check(f"{core}/{name}/{condition}", entry, model, events)
            stats = entry["stats"]
            row = {
                "variant": args.variant, "program": name, "group": group, "core": core,
                "condition": condition, "verified": "golden_trace+data_port", "trace_events": len(events),
                "retired": stats["retired"], "cycles": stats["cycles"],
                "cpi": round(stats["cycles"] / stats["retired"], 4) if stats["retired"] else "",
                "ipc": round(stats["retired"] / stats["cycles"], 4),
                **instruction_mix(events),
            }
            for key in COMMON_FIELDS[2:]:
                row[key] = stats[key]
            for key in CORE_FIELDS[core]:
                row[f"{core}_{key}"] = stats[key]
            if core == "m2":
                total = sum(stats[key] for key in CORE_FIELDS["m2"][:7])
                if total != stats["cycles"]:
                    raise AssertionError(f"{name}/{condition}: EX-slot buckets {total} != cycles {stats['cycles']}")
            else:
                total = sum(stats[key] for key in CORE_FIELDS["m1"])
                if total != stats["cycles"]:
                    raise AssertionError(f"{name}/{condition}: M1 state buckets {total} != cycles {stats['cycles']}")
            rows.append(row)
        print(f"PASS {core}: {len(runs)} runs match the golden model ({pc.relpath(workdir / 'perf_xsim.log')})",
              flush=True)
        (workdir / "sources.txt").write_text("\n".join(map(str, files)) + "\n")

    suffix = "" if args.variant == "base" else f"_{args.variant}"
    pc.RESULTS.mkdir(parents=True, exist_ok=True)
    with (pc.RESULTS / f"perf{suffix}.csv").open("w", newline="") as handle:
        writer = csv.DictWriter(handle, CSV_FIELDS, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)

    sets = {
        "all_retired_ge1": lambda row: row["retired"] >= 1,
        "kernels": lambda row: row["group"] == "kernel",
        "isa_m1": lambda row: row["group"] == "isa_m1" and row["retired"] >= 1,
        "hazard_m2": lambda row: row["group"] == "hazard_m2" and row["retired"] >= 1,
    }
    with (pc.RESULTS / f"perf_geomean{suffix}.csv").open("w", newline="") as handle:
        writer = csv.writer(handle)
        writer.writerow(["variant", "core", "condition", "set", "programs", "geomean_cpi", "geomean_ipc", "members"])
        for core in args.cores:
            for condition in CONDITIONS:
                for set_name, keep in sets.items():
                    members = [row for row in rows if row["core"] == core and row["condition"] == condition and keep(row)]
                    cpi = geomean([row["cycles"] / row["retired"] for row in members])
                    writer.writerow([args.variant, core, condition, set_name, len(members), f"{cpi:.4f}",
                                     f"{1 / cpi:.4f}", " ".join(row["program"] for row in members)])
    print(f"Wrote {pc.relpath(pc.RESULTS / f'perf{suffix}.csv')} ({len(rows)} rows)")


M1_STATES = {0: "FETCH_REQ", 1: "FETCH_RESP", 2: "EXECUTE", 3: "DATA_REQ", 4: "DATA_RESP", 5: "HALTED"}


def disasm(word):
    def sgn(value, bits):
        return value - (1 << bits) if value >> (bits - 1) & 1 else value
    op, rd, f3 = word & 0x7F, (word >> 7) & 31, (word >> 12) & 7
    rs1, rs2, f7 = (word >> 15) & 31, (word >> 20) & 31, word >> 25
    imm_i = sgn(word >> 20, 12)
    if word == 0x00100073:
        return "ebreak"
    if word == 0x00000073:
        return "ecall"
    if op == 0x13:
        names = {0: "addi", 1: "slli", 2: "slti", 3: "sltiu", 4: "xori",
                 5: "srai" if f7 == 0x20 else "srli", 6: "ori", 7: "andi"}
        return f"{names[f3]} x{rd},x{rs1},{rs2 if f3 in (1, 5) else imm_i}"
    if op == 0x33:
        names = {0: "sub" if f7 == 0x20 else "add", 1: "sll", 2: "slt", 3: "sltu", 4: "xor",
                 5: "sra" if f7 == 0x20 else "srl", 6: "or", 7: "and"}
        return f"{names[f3]} x{rd},x{rs1},x{rs2}"
    if op in (0x37, 0x17):
        return f"{'lui' if op == 0x37 else 'auipc'} x{rd},0x{word >> 12:x}"
    if op == 0x6F:
        disp = ((word >> 31) << 20) | (word & 0xFF000) | ((word >> 20) & 1) << 11 | ((word >> 21) & 0x3FF) << 1
        return f"jal x{rd},{sgn(disp, 21):+d}"
    if op == 0x67:
        return f"jalr x{rd},{imm_i}(x{rs1})"
    if op == 0x63:
        disp = ((word >> 31) << 12) | ((word >> 7) & 1) << 11 | ((word >> 25) & 63) << 5 | ((word >> 8) & 15) << 1
        names = {0: "beq", 1: "bne", 4: "blt", 5: "bge", 6: "bltu", 7: "bgeu"}
        return f"{names.get(f3, 'b?')} x{rs1},x{rs2},{sgn(disp, 13):+d}"
    if op == 0x03:
        names = {0: "lb", 1: "lh", 2: "lw", 4: "lbu", 5: "lhu"}
        return f"{names.get(f3, 'l?')} x{rd},{imm_i}(x{rs1})"
    if op == 0x23:
        imm_s = sgn(((word >> 25) << 5) | ((word >> 7) & 31), 12)
        return f"{ {0: 'sb', 1: 'sh', 2: 'sw'}.get(f3, 's?')} x{rs2},{imm_s}(x{rs1})"
    if op == 0x0F:
        return "fence"
    return f".word 0x{word:08x}"


def stage(valid, pc_value, word, note=""):
    if valid != "1":
        return "-"
    return f"{int(pc_value, 16):03x}:{disasm(int(word, 16))}{note}"


def cycle_table(core, lines, program):
    def instr_at(address):
        index = int(address, 16) // 4
        return f"{program[index]:08x}" if index < len(program) else "00000000"

    rows = []
    for line in lines:
        tokens = line.split()
        cycle = tokens[1]
        fields = {}
        rest = tokens[2:]
        position = 0
        while position < len(rest):
            key, value = rest[position].split("=")
            values = [value]
            position += 1
            while position < len(rest) and "=" not in rest[position]:
                values.append(rest[position])
                position += 1
            fields[key] = values
        ifq, ifr, dq, dr = fields["ifq"][0], fields["ifr"][0], fields["dq"][0], fields["dr"][0]
        fetch = []
        if ifq[0] == "1":
            fetch.append(f"req {int(fields['ifa'][0], 16):03x}" + ("" if ifq[1] == "1" else " wait"))
        if ifr[0] == "1":
            if core == "m2" and fields["disc"][0] == "1":
                fetch.append("resp discard")
            else:
                fetch.append("resp" + ("" if ifr[1] == "1" else " hold"))
        data = []
        if dq[0] == "1":
            kind = "st" if fields["dw"][0] != "0" else "ld"
            data.append(f"{kind} {int(fields['da'][0], 16):08x}" + ("" if dq[1] == "1" else " wait"))
        elif dr[1] == "1":
            data.append("resp" + ("" if dr[0] == "1" else " wait"))
        retire = f"{int(fields['tr'][1], 16):03x}" if fields["tr"][0] == "1" else ""
        if core == "m1":
            state = M1_STATES.get(int(fields["st"][0]), "?")
            rows.append([cycle, state, f"{int(fields['pc'][0], 16):03x}",
                         disasm(int(instr_at(fields["pc"][0]), 16)), " / ".join(fetch) or "-",
                         " / ".join(data) or "-", retire])
        else:
            iss = fields["iss"][0] == "1"
            events = []
            if fields["lu"][0] == "1":
                events.append("load-use")
            if fields["mrdy"][0] == "0":
                events.append("mem-hold")
            if fields["red"][0] == "1":
                events.append("redirect")
            rows.append([
                cycle, " / ".join(fetch) or "-",
                stage(*fields["id"]),
                stage(*fields["ex"], note="" if iss or fields["ex"][0] != "1" else " (held)"),
                stage(*fields["mem"], note="" if fields["cpl"][0] == "1" or fields["mem"][0] != "1" else " (wait)"),
                stage(*fields["wb"]), " / ".join(data) or "-", retire, ",".join(events),
            ])
    header = (["cycle", "state", "pc", "instruction", "IF port", "DATA port", "retire_pc"] if core == "m1" else
              ["cycle", "IF port", "ID (IF/ID)", "EX (ID/EX)", "MEM (EX/MEM)", "WB (MEM/WB)", "DATA port",
               "retire_pc", "events"])
    widths = [max(len(str(row[col])) for row in [header] + rows) for col in range(len(header))]
    text = [" | ".join(str(cell).ljust(width) for cell, width in zip(header, widths)).rstrip()]
    text.append("-+-".join("-" * width for width in widths))
    text += [" | ".join(str(cell).ljust(width) for cell, width in zip(row, widths)).rstrip() for row in rows]
    return "\n".join(text) + "\n"


def command_waves(args):
    pc.WAVES.mkdir(parents=True, exist_ok=True)
    scenarios = wl.wave_scenarios()
    for core in args.cores:
        workdir = pc.BUILD / "sim" / args.variant / f"{core}_waves"
        build(core, workdir, args.rtl_dir)
        for name, (program, condition) in scenarios.items():
            model, events = golden(program)
            vcd = pc.WAVES / f"{name}_{core}.vcd"
            parsed = simulate(workdir, [(f"{name}.mem", program, condition, 1)], f"{name}.log",
                              plusargs=[f"vcd={vcd}"])
            entry = parsed[0]
            check(f"{core}/{name}", entry, model, events)
            stats = entry["stats"]
            listing = "\n".join(f"  {4 * n:03x}: {word:08x}  {disasm(word)}" for n, word in enumerate(program))
            header = (f"# scenario {name}, core {core}, condition {condition} "
                      f"(if_req/if_resp/data_req/data_resp periods {CONDITIONS[condition]})\n"
                      f"# cycles={stats['cycles']} retired={stats['retired']} (golden trace and data port match)\n"
                      f"# cycle = clock edges since reset release; each row shows values before that edge.\n"
                      f"# program:\n{listing}\n\n")
            (pc.WAVES / f"{name}_{core}_cycles.txt").write_text(header + cycle_table(core, entry["cyc"], program))
            print(f"PASS wave {core}/{name}: {pc.relpath(vcd)} ({vcd.stat().st_size} bytes)", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("action", choices=("run", "waves"))
    parser.add_argument("--cores", nargs="+", default=["m1", "m2"], choices=["m1", "m2"])
    parser.add_argument("--rtl-dir", help="Drop-in replacement RTL directory (same module names/ports)")
    parser.add_argument("--variant", default="base")
    args = parser.parse_args()
    if args.rtl_dir and args.variant == "base":
        parser.error("--rtl-dir requires --variant")
    if args.action == "run":
        command_run(args)
    else:
        command_waves(args)


if __name__ == "__main__":
    main()

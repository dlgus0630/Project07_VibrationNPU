#!/usr/bin/env python3
"""Variant DF regression.

Compiles the unchanged M2 pipeline bench (tb_pipeline.sv) twice in one execution:
once with the base core and once with the variant core in its place. Both builds
run the M2 program set and memory profiles, then the DF directed set, and both
are compared event by event with the independent golden model used by
verify_m2.py. The base and variant cycle and bubble counts come from the same
run and the same observation probe.

Nothing outside experiments/alt_direct_fwd/ and build/alt_direct_fwd/ is written.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True  # Keep the base scripts/ and verification/ trees untouched.

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
if not os.environ.get("VIVADO_BIN") and not shutil.which("xvlog"):
    os.environ["VIVADO_BIN"] = "/tools/Xilinx/Vivado/2024.2/bin"

import verify as m1  # noqa: E402
import verify_m2 as m2  # noqa: E402

sys.path.insert(0, str(HERE / "verification"))
from programs_df import RESET_CASES, extra_cases  # noqa: E402

BUILD = ROOT / "build" / "alt_direct_fwd"
RESULT = HERE / "FUNCTIONAL_RESULT.json"
REL = HERE.relative_to(ROOT)
VARIANT_CORE = f"{REL}/rtl/rv32_pipeline_core.sv"
VARIANT_FORWARDING = f"{REL}/rtl/rv32_forwarding_df.sv"
UNIT_BENCH = f"{REL}/verification/tb_forwarding_df.sv"
PROBE = f"{REL}/verification/load_use_probe.sv"
CHECKER = f"{REL}/verification/df_checker.sv"
SHARED = (m1.PACKAGE, *m1.UNITS.values(), *m2.PIPELINE.values())
BUILDS = {
    "base": (*SHARED, m2.CORE, m2.TB, PROBE),
    "df": (*SHARED, VARIANT_FORWARDING, VARIANT_CORE, m2.TB, PROBE, CHECKER),
}
TOPS = {"base": ("tb_pipeline", "load_use_probe"), "df": ("tb_pipeline", "load_use_probe", "df_checker")}
INPUTS = sorted({
    *BUILDS["base"], *BUILDS["df"], UNIT_BENCH,
    "verification/isa/golden_model.py", "verification/isa/programs.py",
    "verification/pipeline/programs_m2.py", "scripts/verify.py", "scripts/verify_m2.py",
    f"{REL}/verification/programs_df.py", f"{REL}/run_regression.py",
})
PROBE_KEYS = ("cycles", "probe_trace", "dep_wait", "dep_at_response", "dep_bubble", "dep_issue")
DF_KEYS = ("direct_forwards", "after_wait", "alu", "branch_taken", "branch_not_taken", "jalr",
           "load_base", "store_base", "store_data", "redirects", "ex_traps", "both_operands",
           "older_wb_same_rd_during_wait", "error_with_dependent")
TB_ASSERTIONS = (
    ("IF request changed while stalled", "same", "IF 요청 안정성. 변형이 건드리지 않는 경로입니다."),
    ("LSU request changed while stalled", "same", "데이터 요청 안정성. 변경 없음."),
    ("MEM payload changed before completion", "same", "MEM 유지. EX/MEM 갱신 조건(mem_ready)은 그대로입니다."),
    ("EX consumed an unfinished load", "meaning_changed",
     "load_use_stall 정의가 '의존 load가 EX/MEM에 있음'에서 '의존 load의 정상 응답이 이번 클럭에 없음'으로 "
     "바뀌었습니다. ex_issue가 !load_use_stall을 직접 포함하므로 두 코어 모두에서 구조적으로 참입니다. "
     "정상 구조의 원래 성질(의존 load가 EX/MEM에 있는 동안 EX 발행 금지)은 변형에서 의도적으로 깨지며 "
     "probe의 dep_issue로 위반 횟수를 셉니다. 대체 검사는 df_checker DF-2~DF-6입니다."),
    ("Flush left a younger instruction valid", "same", "flush 동작 변경 없음."),
    ("Younger EX overtook a MEM fault", "same",
     "그대로 유효합니다. 변형에서 오류 응답 사이클에 EX가 발행하지 않는 것도 이 단언과 DF-6이 함께 확인합니다."),
    ("Trap produced a retire side effect", "same", "retire 경로 변경 없음."),
)


def fingerprint():
    files = {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest() for name in INPUTS}
    return hashlib.sha256(json.dumps(files, sort_keys=True).encode()).hexdigest(), files


def all_cases():
    base_cases = m2.cases()
    extras = extra_cases()
    if set(base_cases) & set(extras):
        raise RuntimeError("DF program names collide with the M2 set")
    return base_cases, extras


def write_programs(workdir):
    """Same image format, manifest and profile rule as verify_m2.write_programs."""
    base_cases, extras = all_cases()
    runs, manifest = [], []
    for group, cases in (("m2", base_cases), ("df_directed", extras)):
        for case, program in cases.items():
            model = m2.TraceModel(program)
            events = [event.values() for event in model.run()]
            image = workdir / f"{case}.mem"
            image.write_text("".join(f"{word:08x}\n" for word in program + [0] * (m2.WORDS - len(program))))
            for profile_number, profile in enumerate(m2.PROFILES):
                if profile == "reset_during_load" and case not in ("mem_wait_branch", *RESET_CASES):
                    continue
                manifest.append(f"{len(runs)} {profile_number} {image.name}")
                runs.append((f"{case}/{profile}", events, model.transactions, group))
    (workdir / "pipeline_suite.txt").write_text(f"{len(runs)}\n" + "\n".join(manifest) + "\n")
    return runs


def parse(output):
    cases, current, reset_aborts = {}, None, set()
    for line in output.splitlines():
        tokens = line.split()
        if not tokens:
            continue
        if tokens[0] == "CASE":
            current = int(tokens[1])
            if current in cases:
                raise AssertionError(f"Duplicate simulation case {current}")
            cases[current] = {"trace": [], "data": []}
        elif tokens[0] == "RESET_ABORT":
            reset_aborts.add(int(tokens[1]))  # Printed before the CASE line of the same run.
        elif tokens[0] == "TRACE":
            cases[current]["trace"].append(tuple(int(token, 16) for token in tokens[1:]))
        elif tokens[0] == "DATA":
            cases[current]["data"].append(tuple(int(token, 16) for token in tokens[1:]))
        elif tokens[0] == "HAZARDS":
            cases[current]["hazards"] = dict(zip(m2.HAZARDS, map(int, tokens[1:]), strict=True))
        elif tokens[0] == "PROBE":
            cases[current]["probe"] = dict(zip(PROBE_KEYS, map(int, tokens[1:]), strict=True))
        elif tokens[0] == "DFCHECK":
            cases[current]["df"] = dict(zip(DF_KEYS, map(int, tokens[1:]), strict=True))
    for index in reset_aborts:
        if index in cases:
            cases[index]["reset_abort"] = True
    return cases


def compare_build(build, output, runs):
    """Event-by-event golden comparison, identical in rule to verify_m2.compare."""
    observed = parse(output)
    if len(observed) != len(runs):
        raise AssertionError(f"{build}: {len(observed)} cases simulated, {len(runs)} expected")
    expected_reset = {index for index, run in enumerate(runs) if run[0].endswith("/reset_during_load")}
    if {index for index, case in observed.items() if case.get("reset_abort")} != expected_reset:
        raise AssertionError(f"{build}: pending-load reset sequence did not complete")
    results = {}
    for index, (case, expected_events, expected_transactions, group) in enumerate(runs):
        run = observed[index]
        for label, actual, expected in (("retire", run["trace"], expected_events),
                                        ("data bus", run["data"], expected_transactions)):
            for event_index, (seen, golden) in enumerate(zip(actual, expected)):
                if seen != golden:
                    raise AssertionError(f"{build} {case} {label} #{event_index}: "
                                         f"actual {seen}, expected {golden}")
            if len(actual) != len(expected):
                raise AssertionError(f"{build} {case} {label}: expected {len(expected)}, received {len(actual)}")
        for key in ("hazards", "probe") + (("df",) if build == "df" else ()):
            if key not in run:
                raise AssertionError(f"{build} {case}: missing {key} report")
        if run["probe"]["probe_trace"] != len(expected_events):
            raise AssertionError(f"{build} {case}: probe saw {run['probe']['probe_trace']} retire events")
        results[case] = {
            "group": group, "trace_events": len(expected_events),
            "data_transactions": len(expected_transactions),
            **run["hazards"], **run["probe"], **({"df": run["df"]} if build == "df" else {}),
        }
    return results


def totals(results, group=None, profile=None):
    keys = ("trace_events", "data_transactions", *m2.HAZARDS, *PROBE_KEYS)
    chosen = [value for case, value in results.items()
              if (group is None or value["group"] == group) and
              (profile is None or case.endswith("/" + profile))]
    summary = {key: sum(value[key] for value in chosen) for key in keys}
    summary["runs"] = len(chosen)
    return summary


def check_semantics(base, df):
    """Per-run relations between the TB counters, the probe and the DF checker."""
    for case in base:
        b, d = base[case], df[case]
        if b["dep_issue"] != 0:
            raise AssertionError(f"base {case}: EX consumed an EX/MEM load ({b['dep_issue']})")
        if b["dep_bubble"] != b["load_use_bubble"]:
            raise AssertionError(f"base {case}: probe bubble {b['dep_bubble']} != TB {b['load_use_bubble']}")
        if b["dep_bubble"] != b["dep_at_response"]:
            raise AssertionError(f"base {case}: a dependent issued in its load response cycle")
        if d["load_use_bubble"] != 0 or d["dep_bubble"] != 0:
            raise AssertionError(f"df {case}: load-use bubble remains")
        if d["dep_issue"] != d["dep_at_response"] or d["dep_issue"] != d["df"]["direct_forwards"]:
            raise AssertionError(f"df {case}: direct forwards {d['df']['direct_forwards']}, "
                                 f"probe issue {d['dep_issue']}, responses {d['dep_at_response']}")


def m2_compare_verdict(workdir, output, runs):
    """Run verify_m2.compare itself on a build. Returns 'PASS' or its exact message."""
    legacy = [(case, events, transactions) for case, events, transactions, _ in runs]
    try:
        m2.compare(workdir, output, legacy)
    except AssertionError as error:
        return f"FAIL: {error}"
    return "PASS"


def simulate_build(workdir, build, runs_writer):
    directory = workdir / build
    directory.mkdir()
    runs = runs_writer(directory)
    m1.run_tool(directory, "compile.log", "xvlog", "-sv", *(ROOT / name for name in BUILDS[build]))
    m1.run_tool(directory, "elaborate.log", "xelab", *TOPS[build], "-s", "tb_pipeline")
    output = m1.simulate(directory, "tb_pipeline", "pipeline")
    return directory, runs, output


def unit_check(workdir):
    directory = workdir / "unit"
    directory.mkdir()
    m1.run_tool(directory, "compile.log", "xvlog", "-sv",
                ROOT / m2.PIPELINE["forwarding"], ROOT / VARIANT_FORWARDING, ROOT / UNIT_BENCH)
    m1.run_tool(directory, "elaborate.log", "xelab", "tb_forwarding_df", "-s", "tb_forwarding_df")
    output = m1.simulate(directory, "tb_forwarding_df", "tb_forwarding_df")
    match = re.search(r"^DF_UNIT (\d+) (\d+)$", output, re.M)
    if not match:
        raise AssertionError("tb_forwarding_df did not report its bins")
    return {"base_equivalence_vectors": int(match[1]), "direct_forward_vectors": int(match[2])}


def gate(script):
    result = subprocess.run([sys.executable, "-B", str(ROOT / "scripts" / script), "check"],
                            text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
    return result.stdout.strip()


def comparison(base, df, group=None, profile=None):
    b, d = totals(base, group, profile), totals(df, group, profile)
    return {
        "runs": b["runs"], "retire_events": b["trace_events"],
        "tb_load_use_bubble": {"base": b["load_use_bubble"], "df": d["load_use_bubble"]},
        "probe_dep_bubble": {"base": b["dep_bubble"], "df": d["dep_bubble"]},
        "probe_dep_at_response": {"base": b["dep_at_response"], "df": d["dep_at_response"]},
        "probe_dep_issue": {"base": b["dep_issue"], "df": d["dep_issue"]},
        "probe_dep_wait_cycles": {"base": b["dep_wait"], "df": d["dep_wait"]},
        "cycles_to_halt": {"base": b["cycles"], "df": d["cycles"], "df_minus_base": d["cycles"] - b["cycles"]},
        "tb_counters": {key: {"base": b[key], "df": d[key]} for key in m2.HAZARDS},
    }


def run():
    BUILD.mkdir(parents=True, exist_ok=True)
    digest, files = fingerprint()
    workdir = Path(tempfile.mkdtemp(prefix="run_", dir=BUILD))
    print(f"DF XSim work directory: {workdir}", flush=True)
    report = {"status": "FAIL", "variant": "DF direct load forwarding", "source_digest": digest,
              "input_sha256": files, "workdir": str(workdir)}
    try:
        report["unit_tb_forwarding_df"] = unit_check(workdir)
        print("PASS unit tb_forwarding_df", flush=True)
        builds = {}
        for build in BUILDS:
            directory, runs, output = simulate_build(workdir, build, write_programs)
            builds[build] = (directory, runs, output, compare_build(build, output, runs))
            print(f"PASS golden comparison {build}: {len(runs)} runs", flush=True)
        base, df = builds["base"][3], builds["df"][3]
        check_semantics(base, df)

        # The base build must reproduce the stored M2 gate on the M2 set exactly.
        stored = json.loads(m2.MARKER.read_text())["pipeline_cases"]
        reproduced = {case: {key: value[key] for key in stored[case]}
                      for case, value in base.items() if value["group"] == "m2"}
        if reproduced != stored:
            raise AssertionError("Base build does not reproduce build/m2/pass.json on the M2 set")

        df_totals = {key: sum(value["df"][key] for value in df.values()) for key in DF_KEYS}
        df_m2_totals = totals(df, "m2")
        missing = [key for key in m2.HAZARDS if key != "load_use_bubble" and not df_m2_totals[key]]
        if missing or not df_totals["direct_forwards"]:
            raise AssertionError(f"DF scenario not exercised: {missing or 'direct_forwards'}")
        for key in ("alu", "branch_taken", "branch_not_taken", "jalr", "load_base", "store_data",
                    "error_with_dependent", "older_wb_same_rd_during_wait", "after_wait"):
            if not df_totals[key]:
                raise AssertionError(f"DF directed coverage bin empty: {key}")

        verdict = {build: m2_compare_verdict(builds[build][0], builds[build][2], builds[build][1])
                   for build in builds}
        if verdict["base"] != "PASS":
            raise AssertionError(f"verify_m2.compare rejected the base build: {verdict['base']}")
        if fingerprint()[0] != digest:
            raise RuntimeError("DF regression inputs changed during simulation")

        all_runs = builds["base"][1]
        report.update({
            "status": "PASS",
            "runs": {"m2_set": sum(run[3] == "m2" for run in all_runs),
                     "df_directed_set": sum(run[3] == "df_directed" for run in all_runs),
                     "per_build": len(all_runs), "total_simulated": 2 * len(all_runs)},
            "matched_events": {
                build: {"retire_events": totals(builds[build][3])["trace_events"],
                        "data_requests": totals(builds[build][3])["data_transactions"],
                        "m2_set_retire_events": totals(builds[build][3], "m2")["trace_events"],
                        "m2_set_data_requests": totals(builds[build][3], "m2")["data_transactions"]}
                for build in builds},
            "base_reproduces_m2_gate": True,
            "verify_m2_compare_on_build": verdict,
            "bubble_and_cycle_comparison": {
                "m2_set": comparison(base, df, "m2"),
                "df_directed_set": comparison(base, df, "df_directed"),
                "all": comparison(base, df),
                "m2_set_by_profile": {profile: comparison(base, df, "m2", profile) for profile in m2.PROFILES},
            },
            "df_checker_totals": df_totals,
            "tb_assertions_in_df": [
                {"message": message, "status_in_run": "PASS", "meaning": kind, "note": note}
                for message, kind, note in TB_ASSERTIONS
            ],
            "df_checker_assertions": ["DF-1", "DF-2", "DF-3a", "DF-3b", "DF-4a", "DF-4b",
                                      "DF-5", "DF-6", "DF-7"],
            "per_run": {case: {
                "group": base[case]["group"], "trace_events": base[case]["trace_events"],
                "data_transactions": base[case]["data_transactions"],
                "cycles": {"base": base[case]["cycles"], "df": df[case]["cycles"]},
                "load_use_bubble": {"base": base[case]["load_use_bubble"], "df": df[case]["load_use_bubble"]},
                "dep_wait": {"base": base[case]["dep_wait"], "df": df[case]["dep_wait"]},
                "direct_forwards": df[case]["df"]["direct_forwards"],
            } for case in base},
        })
    except (AssertionError, OSError, RuntimeError, subprocess.TimeoutExpired, ValueError) as error:
        report["error"] = str(error)
    report["gates_after_run"] = {"verify.py check": gate("verify.py"), "verify_m2.py check": gate("verify_m2.py")}
    payload = json.dumps(report, indent=2, ensure_ascii=False) + "\n"
    for path in (workdir / "validation.json", RESULT):
        temporary = path.with_suffix(".tmp")
        temporary.write_text(payload, encoding="utf-8")
        temporary.replace(path)
    if report["status"] != "PASS":
        raise RuntimeError(f"{report['error']} (recorded in {RESULT})")
    print(f"PASS DF regression: {RESULT}")


def check():
    if not RESULT.is_file():
        raise RuntimeError("Missing DF result. Run run_regression.py run.")
    report = json.loads(RESULT.read_text())
    if report.get("status") != "PASS" or report.get("source_digest") != fingerprint()[0]:
        raise RuntimeError("DF result is failing or stale. Run run_regression.py run.")
    print(f"PASS current DF result: {RESULT}")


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

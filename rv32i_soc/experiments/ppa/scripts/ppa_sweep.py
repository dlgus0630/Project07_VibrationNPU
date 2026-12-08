#!/usr/bin/env python3
"""Post-route clock-period sweep for M1/M2 core-only and core+local-memory configs.

Each sweep point is a full non-project flow (OOC synth, opt, place, route) with
default directives. A point passes when post-route WNS >= 0 and WHS >= 0.
The sweep starts at 10 ns. If 10 ns passes, the coarse list goes down until the
first failure; if 10 ns fails, the coarse list goes up until the first pass.
The gap between the adjacent passing and failing periods is then narrowed by
bisection on a 0.25 ns grid until they are 0.25 ns apart. The boundary
(minimum passing period) and the adjacent failing period are each rerun once to
check reproducibility. The passing rerun writes the full reports and the only DCP.
"""

import argparse
import csv
import json
import random
import re
import shutil
import threading
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import ppa_common as pc

START = 10.0
DOWN = [9.0, 8.0, 7.5, 7.0, 6.5, 6.0, 5.5, 5.0, 4.5, 4.0, 3.5, 3.0]   # if START passes
UP = [12.0, 14.0, 16.0, 20.0, 25.0, 30.0]                              # if START fails
STEP = 0.25
POWER_PERIOD = 10.0            # 100 MHz power reference
CONFIGS = {
    "CFG-M1-CORE": ("m1", False),
    "CFG-M2-CORE": ("m2", False),
    "CFG-M1-SYS": ("m1", True),
    "CFG-M2-SYS": ("m2", True),
}
SWEEP_FIELDS = [
    "variant", "config", "period_ns", "tag", "pass", "wns_ns", "tns_ns", "tns_failing_endpoints",
    "whs_ns", "ths_ns", "ths_failing_endpoints", "wpws_ns", "achieved_period_ns_ref",
    "lut", "ff", "bram_tile", "dsp", "lut_as_memory", "setup_startpoint", "setup_endpoint",
    "setup_logic_levels", "setup_logic_delay_ns", "setup_route_delay_ns", "run_dir",
]
LOCK = threading.Lock()


def imem_image(path, words=4096, seed=20261207):
    """Deterministic pseudo-random IMEM content so no BRAM bit is constant."""
    rng = random.Random(seed)
    path.write_text("".join(f"{rng.getrandbits(32):08x}\n" for _ in range(words)), encoding="ascii")


def parse_timing_summary(text):
    lines = text.splitlines()
    for index, line in enumerate(lines):
        if "WNS(ns)" in line and "TNS(ns)" in line and "WHS(ns)" in line:
            values = lines[index + 2].split()
            keys = ["wns", "tns", "tns_fail", "tns_total", "whs", "ths", "ths_fail", "ths_total",
                    "wpws", "tpws", "tpws_fail", "tpws_total"]
            return {key: (float(value) if "." in value else int(value))
                    for key, value in zip(keys, values)}
    raise ValueError("Design Timing Summary table not found")


def parse_utilization(text):
    result = {}
    patterns = {
        "lut": r"^\|\s*Slice LUTs\*?\s*\|\s*([\d.]+)",
        "ff": r"^\|\s*Slice Registers\s*\|\s*([\d.]+)",
        "bram_tile": r"^\|\s*Block RAM Tile\s*\|\s*([\d.]+)",
        "dsp": r"^\|\s*DSPs\s*\|\s*([\d.]+)",
        "lut_as_memory": r"^\|\s*LUT as Memory\s*\|\s*([\d.]+)",
    }
    for key, pattern in patterns.items():
        match = re.search(pattern, text, re.M)
        result[key] = float(match.group(1)) if match else None
    return result


def parse_power(text):
    result = {}
    for key, label in (("total_w", "Total On-Chip Power (W)"), ("dynamic_w", "Dynamic (W)"),
                       ("static_w", "Device Static (W)")):
        match = re.search(r"^\|\s*" + re.escape(label) + r"\s*\|\s*([\d.]+)", text, re.M)
        result[key] = float(match.group(1)) if match else None
    match = re.search(r"^\|\s*Confidence Level\s*\|\s*(\S+)", text, re.M)
    result["confidence"] = match.group(1) if match else None
    return result


def parse_metrics(text):
    return dict(line.split("=", 1) for line in text.splitlines() if "=" in line)


class Sweep:
    def __init__(self, variant, name, core, sys_config, rtl_dir, threads, log):
        self.variant, self.name, self.core, self.sys = variant, name, core, sys_config
        self.threads, self.log = threads, log
        self.files = pc.core_sources(core, rtl_dir, with_bram=sys_config)
        if sys_config:
            self.files.append(pc.SYS_TOP_FILE)
        self.top = "ppa_sys_top" if sys_config else pc.CORE_TOP[core]
        self.defines = pc.CORE_DEFINE[core] if sys_config else []
        self.base = pc.BUILD / "vivado" / variant / name
        self.points = []

    def point(self, period, tag="sweep", save_dcp=False, full=False, power=False):
        outdir = self.base / f"{tag}_{period:.2f}ns"
        if outdir.exists():
            shutil.rmtree(outdir)
        outdir.mkdir(parents=True)
        generics = []
        if self.sys:
            image = outdir / "ppa_imem_init.mem"
            imem_image(image)
            generics.append(f'IMEM_INIT="{image}"')
        tcl_list = lambda items: "{" + " ".join("{" + str(item) + "}" for item in items) + "}"
        args = outdir / "point_args.tcl"
        args.write_text("\n".join([
            f"set part {pc.PART}", f"set top {self.top}", f"set period {period}",
            f"set outdir {{{outdir}}}", f"set threads {self.threads}",
            f"set files {tcl_list(self.files)}", f"set defines {tcl_list(self.defines)}",
            f"set generics {tcl_list(generics)}", f"set save_dcp {int(save_dcp)}",
            f"set full_reports {int(full)}", f"set power_report {int(power)}", "",
        ]))
        self.log(f"[{self.variant}/{self.name}] start {tag} {period:.2f} ns")
        output = pc.run([pc.tool("vivado"), "-mode", "batch", "-nojournal", "-log", "vivado.log",
                         "-source", pc.EXP / "vivado" / "ppa_point.tcl", "-tclargs", args],
                        cwd=outdir, log=outdir / "vivado_stdout.log", timeout=7200)
        if "PPA_POINT_DONE" not in output:
            raise RuntimeError(f"Point did not finish: {outdir}")
        for leftover in (outdir / ".Xil",):
            shutil.rmtree(leftover, ignore_errors=True)
        timing = parse_timing_summary((outdir / "timing_summary.rpt").read_text())
        util = parse_utilization((outdir / "utilization.rpt").read_text())
        metrics = parse_metrics((outdir / "point_metrics.txt").read_text())
        record = {
            "variant": self.variant, "config": self.name, "period_ns": period, "tag": tag,
            "pass": int(timing["wns"] >= 0 and timing["whs"] >= 0),
            "wns_ns": timing["wns"], "tns_ns": timing["tns"], "tns_failing_endpoints": timing["tns_fail"],
            "whs_ns": timing["whs"], "ths_ns": timing["ths"], "ths_failing_endpoints": timing["ths_fail"],
            "wpws_ns": timing["wpws"], "achieved_period_ns_ref": round(period - timing["wns"], 3),
            **util,
            "setup_startpoint": metrics.get("setup_startpoint"), "setup_endpoint": metrics.get("setup_endpoint"),
            "setup_logic_levels": metrics.get("setup_logic_levels"),
            "setup_logic_delay_ns": metrics.get("setup_logic_delay"),
            "setup_route_delay_ns": metrics.get("setup_route_delay"),
            "run_dir": pc.relpath(outdir),
        }
        if power:
            record["power"] = parse_power((outdir / "power.rpt").read_text())
        record["metrics"] = metrics
        self.points.append(record)
        self.log(f"[{self.variant}/{self.name}] {tag} {period:.2f} ns: WNS {timing['wns']} "
                 f"WHS {timing['whs']} -> {'PASS' if record['pass'] else 'FAIL'}")
        return record

    def run(self):
        power_point = self.point(START, power=(START == POWER_PERIOD))
        last_pass = first_fail = None
        if power_point["pass"]:
            last_pass = START
            for period in DOWN:
                if self.point(period)["pass"]:
                    last_pass = period
                else:
                    first_fail = period
                    break
        else:
            first_fail = START
            for period in UP:
                if self.point(period)["pass"]:
                    last_pass = period
                    break
                first_fail = period
            if last_pass is None:
                raise RuntimeError(f"{self.name}: no passing period up to {UP[-1]} ns")
        # Bisection on the 0.25 ns grid between the adjacent fail/pass periods.
        while first_fail is not None and last_pass - first_fail > STEP + 1e-9:
            steps = round((last_pass - first_fail) / STEP)
            period = round(first_fail + (steps // 2) * STEP, 2)
            if self.point(period)["pass"]:
                last_pass = period
            else:
                first_fail = period
        # Reproducibility reruns of the boundary; the passing one keeps the DCP and reports.
        final = self.point(last_pass, tag="final", save_dcp=True, full=True, power=True)
        repeat_fail = self.point(first_fail, tag="repeat") if first_fail is not None else None
        sweep_at = {r["period_ns"]: r for r in self.points if r["tag"] == "sweep"}
        reproducible = all(
            rerun is None or (rerun["wns_ns"] == sweep_at[rerun["period_ns"]]["wns_ns"] and
                              rerun["whs_ns"] == sweep_at[rerun["period_ns"]]["whs_ns"])
            for rerun in (final, repeat_fail)
        )
        return {
            "variant": self.variant, "config": self.name, "core": self.core,
            "min_pass_period_ns": last_pass, "first_fail_period_ns": first_fail,
            "final": final, "repeat_fail": repeat_fail, "power_100mhz": power_point,
            "reproducible": reproducible, "points": self.points,
            "files": [pc.relpath(path) for path in self.files], "top": self.top,
        }


def copy_reports(summary, variant):
    """Keep only small text reports of the Fmax and 100 MHz points under results/."""
    dest = pc.RESULTS / "reports" / (variant if variant != "base" else "") / summary["config"]
    dest.mkdir(parents=True, exist_ok=True)
    final_dir = pc.ROOT / summary["final"]["run_dir"]
    for name in ("timing_summary.rpt", "timing_paths.rpt", "utilization.rpt",
                 "utilization_hier.rpt", "power.rpt"):
        shutil.copyfile(final_dir / name, dest / name.replace(".rpt", "_fmax.rpt"))
    if summary["power_100mhz"]:
        shutil.copyfile(pc.ROOT / summary["power_100mhz"]["run_dir"] / "power.rpt", dest / "power_100mhz.rpt")
    return dest


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--configs", nargs="+", default=list(CONFIGS), choices=list(CONFIGS))
    parser.add_argument("--rtl-dir", help="Drop-in replacement RTL directory (same module names/ports)")
    parser.add_argument("--variant", default="base", help="Label for a drop-in variant, e.g. alt_direct_fwd")
    parser.add_argument("--jobs", type=int, default=2, help="Concurrent Vivado processes (max 2)")
    parser.add_argument("--threads", type=int, default=4, help="set_param general.maxThreads")
    parser.add_argument("--force", action="store_true", help="Rerun configs that already have a summary")
    args = parser.parse_args()
    if args.rtl_dir and args.variant == "base":
        parser.error("--rtl-dir requires --variant")
    jobs = max(1, min(args.jobs, 2))
    pc.RESULTS.mkdir(parents=True, exist_ok=True)
    progress = pc.BUILD / "vivado" / args.variant / "progress.log"
    progress.parent.mkdir(parents=True, exist_ok=True)

    def log(message):
        with LOCK:
            print(message, flush=True)
            with progress.open("a") as handle:
                handle.write(message + "\n")

    sweeps = [Sweep(args.variant, name, *CONFIGS[name], args.rtl_dir, args.threads, log)
              for name in args.configs]

    def run_one(sweep):
        # Each finished config is cached so that a later failure does not lose it.
        cache = sweep.base / "summary.json"
        if cache.is_file() and not args.force:
            log(f"[{sweep.variant}/{sweep.name}] reuse {pc.relpath(cache)}")
            return json.loads(cache.read_text())
        summary = sweep.run()
        cache.write_text(json.dumps(summary, indent=2) + "\n")
        return summary

    with ThreadPoolExecutor(max_workers=jobs) as pool:
        summaries = list(pool.map(run_one, sweeps))

    suffix = "" if args.variant == "base" else f"_{args.variant}"
    with (pc.RESULTS / f"ppa_sweep{suffix}.csv").open("w", newline="") as handle:
        writer = csv.DictWriter(handle, SWEEP_FIELDS, extrasaction="ignore")
        writer.writeheader()
        for summary in summaries:
            for point in summary["points"]:
                writer.writerow(point)
    for summary in summaries:
        summary["report_dir"] = pc.relpath(copy_reports(summary, args.variant))
    (pc.RESULTS / f"ppa_raw{suffix}.json").write_text(json.dumps(summaries, indent=2) + "\n")
    print(f"Wrote {pc.relpath(pc.RESULTS / f'ppa_sweep{suffix}.csv')} and ppa_raw{suffix}.json")


if __name__ == "__main__":
    main()

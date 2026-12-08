"""Shared paths and RTL file lists for the M1/M2 performance and PPA experiments."""

import os
import shutil
import subprocess
import sys
from pathlib import Path

sys.dont_write_bytecode = True  # Never write .pyc files next to the frozen sources.

EXP = Path(__file__).resolve().parents[1]          # rv32i_soc/experiments/ppa
ROOT = EXP.parents[1]                              # rv32i_soc
BUILD = ROOT / "build" / "ppa"                     # large outputs (gitignored)
RESULTS = EXP / "results"
WAVES = EXP / "waves"
VIVADO_BIN = Path(os.environ.get("VIVADO_BIN", "/tools/Xilinx/Vivado/2024.2/bin"))
PART = "xc7a35tcpg236-1"

COMMON = [
    "rtl/cpu/rv32_pkg.sv",
    "rtl/cpu/rv32_alu.sv",
    "rtl/cpu/rv32_decoder.sv",
    "rtl/cpu/rv32_immediate.sv",
    "rtl/cpu/rv32_regfile.sv",
    "rtl/cpu/rv32_lsu.sv",
]
CORE_FILES = {
    "m1": COMMON + ["rtl/cpu/rv32_reference_core.sv"],
    "m2": COMMON + [
        "rtl/pipeline/rv32_forwarding.sv",
        "rtl/pipeline/rv32_fetch.sv",
        "rtl/pipeline/rv32_execute.sv",
        "rtl/pipeline/rv32_pipeline_core.sv",
    ],
}
CORE_TOP = {"m1": "rv32_reference_core", "m2": "rv32_pipeline_core"}
CORE_DEFINE = {"m1": [], "m2": ["PPA_CORE_M2"]}
BRAM = "rtl/memory/rv32_sync_bram.sv"
SYS_TOP_FILE = EXP / "rtl" / "ppa_sys_top.sv"


def core_sources(core, rtl_dir=None, with_bram=False):
    """Default RTL list for a core; files in rtl_dir replace same-named defaults.

    A drop-in alternative keeps module names and ports. Extra .sv files found in
    rtl_dir that do not replace a default file are inserted after rv32_pkg.sv.
    """
    files = [ROOT / name for name in CORE_FILES[core]]
    if with_bram:
        files.append(ROOT / BRAM)
    if rtl_dir:
        overrides = {path.name: path.resolve() for path in sorted(Path(rtl_dir).glob("*.sv"))}
        files = [overrides.pop(path.name, path) for path in files]
        files = files[:1] + list(overrides.values()) + files[1:]
    return files


def tool(name):
    path = VIVADO_BIN / name
    return str(path) if path.exists() else (shutil.which(name) or name)


def run(cmd, cwd, log, timeout):
    """Run a tool, store its combined output, and fail on a nonzero exit."""
    result = subprocess.run(
        [str(part) for part in cmd], cwd=cwd, text=True,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout,
    )
    Path(log).write_text(result.stdout, encoding="utf-8")
    if result.returncode:
        raise RuntimeError(f"{cmd[0]} exited with {result.returncode}. See {log}\n{result.stdout[-2000:]}")
    return result.stdout


def relpath(path):
    """Path relative to rv32i_soc for reporting."""
    try:
        return str(Path(path).resolve().relative_to(ROOT))
    except ValueError:
        return str(path)

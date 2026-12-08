#!/usr/bin/env python3
"""Run the SystemVerilog regression and clock-level equivalence outside the gate.

One XSim snapshot per test holds three implementations side by side:
  - the SystemVerilog design listed in fourier/rtl/rtl.f,
  - the board-verified Verilog reference (reference/verilog_2026-09/rtl), renamed *_ref,
  - during the migration, the VHDL design with each migrated entity renamed *_vhd.
The SystemVerilog code is elaborated without --relax; the reference copies get the
same `timescale as the SystemVerilog files.  Simulation only: no synthesis,
implementation or hardware measurement, and no official PASS marker is touched.
"""
from datetime import datetime, timezone
from pathlib import Path
import argparse
import hashlib
import json
import re
import shutil
import subprocess
import sys
import tempfile

from run_vhdl_validation import VHDL_ORDER, VIVADO_BIN
import generate_constants

ROOT = Path(__file__).resolve().parents[1]
RTL_LIST = ROOT / 'fourier/rtl/rtl.f'
REFERENCE_RTL = ROOT / 'reference/verilog_2026-09/rtl'
TIMESCALE = '`timescale 1ns/1ps\n'
TESTS = {
    'tb_reset_sync': 'ip/reset_sync/tb/tb_reset_sync.sv',
    'tb_reset_sync_equivalence': 'fourier/tb/equivalence/tb_reset_sync_equivalence.sv',
    'tb_mac': 'fourier/tb/unit/tb_mac.sv',
    'tb_mac_pe_equivalence': 'fourier/tb/equivalence/tb_mac_pe_equivalence.sv',
    'tb_npu_2pe': 'fourier/tb/unit/tb_npu_2pe.sv',
    'tb_npu_2pe_equivalence': 'fourier/tb/equivalence/tb_npu_2pe_equivalence.sv',
    'tb_fft64_features': 'fourier/tb/unit/tb_fft64_features.sv',
    'tb_fft64_features_equivalence': 'fourier/tb/equivalence/tb_fft64_features_equivalence.sv',
    'tb_vibration_core': 'fourier/tb/unit/tb_vibration_core.sv',
    'tb_vibration_core_equivalence': 'fourier/tb/equivalence/tb_vibration_core_equivalence.sv',
    'tb_mpu_reg_spi': 'fourier/tb/unit/tb_mpu_reg_spi.sv',
    'tb_mpu_reg_spi_equivalence': 'fourier/tb/equivalence/tb_mpu_reg_spi_equivalence.sv',
    'tb_axi_vibration_top': 'fourier/tb/unit/tb_axi_vibration_top.sv',
    'tb_axi_vibration_top_equivalence': 'fourier/tb/equivalence/tb_axi_vibration_top_equivalence.sv',
    'tb_encoder_quadrature': 'fourier/tb/unit/tb_encoder_quadrature.sv',
    'tb_encoder_quadrature_equivalence': 'fourier/tb/equivalence/tb_encoder_quadrature_equivalence.sv',
    'tb_unsigned_divider': 'fourier/tb/unit/tb_unsigned_divider.sv',
    'tb_unsigned_divider_equivalence': 'fourier/tb/equivalence/tb_unsigned_divider_equivalence.sv',
    'tb_encoder_speed_hybrid': 'fourier/tb/unit/tb_encoder_speed_hybrid.sv',
    'tb_encoder_speed_hybrid_equivalence': 'fourier/tb/equivalence/tb_encoder_speed_hybrid_equivalence.sv',
}
FAILURE = re.compile(r'TEST FAIL|FATAL|^ERROR:|^Error:', re.M)


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def design_files():
    files = []
    for line in RTL_LIST.read_text(encoding='utf-8').splitlines():
        entry = line.split('//', 1)[0].strip()
        if entry:
            files.append(ROOT / entry)
    return files


def declared_names(paths, pattern):
    names = set()
    for path in paths:
        names.update(name.lower() for name in re.findall(pattern, path.read_text(encoding='utf-8'),
                                                         re.M | re.I))
    return names


def renamed_copies(paths, names, suffix, folder, header='', flags=0):
    """Copy sources into folder, appending suffix to every listed design-unit name."""
    folder.mkdir(parents=True, exist_ok=True)
    pattern = None
    if names:
        alternatives = '|'.join(map(re.escape, sorted(names, key=len, reverse=True)))
        pattern = re.compile(r'\b(' + alternatives + r')\b', flags)
    copies = []
    for path in paths:
        text = path.read_text(encoding='utf-8')
        if pattern:
            text = pattern.sub(lambda match: match.group(0) + suffix, text)
        copy = folder / path.name
        copy.write_text(header + text, encoding='utf-8')
        copies.append(copy)
    return copies


def run(command, folder, log):
    result = subprocess.run([str(x) for x in command], cwd=folder, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    log.write_text(result.stdout, encoding='utf-8')
    if result.returncode or 'ERROR:' in result.stdout or 'FATAL' in result.stdout:
        raise RuntimeError(f'{Path(command[0]).name} failed; inspect {log}\n{result.stdout[-4000:]}')
    return result.stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--test', action='append', choices=TESTS,
                        help='Run only the named test (may be repeated). Default: all tests.')
    args = parser.parse_args()
    for executable in ('xvhdl', 'xvlog', 'xelab', 'xsim'):
        if not (VIVADO_BIN / executable).is_file():
            raise SystemExit(f'Missing Vivado tool: {VIVADO_BIN / executable}')

    # The generated SystemVerilog constants must match config/constants.json before anything compiles.
    # Agreement with the hand-written firmware values is the gate's check, not the simulation's.
    problems = generate_constants.check(firmware=False)
    if problems:
        raise RuntimeError('generated constants are stale:\n' + '\n'.join(problems))

    design = design_files()
    reference = sorted(REFERENCE_RTL.glob('*.v'))
    vhdl = [ROOT / p for p in VHDL_ORDER]
    tests = [ROOT / p for p in TESTS.values()]
    data = sorted((ROOT / 'data').glob('*.mem'))
    constants = [generate_constants.SOURCE, Path(generate_constants.__file__).resolve()]
    inputs = [Path(__file__).resolve(), RTL_LIST, *constants, *design, *reference, *vhdl, *tests, *data]
    before = {p.relative_to(ROOT).as_posix(): sha256(p) for p in inputs}

    sv_modules = declared_names(design, r'^\s*module\s+(\w+)')
    reference_modules = declared_names(reference, r'^\s*module\s+(\w+)')
    vhdl_entities = declared_names(vhdl, r'^\s*entity\s+(\w+)\s+is')
    migrated = sv_modules & vhdl_entities

    build = ROOT / 'build/sv_validation'
    build.mkdir(parents=True, exist_ok=True)
    folder = Path(tempfile.mkdtemp(prefix='run_', dir=build))
    print(f'XSim work directory: {folder}', flush=True)
    for path in data:
        shutil.copyfile(path, folder / path.name)

    reference_copies = renamed_copies(reference, reference_modules, '_ref', folder / 'reference', TIMESCALE)
    vhdl_copies = renamed_copies(vhdl, migrated, '_vhd', folder / 'vhdl', flags=re.I)
    run([VIVADO_BIN / 'xvhdl', '--2008', '--work', 'xil_defaultlib', *vhdl_copies], folder, folder / 'xvhdl.log')
    run([VIVADO_BIN / 'xvlog', '-sv', '--work', 'xil_defaultlib', *reference_copies, *design, *tests],
        folder, folder / 'xvlog.log')

    results = {}
    for name in args.test or TESTS:
        run([VIVADO_BIN / 'xelab', 'xil_defaultlib.' + name, '-s', name + '_sv'], folder, folder / (name + '_elab.log'))
        output = run([VIVADO_BIN / 'xsim', name + '_sv', '-runall', '-log', name + '_xsim.log'],
                     folder, folder / (name + '_console.log'))
        marker = 'TEST PASS ' + name
        if marker not in output or FAILURE.search(output):
            raise RuntimeError(f'{name} did not pass; inspect {folder / (name + "_console.log")}')
        results[name] = next(line.strip() for line in output.splitlines() if marker in line)
        print(results[name], flush=True)

    after = {p.relative_to(ROOT).as_posix(): sha256(p) for p in inputs}
    if before != after:
        raise RuntimeError('Source or Golden data changed while the simulation was running.')
    report = {
        'timestamp_utc': datetime.now(timezone.utc).isoformat(timespec='seconds'),
        'tool': 'Vivado/XSim 2024.2 (xvlog -sv, xvhdl --2008, xelab without --relax)',
        'status': 'PASS',
        'note': 'Simulation only, outside the gate; no synthesis, implementation, or hardware measurements.',
        'sv_modules': sorted(sv_modules), 'vhdl_renamed': sorted(migrated),
        'tests': results, 'source_sha256': before,
    }
    (folder / 'validation.json').write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
    print(f'PASS: {len(results)} checks. Evidence: {folder / "validation.json"}')


if __name__ == '__main__':
    try:
        main()
    except (OSError, RuntimeError) as exc:
        print(f'SystemVerilog regression failed: {exc}', file=sys.stderr)
        sys.exit(1)

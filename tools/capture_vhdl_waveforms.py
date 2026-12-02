#!/usr/bin/env python3
"""Record real XSim WDB/VCD files from representative current VHDL tests.

Writes into an isolated build folder. Original measurements, snapshots and gate
markers are preserved. GUI screenshots can then open the generated WDB files.
"""
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import shutil
import subprocess

from run_vhdl_validation import ROOT, VHDL_ORDER, VIVADO_BIN

WORK = ROOT / 'build/portfolio_capture_2026-12-03/simulation'
TESTS = {
    'tb_fft_npu_native_vhdl': 'fourier/tb_vhdl/tb_fft_npu_native_vhdl.vhd',
    'tb_safety_supervisor': 'fourier/tb_vhdl/tb_safety_supervisor.sv',
    'tb_axi': 'fourier/tb_vhdl/tb_axi.sv',
    'tb_spi': 'fourier/tb_vhdl/tb_spi.sv',
    'tb_pwm_scope_vhdl': 'fourier/tb_vhdl/tb_pwm_scope_vhdl.vhd',
}


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def execute(arguments, log):
    result = subprocess.run([str(value) for value in arguments], cwd=WORK,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    log.write_text(result.stdout)
    if result.returncode or 'ERROR:' in result.stdout or 'FATAL' in result.stdout:
        raise RuntimeError(f'Command failed; inspect {log}:\n{result.stdout[-4000:]}')
    return result.stdout


def main():
    WORK.mkdir(parents=True, exist_ok=True)
    sources = [ROOT / name for name in VHDL_ORDER] + [ROOT / name for name in TESTS.values()]
    sources += sorted((ROOT / 'data').glob('*.mem'))
    hashes = {str(path.relative_to(ROOT)): sha256(path) for path in sources}
    for path in (ROOT / 'data').glob('*.mem'):
        shutil.copy2(path, WORK / path.name)
    execute([VIVADO_BIN / 'xvhdl', '--2008', '--work', 'xil_defaultlib',
             *(ROOT / name for name in VHDL_ORDER),
             *(ROOT / name for name in TESTS.values() if name.endswith('.vhd'))], WORK / 'xvhdl.log')
    execute([VIVADO_BIN / 'xvlog', '-sv', '--work', 'xil_defaultlib',
             *(ROOT / name for name in TESTS.values() if name.endswith('.sv'))], WORK / 'xvlog.log')
    results = {}
    for test in TESTS:
        snapshot = test + '_capture'
        execute([VIVADO_BIN / 'xelab', '--debug', 'all', 'xil_defaultlib.' + test,
                 '-s', snapshot], WORK / (test + '_elab.log'))
        script = WORK / (test + '_record.tcl')
        script.write_text(f'log_wave -r /\nopen_vcd {{{WORK / (test + ".vcd")}}}\n'
                          f'log_vcd /{test}/*\nrun all\nclose_vcd\nquit\n')
        output = execute([VIVADO_BIN / 'xsim', snapshot, '-tclbatch', script,
                          '-wdb', WORK / (test + '.wdb'), '-log', test + '_xsim.log'],
                         WORK / (test + '_console.log'))
        assert 'TEST PASS ' + test in output and 'TEST FAIL' not in output, test
        results[test] = next(line for line in output.splitlines() if 'TEST PASS ' + test in line)
        print(results[test], flush=True)
    assert all(sha256(ROOT / name) == expected for name, expected in hashes.items())
    report = dict(status='PASS', timestamp_utc=datetime.now(timezone.utc).isoformat(),
                  tool='Vivado/XSim 2024.2', scope='Current VHDL RTL simulation, no board acquisition',
                  tests=results, source_sha256=hashes,
                  waves={test: {suffix: sha256(WORK / (test + '.' + suffix))
                                for suffix in ['wdb', 'vcd']} for test in TESTS})
    (WORK / 'validation.json').write_text(json.dumps(report, indent=2) + '\n')
    print(f'PASS: {len(TESTS)} representative tests; WDB/VCD recorded from XSim')


if __name__ == '__main__':
    main()

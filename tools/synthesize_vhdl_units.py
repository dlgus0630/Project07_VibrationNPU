#!/usr/bin/env python3
"""Synthesize the current VHDL accelerator/motor units in an isolated directory."""
from pathlib import Path
import hashlib
import json
import shutil
import subprocess
from datetime import datetime, timezone
from run_vhdl_validation import ROOT, VHDL_ORDER, VIVADO_BIN


def main():
    folder = ROOT / 'build/portfolio_capture_2026-12-03/synthesis'
    folder.mkdir(parents=True, exist_ok=True)
    sources = [ROOT / name for name in VHDL_ORDER] + sorted((ROOT / 'data').glob('*.mem'))
    hashes = {str(path.relative_to(ROOT)): hashlib.sha256(path.read_bytes()).hexdigest() for path in sources}
    for path in (ROOT / 'data').glob('*.mem'):
        shutil.copy2(path, folder / path.name)
    lines = ['set_param general.maxThreads 2']
    lines += ['read_vhdl -vhdl2008 {' + str(ROOT / name) + '}' for name in VHDL_ORDER]
    for top in ['axi_vibration_top', 'fourier_motor_control']:
        lines += [f'synth_design -top {top} -part xc7z020clg400-1 -mode out_of_context',
                  f'write_checkpoint -force {{{folder / (top + ".dcp")}}}',
                  f'report_utilization -file {{{folder / (top + "_utilization.rpt")}}}',
                  f'report_utilization -hierarchical -file {{{folder / (top + "_hierarchy.rpt")}}}',
                  'close_design']
    script = folder / 'synthesize.tcl'
    script.write_text('\n'.join(lines) + '\n')
    process = subprocess.run([str(VIVADO_BIN / 'vivado'), '-mode', 'batch', '-source', str(script),
                              '-log', 'synthesis.log', '-journal', 'synthesis.jou'], cwd=folder,
                             text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    (folder / 'console.log').write_text(process.stdout)
    completed = process.stdout.count('synth_design completed successfully') == 2
    outputs_exist = all((folder / (name + suffix)).is_file()
                        for name in ['axi_vibration_top', 'fourier_motor_control']
                        for suffix in ['.dcp', '_utilization.rpt'])
    # The recorded run returned 143 after normal Tcl shutdown. Preserve that
    # status and require both completed synth commands and their output files.
    launcher_ok = process.returncode == 0 or (process.returncode == 143 and completed and outputs_exist)
    if not launcher_ok or not completed or not outputs_exist or 'ERROR:' in process.stdout:
        raise RuntimeError('Synthesis failed; inspect ' + str(folder / 'console.log'))
    assert all(hashlib.sha256((ROOT / name).read_bytes()).hexdigest() == sha for name, sha in hashes.items())
    report = dict(status='PASS', timestamp_utc=datetime.now(timezone.utc).isoformat(),
                  part='xc7z020clg400-1', mode='out_of_context',
                  launcher_returncode=process.returncode,
                  completed_synthesis_commands=2, source_sha256=hashes)
    (folder / 'validation.json').write_text(json.dumps(report, indent=2) + '\n')
    print('PASS: current VHDL accelerator and motor synthesized out of context')


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
"""Run VHDL migration checks without touching the original build or PASS markers.

Requires Vivado/XSim 2024.2 and mixed-language simulation.  The Verilog RTL is
used solely as a side-by-side reference; original source/data are never edited.
Elaboration, simulation, judging and validation.json come from sim_runner.py;
every run, passing or not, leaves validation.json and the logs in its folder.
"""
from pathlib import Path
import argparse
import re
import shutil
import sys

from sim_runner import VIVADO_BIN, Test
import sim_runner

ROOT = Path(__file__).resolve().parents[1]
VHDL_ORDER = [
    'fourier/vhdl/vibration_types.vhd', 'fourier/vhdl/vibration_regs.vhd',
    'common/reset_sync.vhd', 'fourier/vhdl/input_sync_rtl.vhd',
    'fourier/vhdl/mac_pe_rtl.vhd', 'fourier/vhdl/fault_latch_rtl.vhd',
    'fourier/vhdl/safety_supervisor_rtl.vhd', 'fourier/vhdl/unsigned_divider_rtl.vhd',
    'fourier/vhdl/pwm_period_rtl.vhd', 'fourier/vhdl/mpu_spi_fsm.vhd',
    'fourier/vhdl/fft64_features_fsm.vhd', 'fourier/vhdl/npu_2pe_fsm.vhd',
    'fourier/vhdl/vibration_core_fsm.vhd', 'fourier/vhdl/pid_controller_fsm.vhd',
    'fourier/vhdl/encoder_quadrature_rtl.vhd', 'fourier/vhdl/encoder_speed_rtl.vhd',
    'fourier/vhdl/motor_run_control_rtl.vhd',
    'fourier/vhdl/fourier_motor_struct.vhd', 'fourier/vhdl/fourier_motor_control.vhd',
    'fourier/vhdl/axi_registers_rtl.vhd',
    'fourier/vhdl/axi_vibration_struct.vhd', 'fourier/vhdl/axi_vibration_top.vhd',
]
# Wall-clock limits in seconds, Test(path, elab_s, sim_s): max(60, ceil(5 x slowest of
# 3 measured runs)); see docs/evidence/f2_stage1_2026-12-11.
TESTS = {
    'tb_fft_npu_vhdl': Test('fourier/tb_vhdl/tb_fft_npu_vhdl.sv', 60, 60),
    'tb_mac': Test('fourier/tb_vhdl/tb_mac.sv', 60, 60),
    'tb_core': Test('fourier/tb_vhdl/tb_core.sv', 60, 60),
    'tb_axi': Test('fourier/tb_vhdl/tb_axi.sv', 60, 60),
    'tb_spi': Test('fourier/tb_vhdl/tb_spi.sv', 60, 60),
    'tb_fault_latch': Test('fourier/tb_vhdl/tb_fault_latch.sv', 60, 60),
    'tb_safety_supervisor': Test('fourier/tb_vhdl/tb_safety_supervisor.sv', 60, 60),
    'tb_core_equivalence': Test('fourier/tb_vhdl/tb_core_equivalence.sv', 60, 60),
    'tb_pid_equivalence': Test('fourier/tb_vhdl/tb_pid_equivalence.sv', 60, 60),
    'tb_motor_equivalence': Test('fourier/tb_vhdl/tb_motor_equivalence.sv', 60, 60),
    'tb_reset_sync_vhdl': Test('fourier/tb_vhdl/tb_reset_sync_vhdl.vhd', 60, 60),
    'tb_mac_pe_vhdl': Test('fourier/tb_vhdl/tb_mac_pe_vhdl.vhd', 60, 60),
    'tb_fft_npu_native_vhdl': Test('fourier/tb_vhdl/tb_fft_npu_native_vhdl.vhd', 60, 60),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--test', action='append', choices=TESTS,
                        help='Run only the named test (may be repeated). Default: all tests. '
                             'A partial run is recorded as INCOMPLETE.')
    parser.add_argument('--fail-fast', action='store_true',
                        help='Stop at the first test that does not pass; the rest are recorded as SKIP.')
    args = parser.parse_args()
    sim_runner.check_tools()
    # Board-verified Verilog (2026-09), kept only as the clock-level reference.
    verilog = sorted((ROOT / 'reference/verilog_2026-09/rtl').glob('*.v'))
    inputs = [Path(__file__).resolve(), Path(sim_runner.__file__).resolve()] + [ROOT / p for p in VHDL_ORDER]
    inputs += verilog + [ROOT / test.path for test in TESTS.values()]
    inputs += sorted((ROOT / 'data').glob('*.mem'))
    before = sim_runner.hash_inputs(inputs)
    folder = sim_runner.new_run_folder('build/vhdl_validation')
    for path in (ROOT / 'data').glob('*.mem'):
        shutil.copyfile(path, folder / path.name)
    # Give every baseline entity a unique name so both implementations can
    # coexist in one simulation and receive identical stimuli on each clock.
    names = [path.stem for path in verilog]
    pattern = re.compile(r'\b(' + '|'.join(map(re.escape, sorted(names, key=len, reverse=True))) + r')\b')
    ref_files = []
    for path in verilog:
        out = folder / (path.stem + '_ref.v')
        # XSim requires matching time units when a Verilog and VHDL design
        # share a snapshot. The RTL is synchronous and has no delay literals.
        out.write_text('`timescale 1ns/1ps\n' +
                       pattern.sub(lambda m: m.group(0) + '_ref', path.read_text(encoding='utf-8')),
                       encoding='utf-8')
        ref_files.append(out)
    hdl_sources = [ROOT / p for p in VHDL_ORDER] + verilog + [ROOT / test.path for test in TESTS.values()]
    missing = sim_runner.missing_data_files(hdl_sources, folder)
    if missing:
        setup_status, setup_reason, compile_logs = 'SIM_ERROR', 'data files missing: ' + ', '.join(missing), {}
    else:
        setup_status, setup_reason, compile_logs = sim_runner.compile_sources([
            ([VIVADO_BIN / 'xvhdl', '--2008', '--work', 'xil_defaultlib',
              *(ROOT / p for p in VHDL_ORDER),
              *(ROOT / test.path for test in TESTS.values() if Path(test.path).suffix == '.vhd')], 'xvhdl.log'),
            ([VIVADO_BIN / 'xvlog', '-sv', '--work', 'xil_defaultlib', *ref_files,
              *(ROOT / test.path for test in TESTS.values() if Path(test.path).suffix != '.vhd')], 'xvlog.log'),
        ], folder)
    if setup_status:
        results = sim_runner.skip_all(TESTS, f'not run: {setup_reason}')
    else:
        results = sim_runner.run_tests(TESTS, args.test or list(TESTS), folder, '_vhdl', args.fail_fast)
    after = sim_runner.hash_inputs(inputs)
    report = sim_runner.make_report('tools/run_vhdl_validation.py', results, before, after,
                                    setup_status, setup_reason, compile_logs, folder)
    return sim_runner.finish(folder, report, 'VHDL validation')


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, RuntimeError) as exc:
        print(f'VHDL validation failed: {exc}', file=sys.stderr)
        sys.exit(1)

#!/usr/bin/env python3
"""Compare archived real Vivado BDs and the generated ILA entity header."""
import json
import re
from pathlib import Path

FOLDER = Path(__file__).resolve().parent


def main():
    baseline = json.loads((FOLDER / 'baseline_system.bd').read_text())['design']
    debug = json.loads((FOLDER / 'system_ila.bd').read_text())['design']

    # Preserve all original logic, external ports, buses and address allocation.
    for section in ['ports', 'interface_ports', 'interface_nets', 'addressing']:
        assert baseline[section] == debug[section], section
    original_cells = {name: value for name, value in debug['components'].items()
                      if name != 'ila_pwm'}
    assert original_cells == baseline['components']
    original_nets = {}
    for name, value in debug['nets'].items():
        original_nets[name] = {
            **value,
            'ports': [port for port in value['ports'] if not port.startswith('ila_pwm/')],
        }
    assert original_nets == baseline['nets']

    # Check the actual generated HDL widths as well as the requested IP settings.
    widths = [1, 1, 1, 1, 1, 2, 8, 13, 1, 1, 1, 1]
    parameters = debug['components']['ila_pwm']['parameters']
    assert parameters['C_MONITOR_TYPE']['value'] == 'Native'
    assert parameters['C_DATA_DEPTH']['value'] == '16384'
    assert parameters['C_NUM_OF_PROBES']['value'] == '12'
    assert parameters['C_EN_STRG_QUAL']['value'] == '0'
    for index, width in enumerate(widths):
        assert int(parameters[f'C_PROBE{index}_WIDTH']['value']) == width

    entity = (FOLDER / 'generated_ila_ports.txt').read_text()
    declarations = re.findall(
        r'probe(\d+)\s*:\s*IN STD_LOGIC_VECTOR\((\d+) DOWNTO (\d+)\)', entity)
    actual_widths = {int(index): int(left) - int(right) + 1
                     for index, left, right in declarations}
    assert actual_widths == dict(enumerate(widths))
    assert sum(actual_widths.values()) == 32

    print('PASS: original logic, ports, buses, addresses and 47 functional nets preserved')
    print('PASS: Native ILA, 12 actual HDL probe ports / 32 bits / 16384 samples')


if __name__ == '__main__':
    main()

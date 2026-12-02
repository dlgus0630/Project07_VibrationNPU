#!/usr/bin/env python3
"""Check public MATLAB signatures, output names and Simulink connections after refactoring."""
import hashlib
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
EVIDENCE = ROOT / 'docs/evidence/matlab_modules_2026-12-03'
BASELINE = EVIDENCE / 'before'


def signature(text):
    match = re.search(r'^function\s+(?:(\[[^\n]*?\]|\w+)\s*=\s*)?(\w+)\(([^\n]*)\)', text, re.M)
    assert match
    output = match[1]
    return dict(name=match[2], inputs=len([x for x in match[3].split(',') if x.strip()]),
                outputs=0 if not output else len(output.strip('[]').split(',')))


def model_connections(text):
    return sorted(re.findall(r"(?:wire|line)\(\w+,\s*'([^']+)',\s*'([^']+)'", text))


def main():
    report = {'status': 'PASS', 'public_interfaces': [], 'model_connections': {},
              'output_file_names': {}, 'source_sha256': {}}
    original_hashes = json.loads((EVIDENCE / 'before_sha256.json').read_text())
    for name, expected in original_hashes.items():
        old_path = BASELINE / name
        new_path = ROOT / name
        assert hashlib.sha256(old_path.read_bytes()).hexdigest() == expected, name
        old = old_path.read_text()
        new = new_path.read_text()
        assert signature(old) == signature(new), f'Public signature changed: {name}'
        report['public_interfaces'].append(name)
        old_outputs = sorted(set(re.findall(r"'([^'\n]+\.(?:csv|mat|png|fig|slx))'", old)))
        new_outputs = sorted(set(re.findall(r"'([^'\n]+\.(?:csv|mat|png|fig|slx))'", new)))
        assert old_outputs == new_outputs, f'Output filenames changed: {name}'
        report['output_file_names'][name] = old_outputs
        if name.endswith(('build_measured_models.m', 'build_research_model.m', 'build_model.m')):
            assert model_connections(old) == model_connections(new), name
            old_charts = sorted(re.findall(r"chart\(\w+,\s*'([^']+)'", old))
            new_charts = sorted(re.findall(r"chart\(\w+,\s*'([^']+)'", new))
            assert old_charts == new_charts, name
            report['model_connections'][name] = {'literal_wires': len(model_connections(new)),
                                                 'named_function_blocks': old_charts}
        report['source_sha256'][name] = hashlib.sha256(new_path.read_bytes()).hexdigest()
    old = (BASELINE / 'matlab/measured/analyze_measured_vibration.m').read_text()
    position = old.index("'PredictedClass', 'F1'")
    start = old.rfind("'VariableNames',", 0, position)
    end = old.index('});', position)
    expected_columns = re.findall(r"'([^']+)'", old[start:end])[1:]
    new = (ROOT / 'matlab/measured/analyze_measured_vibration.m').read_text()
    start = new.index('function metrics = vibration_window_table')
    end = new.index('\nend\n', start)
    actual_columns = re.findall(r'^\s*metrics\.(\w+)\s*=', new[start:end], re.M)
    assert actual_columns == expected_columns, (actual_columns, expected_columns)
    report['vibration_window_columns'] = actual_columns
    output = ROOT / 'reports/matlab_interfaces.json'
    output.write_text(json.dumps(report, indent=2) + '\n')
    print(f'PASS {len(original_hashes)} public interfaces/output filename sets; '
          f'{len(actual_columns)} window columns; 3 model connection manifests')


if __name__ == '__main__':
    main()

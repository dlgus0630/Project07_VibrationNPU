#!/usr/bin/env python3
"""Compare modular MATLAB code with its saved predecessor using GNU Octave.

The checks execute numerical functions and generated block code. MATLAB graphics,
file import through MATLAB tables, and Simulink execution are separate checks.
"""
import argparse
import csv
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

import numpy as np
from scipy.io import savemat

ROOT = Path(__file__).resolve().parents[1]
BASELINE = ROOT / 'docs/evidence/matlab_modules_2026-12-03/before'
WORK = ROOT / 'build/matlab_modules_2026-12-03/check'


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def quote(path):
    return "'" + str(path).replace("'", "''") + "'"


def alias_function(relative, alias, destination):
    source = (BASELINE / relative).read_text()
    original = Path(relative).stem
    source = re.sub(r'\b' + original + r'\b', alias, source, count=1)
    if original == 'vib3d_classify':
        source = source.replace('vib3d_supervisor_step(', 'supervisor_before(')
    (destination / (alias + '.m')).write_text(source)


def extract_local(source, name, alias):
    match = re.search(r'^function [^\n]*\b' + name + r'\(', source, re.M)
    assert match, name
    tail = source[match.start():]
    end = re.search(r'\nfunction ', tail)
    if end:
        tail = tail[:end.start()]
    return re.sub(r'\b' + name + r'\b', alias, tail, count=1)


def prepare_baseline():
    for name, alias in [
        ('vib3d_parameters', 'parameters_before'),
        ('vib3d_plant_matrices', 'plant_before'),
        ('vib3d_excitation', 'excitation_before'),
        ('vib3d_spectral', 'spectral_before'),
        ('vib3d_classify', 'classify_before'),
        ('vib3d_supervisor_step', 'supervisor_before'),
    ]:
        alias_function('matlab/research/' + name + '.m', alias, WORK)
    # MATLAB Function source is extracted from the actual old/new builders.
    for suffix, folder in [('before', BASELINE), ('after', ROOT)]:
        measured = (folder / 'matlab/measured/build_measured_models.m').read_text()
        if suffix == 'before':
            start = measured.index("script = sprintf(['function q=fcn(raw,dt)")
            end = measured.index(';\n', start) + 1
            expression = measured[start:end]
            factory = 'function script = make_quality_before()\n' + expression + '\nend\n'
            (WORK / 'make_quality_before.m').write_text(factory)
        research = (folder / 'matlab/research/build_research_model.m').read_text()
        for fragment, label in [('function [frame,valid]', 'frame'), ('function raw=fcn(a)', 'sensor')]:
            position = research.index(fragment)
            start = research.rfind('script = sprintf(', 0, position)
            end = research.index(';\n', position) + 1
            factory_name = f'make_{label}_{suffix}'
            factory = f'function script = {factory_name}(parameters)\np = parameters;\n'
            factory += research[start:end] + '\nend\n'
            (WORK / (factory_name + '.m')).write_text(factory)
        animation = (folder / 'matlab/research/animate_vibration_3d.m').read_text()
        for name in ['rotation_zyx', 'spring_curve']:
            alias = name + '_' + suffix
            (WORK / (alias + '.m')).write_text(extract_local(animation, name, alias))
    analyzer = (BASELINE / 'matlab/measured/analyze_measured_motor.m').read_text()
    start = analyzer.index('        Samples(k) =')
    end = analyzer.index('        fig = figure', start)
    body = analyzer[start:end].replace('height(T)', 'numel(T.time_s)')
    for name in ['Samples', 'CounterSpanNominal_s', 'MissingCounterSamples',
                 'TrackingSamples', 'TrackingRMSE_rpm', 'TrackingMAE_rpm',
                 'RPMMinimum', 'RPMMaximum', 'DutyMean_percent', 'DutyMaximum_percent',
                 'DutySaturatedSamples', 'FaultSamples', 'DisabledSamples']:
        body = re.sub(r'\b' + name + r'\(k\)', 'metrics.' + name, body)
    body = ('function metrics = motor_metrics_before(r)\nT = r.table;\n'
            'metrics.TrackingRMSE_rpm = NaN;\nmetrics.TrackingMAE_rpm = NaN;\n' + body + '\nend\n')
    (WORK / 'motor_metrics_before.m').write_text(body)
    analyzer = (BASELINE / 'matlab/research/vib3d_analyze.m').read_text()
    body = analyzer[analyzer.index('    frequency = linspace('):analyzer.index('    frfTable =')]
    (WORK / 'frf_before.m').write_text(
        'function [frequency, H, axisIndex] = frf_before(p, plant)\n' + body + 'end\n')


def prepare_inputs():
    records = []
    motor_files = []
    for path in sorted((ROOT / 'artifacts/experiments').glob('*.csv')):
        if path.stem not in ['open_loop_identification', 'step_original_gains',
                             'step_candidate_gains', 'disturbance_2026-09-16_v4_final',
                             'disturbance_2026-09-16_v5_repeat']:
            continue
        with path.open(newline='') as stream:
            reader = csv.DictReader(stream)
            rows = list(reader)
        columns = {name: np.array([float(row[name]) for row in rows])[:, None]
                   for name in reader.fieldnames}
        records.append(dict(table=columns, missing_counter_samples=sum(np.diff(columns['sample'][:, 0]) - 1)))
        motor_files.append(path)
    manifest = json.loads((ROOT / 'data/dataset_source.json').read_text())
    frames = []
    intervals = []
    for run in manifest['source_runs']:
        path = ROOT / run['file']
        assert sha256(path) == run['sha256'], path
        with path.open(newline='') as stream:
            rows = list(csv.DictReader(stream))
        frames.extend(np.array([float(row['raw_x']) for row in rows]).reshape(-1, 64))
        intervals.extend(np.array([float(row['dt_us']) for row in rows]).reshape(-1, 64))
    savemat(WORK / 'inputs.mat', {'motor_records': np.array(records, dtype=object),
            'frames': np.array(frames), 'intervals': np.array(intervals)}, do_compression=True)
    return motor_files


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--runtime-config', type=Path)
    args = parser.parse_args()
    WORK.mkdir(parents=True, exist_ok=True)
    prepare_baseline()
    motor_files = prepare_inputs()
    paths = [*ROOT.glob('*.m'), *(ROOT / 'matlab').rglob('*.m'), *BASELINE.rglob('*.m'),
             ROOT / 'tests/matlab/verify_matlab_modules.m', Path(__file__),
             ROOT / 'data/model.json', *motor_files]
    hashes = {str(path.relative_to(ROOT)): sha256(path) for path in paths}
    environment = os.environ.copy()
    if args.runtime_config:
        config = json.loads(args.runtime_config.read_text())
        executable = config['executable']
        environment.update(config.get('environment', {}))
    else:
        executable = shutil.which('octave-cli') or shutil.which('octave')
        if not executable:
            raise RuntimeError('GNU Octave is required.')
    expression = (f'addpath({quote(ROOT / "tests/matlab")}); '
                  f'verify_matlab_modules({quote(ROOT)}, {quote(WORK)});')
    process = subprocess.run([executable, '--no-init-file', '--no-site-file', '--quiet',
                              '--eval', expression], env=environment, text=True, capture_output=True)
    (WORK / 'execution.log').write_text(process.stdout + process.stderr)
    print(process.stdout, end='')
    if process.returncode:
        raise RuntimeError(process.stderr)
    for path in paths:
        assert sha256(path) == hashes[str(path.relative_to(ROOT))], path
    counts = json.loads((WORK / 'counts.json').read_text())
    runtime_version = subprocess.check_output(
        [executable, '--version'], env=environment, text=True).splitlines()[0]
    report = dict(status='PASS', timestamp_utc=datetime.now(timezone.utc).isoformat(),
                  runtime=runtime_version, checks=counts,
                  matlab_simulink_graphics_executed=False, source_sha256=hashes)
    output = ROOT / 'reports/matlab_modules.json'
    output.write_text(json.dumps(report, indent=2) + '\n')
    print('MATLAB MODULE EQUIVALENCE PASS')


if __name__ == '__main__':
    main()

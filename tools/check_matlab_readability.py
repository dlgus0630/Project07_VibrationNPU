#!/usr/bin/env python3
"""Execute the original/readable .m functions and compare their numerical results.

Requires NumPy, SciPy, and MATLAB or GNU Octave. This check never runs Simulink
or writes a MATLAB build gate. Generated boundary vectors are software tests.
"""
import argparse
import csv
from datetime import datetime, timezone
import hashlib
from itertools import islice
import json
import os
from pathlib import Path
import random
import re
import shutil
import subprocess

import numpy as np
from scipy.io import savemat

from check_golden_equivalence import directed_frames, random_frames, recorded_frames
from model import fft64, features, npu

ROOT = Path(__file__).resolve().parents[1]
BASELINE = ROOT / 'docs/evidence/matlab_readability_2026-12-02/before'
WORK = ROOT / 'build/matlab_readability/check'


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def matlab_quote(value):
    return "'" + str(value).replace("'", "''") + "'"


def prepare_baseline():
    for name, alias in [('fft64_fixed', 'fft64_before'), ('npu_int8', 'npu_before')]:
        source = (BASELINE / 'matlab' / (name + '.m')).read_text()
        source = re.sub(r'\b' + name + r'\b', alias, source, count=1)
        (WORK / (alias + '.m')).write_text(source)
    source = (BASELINE / 'matlab/measured/analyze_measured_vibration.m').read_text()
    preparation = source[source.index('N = double('):source.index('results = struct([]);')]
    arithmetic = source[source.index('    dc = mean(x,2);'):source.index('    featureSaturation =')]
    fields = {
        'frequency_hz': 'frequency', 'psd_counts2_per_hz': 'psd', 'dc': 'dc',
        'ac_rms': 'acRMS', 'raw_rms': 'rawRMS', 'peak_ac': 'peakAC',
        'crest_factor': 'crest', 'adc_saturation': 'adcSaturation',
        'peak_frequency': 'peakFrequency', 'intervals': 'intervals',
        'mean_dt': 'meanDt', 'std_dt': 'stdDt', 'max_jitter': 'maxJitter',
        'frame_duration': 'frameDuration', 'host_elapsed': 'hostElapsed',
        'frame_gap': 'frameGap',
    }
    preparation = preparation.replace('double(dataset.manifest.samples_per_window)', 'size(run.raw,2)')
    body = 'function signals = analyze_recorded_before(run, fs)\nx = run.raw;\n'
    body += preparation + arithmetic
    body += '\n'.join(f'signals.{field} = {variable};' for field, variable in fields.items())
    (WORK / 'analyze_recorded_before.m').write_text(body + '\nend\n')


def prepare_inputs():
    manifest = json.loads((ROOT / 'data/dataset_source.json').read_text())
    model = json.loads((ROOT / 'data/model.json').read_text())
    with (ROOT / 'data/cases.csv').open(newline='') as stream:
        fixtures = [(f'fixture/{index}', list(map(int, row)))
                    for index, row in enumerate(csv.reader(stream))]
    groups = {
        'existing_fixtures': fixtures,
        'recorded_windows': list(recorded_frames(manifest['source_runs'])),
        'directed_test_vectors': list(directed_frames()),
        'random_test_vectors': list(islice(random_frames(), 1000)),
    }
    frames = [samples for group in groups.values() for _, samples in group]
    expected = []
    for samples in frames:
        real, imag, _ = fft64(samples)
        feature = features(samples)
        hidden, logits, class_id = npu(feature, model)
        expected.append(real + imag + feature + hidden + logits + [class_id])

    runs = []
    for run in manifest['source_runs']:
        with (ROOT / run['file']).open(newline='') as stream:
            rows = list(csv.DictReader(stream))
        count = run['windows']
        intervals = np.array([float(row['dt_us']) for row in rows]).reshape(count, 64)
        raw = np.array([int(row['raw_x']) for row in rows], dtype=float).reshape(count, 64)
        host = np.array([float(rows[index * 64]['host_time_s']) for index in range(count)])[:, None]
        runs.append(dict(raw=raw, dt_us=intervals, host_time_s=host,
                         relative_sample_time_s=np.cumsum(intervals, axis=1) / 1e6))
    runs.append(dict(raw=np.full((1, 64), 16384.0), dt_us=np.array([[0] + [1000] * 63]),
                     host_time_s=np.array([[0.0]]),
                     relative_sample_time_s=np.arange(64, dtype=float)[None, :] / 1000))

    generator = random.Random(20261202)
    layer_models = []
    layer_features = []
    for index in range(32):
        layer_models.append(dict(
            w1=np.array([[generator.randint(-128, 127) for _ in range(4)] for _ in range(4)]),
            w2=np.array([[generator.randint(-128, 127) for _ in range(4)] for _ in range(2)]),
            b1=np.array([generator.randint(-100000, 100000) for _ in range(4)]),
            b2=np.zeros(2) if index == 0 else np.array([generator.randint(-100000, 100000) for _ in range(2)]),
            shift1=index % 9, shift2=index % 8))
        if index == 0:
            layer_models[-1]['w2'] = np.zeros((2, 4))  # Equal logits: class 0.
        layer_features.append([generator.randint(0, 127) for _ in range(4)])

    # A structured array loads as a MATLAB struct array, not a cell array.
    def struct_array(items):
        result = np.empty((1, len(items)), dtype=[(key, 'O') for key in items[0]])
        for index, item in enumerate(items):
            for key, value in item.items():
                result[key][0, index] = value
        return result

    layer_models = [{key: np.asarray(value, dtype=float) for key, value in item.items()}
                    for item in layer_models]
    savemat(WORK / 'inputs.mat', dict(frames=np.array(frames, dtype=float),
            expected=np.array(expected, dtype=float), recorded_runs=struct_array(runs),
            layer_models=struct_array(layer_models), layer_features=np.array(layer_features)),
            do_compression=True)
    return {name: len(group) for name, group in groups.items()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--runtime-config', type=Path,
                        help='JSON containing executable and environment for a local Octave runtime')
    args = parser.parse_args()
    WORK.mkdir(parents=True, exist_ok=True)
    manifest = json.loads((ROOT / 'data/dataset_source.json').read_text())
    inputs = [*BASELINE.rglob('*.m'), *ROOT.glob('*.m'), *(ROOT / 'matlab').rglob('*.m'),
              ROOT / 'tests/matlab/verify_readable_math.m', Path(__file__),
              ROOT / 'tools/model.py', ROOT / 'tools/check_golden_equivalence.py',
              ROOT / 'data/model.json', ROOT / 'data/cases.csv', ROOT / 'data/dataset_source.json',
              *(ROOT / 'data').glob('*.mem'),
              *(ROOT / run['file'] for run in manifest['source_runs'])]
    hashes = {str(path.relative_to(ROOT)): sha256(path) for path in inputs}
    prepare_baseline()
    counts = prepare_inputs()
    environment = os.environ.copy()
    if args.runtime_config:
        runtime = json.loads(args.runtime_config.read_text())
        executable = runtime['executable']
        environment.update(runtime.get('environment', {}))
    else:
        executable = shutil.which('octave-cli') or shutil.which('octave')
        if not executable:
            raise RuntimeError('GNU Octave is required; use MATLAB to run the generated .m check if preferred.')
    expression = (f"addpath({matlab_quote(ROOT / 'tests/matlab')}); "
                  f"verify_readable_math({matlab_quote(ROOT)}, {matlab_quote(WORK)});")
    command = [executable, '--no-init-file', '--no-site-file', '--quiet', '--eval', expression]
    result = subprocess.run(command, text=True, capture_output=True, env=environment)
    (WORK / 'execution.log').write_text(result.stdout + result.stderr)
    print(result.stdout, end='')
    if result.returncode:
        raise RuntimeError(result.stderr + '\n' + result.stdout)
    for path in inputs:
        assert sha256(path) == hashes[str(path.relative_to(ROOT))], path
    runtime_version = subprocess.check_output(
        [executable, '--version'], env=environment, text=True).splitlines()[0]
    report = dict(status='PASS', timestamp_utc=datetime.now(timezone.utc).isoformat(),
                  runtime=runtime_version, groups=counts, total_frames=sum(counts.values()),
                  compared_values_per_frame=139, adapter_and_batch_recorded_frames=360,
                  archived_mem_fixtures=20, layer_boundary_models=32,
                  diagnostic_statistics_runs=7, matlab_simulink_executed=False,
                  note='Actual .m arithmetic executed in GNU Octave; generated vectors are software tests.',
                  source_sha256=hashes)
    output = ROOT / 'reports/matlab_readability.json'
    output.parent.mkdir(exist_ok=True)
    output.write_text(json.dumps(report, indent=2) + '\n')
    print(f'MATLAB SOURCE EQUIVALENCE PASS: {sum(counts.values())} frames, 139 values each')


if __name__ == '__main__':
    main()

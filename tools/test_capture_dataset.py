#!/usr/bin/env python3
"""Offline regression tests for capture_dataset.py; no serial hardware required."""
import argparse
import csv
import json
import sys
import tempfile
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import capture_dataset as subject


def make_run(path, run_id, condition, base, rate=1000):
    label = 0 if condition == "normal" else 1
    rows = []
    for window in range(8):
        for index in range(64):
            rows.append({"run_id": run_id, "label": label, "condition": condition,
                         "window": window, "sample_index": index,
                         "raw_x": base + window * 100 + index,
                         "dt_us": 0 if index == 0 else 1_000_000 // rate,
                         "host_time_s": "1.0"})
    subject.atomic_csv(path, rows)
    subject.atomic_json(path.with_suffix(".json"), {
        "format_version": 1, "run_id": run_id, "condition": condition,
        "label": label, "sample_rate_hz": rate, "sensor": "MPU-6500",
        "axis": "X", "range_g": 2, "samples_per_window": 64,
        "windows": 8, "supply_v": 12.0, "motor_target_rpm": 40.0,
        "motor_duty_pct": None,
        "note": "test fixture", "capture_csv": path.name,
    })


class MockCaptureUart:
    def __init__(self, *intervals):
        self.intervals = iter(intervals)

    def __enter__(self):
        return self

    def __exit__(self, *_):
        return False

    def reset_input_buffer(self):
        self.lines = iter(())

    def write(self, command):
        if command == b"i":
            self.lines = iter([b"WHO_AM_I,0x70\n", b"SENSOR_MODEL,MPU-6500\n", b"SENSOR_READY,1\n"])
        else:
            assert command == b"d"
            intervals = next(self.intervals)
            self.lines = iter(f"SAMPLE,{index},{16384 + index},{dt}\n".encode()
                              for index, dt in enumerate(intervals))

    def readline(self):
        return next(self.lines)


def test_capture_timing(root):
    sample_250 = [0, 2800, 5200, *([3993] * 61)]
    sample_1000 = [0, 700, 1300, *([1000] * 61)]
    for frame, rate in [(sample_250, 250), (sample_1000, 1000)]:
        mixed = list(frame)
        mixed[24] = 1000 if rate == 250 else 3993
        args = subject.parser().parse_args(['capture', '--port', 'mock', '--condition', 'normal',
                                            '--run-id', str(rate), '--windows', '2', '--motor-duty-pct', '50',
                                            '--output', str(root / f'{rate}.csv')])
        uart = MockCaptureUart(frame, mixed, frame)
        with patch.dict(sys.modules, {'serial': SimpleNamespace(Serial=lambda *a, **kw: uart)}):
            subject.capture(args)
        run = subject.load_run(args.output)
        assert run['metadata']['sample_rate_hz'] == rate
        assert len(run['windows']) == 2
        with args.output.open(newline='') as handle:
            assert [int(row['dt_us']) for row in csv.DictReader(handle)] == frame * 2


def main():
    assert subject.parse_sample("SAMPLE,0,-123,0") == (0, -123, 0)
    assert subject.parse_sample("noise") is None
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        test_capture_timing(root)
        specs = [("normal_0", "normal", 0), ("normal_1", "normal", 1000),
                 ("abnormal_0", "abnormal", 2000), ("abnormal_1", "abnormal", 3000)]
        paths = []
        for run_id, condition, base in specs:
            path = root / f"{run_id}.csv"
            make_run(path, run_id, condition, base)
            paths.append(path)
        args = argparse.Namespace(runs=paths, output=root / "dataset",
                                  validation_run=["normal_1", "abnormal_1"],
                                  validation_fraction=1 / 3, force=False)
        subject.build(args)
        meta = json.loads((args.output / "dataset.json").read_text())
        assert meta["split_by"] == "run_id"
        assert meta["sensor"] == "MPU-6500" and meta["axis"] == "X" and meta["range_g"] == 2
        assert meta["train_windows"] == 16 and meta["validation_windows"] == 16
        train = list(csv.reader((args.output / "train_samples.csv").open()))
        validation = list(csv.reader((args.output / "val_samples.csv").open()))
        assert len(train) == len(validation) == 16
        assert not (set(map(tuple, train)) & set(map(tuple, validation)))

        make_run(paths[0].with_name('mixed.csv'), 'normal_0', 'normal', 0, rate=250)
        args.runs = [paths[0].with_name('mixed.csv'), *paths[1:]]
        try:
            subject.build(args)
        except ValueError as error:
            assert 'same capture timing' in str(error)
        else:
            raise AssertionError('dataset mixed 250 Hz and legacy timing')

        args.runs = []
        args.output = root / 'dataset_250'
        for run_id, condition, base in specs:
            path = root / f'{run_id}_250.csv'
            make_run(path, run_id, condition, base, rate=250)
            args.runs.append(path)
        subject.build(args)
        assert json.loads((args.output / 'dataset.json').read_text())['sample_rate_hz'] == 250
    print("CAPTURE DATASET TEST PASS")


if __name__ == "__main__":
    main()

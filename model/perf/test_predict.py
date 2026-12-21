"""predict.py 명령줄 시험 : 시험용 JSON으로 끝까지 도는지, 같은 입력이면 같은 파일인지, 멈춤 조건.

실행 (저장소 루트에서) : python3 -B -m unittest discover -s model/perf -p 'test_*.py' -v
JSON과 출력은 임시 폴더에 쓰고 시험이 끝나면 지운다. 모델과 하드웨어 값은 시험 전용이고 1-1 값이 아니다.
"""
from pathlib import Path
import csv
import hashlib
import io
import json
import shutil
import subprocess
import sys
import tempfile
import unittest


PREDICT = Path(__file__).resolve().parent / 'predict.py'

OUTPUT_FILES = [
    'dataflow.csv', 'dataflow.md', 'gap_modes.csv', 'gap_modes.md', 'generator.txt',
    'layers.csv', 'layers.md', 'roofline.csv', 'roofline.md', 'summary.csv', 'summary.md',
]


def small_model():
    """시험 전용 모델 : 입력 2×8 → CONV1D(8, k 3, p 1) → GAP → FC(3). test_cycle_model InferenceTest와 같은 층."""
    return {
        'name': 'test_small',
        'input': {'channels': 2, 'length': 8},
        'latency': {'sample_rate_hz': 1000, 'hop_samples': 4, 'fault_fraction': 1.0, 'decisions_to_trip': 2},
        'layers': [
            {'type': 'conv1d', 'out_ch': 8, 'kernel': 3, 'stride': 1, 'pad': 1},
            {'type': 'gap'},
            {'type': 'fc', 'out_ch': 3},
        ],
    }


def fc_only_model():
    """시험 전용 모델 : 입력 4×2 → FC(3)."""
    return {
        'name': 'test_fc_only',
        'input': {'channels': 4, 'length': 2},
        'latency': {'sample_rate_hz': 1000, 'hop_samples': 2, 'fault_fraction': 0.5, 'decisions_to_trip': 1},
        'layers': [{'type': 'fc', 'out_ch': 3}],
    }


def small_hardware():
    """시험 전용 하드웨어 JSON. test_cycle_model make_hw(N, N, 1, N, N, single_pe)와 같은 값이다."""
    return {
        'mul_stages': 1,
        'requant_units': 'N',
        'requant_stages': 2,
        'mem_read_latency': 1,
        'act_read_bytes': 1,
        'weight_read_bytes': 'N',
        'out_write_bytes': 'N',
        'clock_mhz': 100.0,
        'descriptor_read_cycles': 3,
        'layer_switch_cycles': 2,
        'gap_mode': 'single_pe',
        'acc_width_bits': 24,
    }


def write_json(path, data):
    """dict를 JSON 파일로 쓴다."""
    with open(path, 'w', encoding='utf-8', newline='\n') as handle:
        json.dump(data, handle, indent=2)


def read_csv_rows(path):
    """CSV 파일을 dict 행 목록으로 읽는다."""
    text = Path(path).read_text(encoding='utf-8')
    return list(csv.DictReader(io.StringIO(text)))


def all_file_bytes(folder):
    """폴더 안 모든 파일의 {이름: 내용}."""
    contents = {}
    for path in sorted(Path(folder).iterdir()):
        contents[path.name] = path.read_bytes()
    return contents


class PredictCommandTest(unittest.TestCase):
    """시험용 JSON으로 predict.py를 돌린다."""

    def setUp(self):
        self.work = Path(tempfile.mkdtemp())
        self.model_path = self.work / 'model.json'
        self.hardware_path = self.work / 'hardware.json'
        write_json(self.model_path, small_model())
        write_json(self.hardware_path, small_hardware())
        self.out = self.work / 'out'

    def tearDown(self):
        shutil.rmtree(self.work)

    def run_predict(self, model_paths, hardware_path, out):
        """predict.py를 부르고 CompletedProcess를 돌려준다."""
        command = [sys.executable, '-B', str(PREDICT)]
        for path in model_paths:
            command += ['--model', str(path)]
        command += ['--hardware', str(hardware_path), '--pe-counts', '2,4',
                    '--access-diff-percent', '20', '--out', str(out)]
        return subprocess.run(command, capture_output=True, text=True, check=False)

    def test_runs_to_the_end(self):
        result = self.run_predict([self.model_path], self.hardware_path, self.out)
        self.assertEqual(result.returncode, 0, result.stderr)
        names = []
        for path in sorted(self.out.iterdir()):
            names.append(path.name)
        self.assertEqual(names, OUTPUT_FILES)
        # 층 3개 × N 2개 = 6행, GAP 층 1개 × 방식 3개 × N 2개 = 6행
        self.assertEqual(len(read_csv_rows(self.out / 'layers.csv')), 6)
        self.assertEqual(len(read_csv_rows(self.out / 'gap_modes.csv')), 6)

    def test_summary_values_for_n4(self):
        # N 4 : 전체 108 + 76 + 20 = 204 사이클, T_c 2.040 µs (test_cycle_model InferenceTest)
        # W = 8 ÷ 1000 = 8 ms, H = 4 ms, L = 8 + 4 + 2 + 0.00204 = 14.002 ms, L_max = 8 + 8 + 0.00204 = 16.002 ms
        result = self.run_predict([self.model_path], self.hardware_path, self.out)
        self.assertEqual(result.returncode, 0, result.stderr)
        rows = read_csv_rows(self.out / 'summary.csv')
        self.assertEqual(len(rows), 2)
        row = rows[1]
        self.assertEqual(row['N'], '4')
        self.assertEqual(row['전체 사이클'], '204')
        self.assertEqual(row['T_c µs'], '2.040')
        self.assertEqual(row['W ms'], '8.000')
        self.assertEqual(row['H ms'], '4.000')
        self.assertEqual(row['L ms'], '14.002')
        self.assertEqual(row['L_max ms'], '16.002')
        self.assertEqual(row['T_c ≤ H'], '예')

    def test_measurement_columns_are_empty(self):
        result = self.run_predict([self.model_path], self.hardware_path, self.out)
        self.assertEqual(result.returncode, 0, result.stderr)
        row = read_csv_rows(self.out / 'layers.csv')[0]
        self.assertEqual(row['예측 판'], 'v0')
        self.assertEqual(row['RTL 측정'], '')
        self.assertEqual(row['보드 측정'], '')
        self.assertEqual(row['차이 %'], '')
        self.assertEqual(row['원인 한 줄'], '')

    def test_same_input_same_files(self):
        first = self.run_predict([self.model_path], self.hardware_path, self.out)
        self.assertEqual(first.returncode, 0, first.stderr)
        first_files = all_file_bytes(self.out)
        shutil.rmtree(self.out)
        second = self.run_predict([self.model_path], self.hardware_path, self.out)
        self.assertEqual(second.returncode, 0, second.stderr)
        self.assertEqual(all_file_bytes(self.out), first_files)

    def test_generator_has_input_hashes(self):
        result = self.run_predict([self.model_path], self.hardware_path, self.out)
        self.assertEqual(result.returncode, 0, result.stderr)
        text = (self.out / 'generator.txt').read_text(encoding='utf-8')
        model_hash = hashlib.sha256(self.model_path.read_bytes()).hexdigest()
        hardware_hash = hashlib.sha256(self.hardware_path.read_bytes()).hexdigest()
        self.assertIn('python3 -B model/perf/predict.py ', text)
        self.assertIn(f'{model_hash}  {self.model_path}', text)
        self.assertIn(f'{hardware_hash}  {self.hardware_path}', text)

    def test_two_models(self):
        # 모델 2개 × N 2개 = 합계 4행
        second_path = self.work / 'fc_only.json'
        write_json(second_path, fc_only_model())
        result = self.run_predict([self.model_path, second_path], self.hardware_path, self.out)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(read_csv_rows(self.out / 'summary.csv')), 4)

    def test_stops_when_out_is_not_empty(self):
        self.out.mkdir()
        marker = self.out / 'keep.txt'
        marker.write_text('그대로 둔다\n', encoding='utf-8')
        result = self.run_predict([self.model_path], self.hardware_path, self.out)
        self.assertEqual(result.returncode, 2)
        names = []
        for path in self.out.iterdir():
            names.append(path.name)
        self.assertEqual(names, ['keep.txt'])

    def test_missing_hardware_key_is_rejected(self):
        data = small_hardware()
        del data['gap_mode']
        write_json(self.hardware_path, data)
        result = self.run_predict([self.model_path], self.hardware_path, self.out)
        self.assertEqual(result.returncode, 1)
        self.assertIn('gap_mode', result.stderr)
        self.assertFalse(self.out.exists())


if __name__ == '__main__':
    unittest.main()

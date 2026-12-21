"""leave_one_run_out.py 시험 : v1_dataset에서 run 하나씩 빼기와 끝번호 짝 빼기의 정확도.

실행 (저장소 루트에서) : python3 -B -m unittest discover -s model/baseline -p 'test_*.py' -v
기대값은 docs/requirements.md 3.3절 "run 간 편차"의 계산 값이다.
정확도 = 맞힌 창 수 ÷ 뺀 창 수 × 100이라 주석에 맞힌 수를 적었다 (run 하나 60창, 짝 120창).
"""
from pathlib import Path
import subprocess
import sys
import unittest

from leave_one_run_out import DEFAULT_DATASET, evaluate_dataset


SCRIPT = Path(__file__).resolve().parent / 'leave_one_run_out.py'


def single_accuracy(results, feature_name, run_id):
    """(1)에서 run_id를 뺀 fold의 정확도 (%)."""
    for fold in results[feature_name].single_folds:
        if fold.held_out == (run_id,):
            return fold.accuracy_percent()
    raise KeyError(run_id)


def pair_accuracy(results, feature_name, suffix):
    """(2)에서 끝번호 suffix의 정상·이상 run을 뺀 fold의 정확도 (%)."""
    for pair_suffix, fold in results[feature_name].pair_folds:
        if pair_suffix == suffix:
            return fold.accuracy_percent()
    raise KeyError(suffix)


class RunSplitTest(unittest.TestCase):
    """dataset.json 순서와 개수로 나눈 run : 여섯 run, run마다 60창, 창마다 64점."""

    @classmethod
    def setUpClass(cls):
        cls.runs, cls.results = evaluate_dataset(DEFAULT_DATASET)

    def test_run_order_and_labels(self):
        # source_runs 순서. 정상 0, 이상 1
        run_ids = []
        labels = []
        for run in self.runs:
            run_ids.append(run.run_id)
            labels.append(run.label)
        self.assertEqual(run_ids, ['normal_50_01', 'normal_50_02', 'normal_50_03',
                                   'fault_ripple_01', 'fault_ripple_02', 'fault_ripple_03'])
        self.assertEqual(labels, [0, 0, 0, 1, 1, 1])

    def test_windows_per_run(self):
        for run in self.runs:
            self.assertEqual(len(run.windows), 60, run.run_id)
            self.assertEqual(len(run.windows[0]), 64, run.run_id)

    def test_fold_sizes(self):
        # run 하나를 빼면 5 × 60 = 300창으로 맞추고 60창을 평가. 짝을 빼면 4 × 60 = 240창, 120창
        single = self.results['band2'].single_folds[0]
        pair = self.results['band2'].pair_folds[0][1]
        self.assertEqual(single.train_count, 300)
        self.assertEqual(single.count(), 60)
        self.assertEqual(pair.train_count, 240)
        self.assertEqual(pair.count(), 120)


class CeilingFeatureTest(unittest.TestCase):
    """RMS, 대역 1, 대역 3 : (1)과 (2) 모두 100 %."""

    @classmethod
    def setUpClass(cls):
        cls.runs, cls.results = evaluate_dataset(DEFAULT_DATASET)

    def test_rms_single_runs(self):
        self.assertEqual(single_accuracy(self.results, 'rms', 'normal_50_01'), 100.0)
        self.assertEqual(single_accuracy(self.results, 'rms', 'normal_50_02'), 100.0)
        self.assertEqual(single_accuracy(self.results, 'rms', 'normal_50_03'), 100.0)
        self.assertEqual(single_accuracy(self.results, 'rms', 'fault_ripple_01'), 100.0)
        self.assertEqual(single_accuracy(self.results, 'rms', 'fault_ripple_02'), 100.0)
        self.assertEqual(single_accuracy(self.results, 'rms', 'fault_ripple_03'), 100.0)

    def test_rms_pairs(self):
        self.assertEqual(pair_accuracy(self.results, 'rms', '01'), 100.0)
        self.assertEqual(pair_accuracy(self.results, 'rms', '02'), 100.0)
        self.assertEqual(pair_accuracy(self.results, 'rms', '03'), 100.0)

    def test_band1_single_runs(self):
        self.assertEqual(single_accuracy(self.results, 'band1', 'normal_50_01'), 100.0)
        self.assertEqual(single_accuracy(self.results, 'band1', 'normal_50_02'), 100.0)
        self.assertEqual(single_accuracy(self.results, 'band1', 'normal_50_03'), 100.0)
        self.assertEqual(single_accuracy(self.results, 'band1', 'fault_ripple_01'), 100.0)
        self.assertEqual(single_accuracy(self.results, 'band1', 'fault_ripple_02'), 100.0)
        self.assertEqual(single_accuracy(self.results, 'band1', 'fault_ripple_03'), 100.0)

    def test_band1_pairs(self):
        self.assertEqual(pair_accuracy(self.results, 'band1', '01'), 100.0)
        self.assertEqual(pair_accuracy(self.results, 'band1', '02'), 100.0)
        self.assertEqual(pair_accuracy(self.results, 'band1', '03'), 100.0)

    def test_band3_single_runs(self):
        self.assertEqual(single_accuracy(self.results, 'band3', 'normal_50_01'), 100.0)
        self.assertEqual(single_accuracy(self.results, 'band3', 'normal_50_02'), 100.0)
        self.assertEqual(single_accuracy(self.results, 'band3', 'normal_50_03'), 100.0)
        self.assertEqual(single_accuracy(self.results, 'band3', 'fault_ripple_01'), 100.0)
        self.assertEqual(single_accuracy(self.results, 'band3', 'fault_ripple_02'), 100.0)
        self.assertEqual(single_accuracy(self.results, 'band3', 'fault_ripple_03'), 100.0)

    def test_band3_pairs(self):
        self.assertEqual(pair_accuracy(self.results, 'band3', '01'), 100.0)
        self.assertEqual(pair_accuracy(self.results, 'band3', '02'), 100.0)
        self.assertEqual(pair_accuracy(self.results, 'band3', '03'), 100.0)

    def test_ceiling_has_zero_spread(self):
        # 여섯 값이 모두 100이라 표본 표준편차 0
        self.assertEqual(self.results['rms'].single_summary.sample_stdev, 0.0)
        self.assertEqual(self.results['band1'].single_summary.sample_stdev, 0.0)
        self.assertEqual(self.results['band3'].single_summary.sample_stdev, 0.0)


class Band2Test(unittest.TestCase):
    """대역 2 (bin 7 ~ 12) : 천장에 닿지 않는 특징."""

    @classmethod
    def setUpClass(cls):
        cls.runs, cls.results = evaluate_dataset(DEFAULT_DATASET)

    def test_normal_50_01(self):
        # 42/60
        self.assertAlmostEqual(single_accuracy(self.results, 'band2', 'normal_50_01'), 70.000, places=3)

    def test_normal_50_02(self):
        # 46/60
        self.assertAlmostEqual(single_accuracy(self.results, 'band2', 'normal_50_02'), 76.667, places=3)

    def test_normal_50_03(self):
        # 51/60
        self.assertAlmostEqual(single_accuracy(self.results, 'band2', 'normal_50_03'), 85.000, places=3)

    def test_fault_ripple_01(self):
        # 41/60
        self.assertAlmostEqual(single_accuracy(self.results, 'band2', 'fault_ripple_01'), 68.333, places=3)

    def test_fault_ripple_02(self):
        # 49/60
        self.assertAlmostEqual(single_accuracy(self.results, 'band2', 'fault_ripple_02'), 81.667, places=3)

    def test_fault_ripple_03(self):
        # 41/60
        self.assertAlmostEqual(single_accuracy(self.results, 'band2', 'fault_ripple_03'), 68.333, places=3)

    def test_mean(self):
        # (42 + 46 + 51 + 41 + 49 + 41) ÷ 360 × 100 = 270 ÷ 360 × 100 = 75
        self.assertAlmostEqual(self.results['band2'].single_summary.mean, 75.000, places=3)

    def test_sample_stdev(self):
        # 평균과의 차 −5, 1.667, 10, −6.667, 6.667, −6.667 → 제곱합 261.11 ÷ 5 = 52.22 → 7.226
        self.assertAlmostEqual(self.results['band2'].single_summary.sample_stdev, 7.226, places=3)

    def test_population_stdev(self):
        # 제곱합 261.11 ÷ 6 = 43.52 → 6.597
        self.assertAlmostEqual(self.results['band2'].single_summary.population_stdev, 6.597, places=3)

    def test_pooled_balanced_accuracy(self):
        # 정상 (42 + 46 + 51) ÷ 180 = 77.222 %, 이상 (41 + 49 + 41) ÷ 180 = 72.778 % → 평균 75
        self.assertAlmostEqual(self.results['band2'].single_summary.pooled_balanced_accuracy, 75.000, places=3)

    def test_pair_01(self):
        # 87/120
        self.assertAlmostEqual(pair_accuracy(self.results, 'band2', '01'), 72.500, places=3)

    def test_pair_02(self):
        # 98/120
        self.assertAlmostEqual(pair_accuracy(self.results, 'band2', '02'), 81.667, places=3)

    def test_pair_03_is_original_split(self):
        # 104/120. 끝번호 03을 빼면 baseline_threshold.py의 분할과 같아 result.txt의 band2 검증 104/120과 같다
        self.assertAlmostEqual(pair_accuracy(self.results, 'band2', '03'), 86.667, places=3)


class Band4Test(unittest.TestCase):
    """대역 4 (bin 21 ~ 31) : 천장에 닿지 않는 두 번째 특징."""

    @classmethod
    def setUpClass(cls):
        cls.runs, cls.results = evaluate_dataset(DEFAULT_DATASET)

    def test_normal_50_01(self):
        # 50/60
        self.assertAlmostEqual(single_accuracy(self.results, 'band4', 'normal_50_01'), 83.333, places=3)

    def test_normal_50_02(self):
        # 47/60
        self.assertAlmostEqual(single_accuracy(self.results, 'band4', 'normal_50_02'), 78.333, places=3)

    def test_normal_50_03(self):
        # 54/60
        self.assertAlmostEqual(single_accuracy(self.results, 'band4', 'normal_50_03'), 90.000, places=3)

    def test_fault_ripple_01(self):
        # 49/60
        self.assertAlmostEqual(single_accuracy(self.results, 'band4', 'fault_ripple_01'), 81.667, places=3)

    def test_fault_ripple_02(self):
        # 52/60
        self.assertAlmostEqual(single_accuracy(self.results, 'band4', 'fault_ripple_02'), 86.667, places=3)

    def test_fault_ripple_03(self):
        # 51/60
        self.assertAlmostEqual(single_accuracy(self.results, 'band4', 'fault_ripple_03'), 85.000, places=3)

    def test_mean(self):
        # (50 + 47 + 54 + 49 + 52 + 51) ÷ 360 × 100 = 303 ÷ 360 × 100 = 84.167
        self.assertAlmostEqual(self.results['band4'].single_summary.mean, 84.167, places=3)

    def test_sample_stdev(self):
        # 평균과의 차 −0.833, −5.833, 5.833, −2.5, 2.5, 0.833 → 제곱합 81.94 ÷ 5 = 16.39 → 4.048
        self.assertAlmostEqual(self.results['band4'].single_summary.sample_stdev, 4.048, places=3)

    def test_population_stdev(self):
        # 제곱합 81.94 ÷ 6 = 13.66 → 3.696
        self.assertAlmostEqual(self.results['band4'].single_summary.population_stdev, 3.696, places=3)

    def test_pooled_balanced_accuracy(self):
        # 정상 (50 + 47 + 54) ÷ 180 = 83.889 %, 이상 (49 + 52 + 51) ÷ 180 = 84.444 % → 평균 84.167
        self.assertAlmostEqual(self.results['band4'].single_summary.pooled_balanced_accuracy, 84.167, places=3)

    def test_pair_01(self):
        # 101/120
        self.assertAlmostEqual(pair_accuracy(self.results, 'band4', '01'), 84.167, places=3)

    def test_pair_02(self):
        # 111/120
        self.assertAlmostEqual(pair_accuracy(self.results, 'band4', '02'), 92.500, places=3)

    def test_pair_03_is_original_split(self):
        # 108/120. 끝번호 03을 빼면 baseline_threshold.py의 분할과 같아 result.txt의 band4 검증 108/120과 같다
        self.assertAlmostEqual(pair_accuracy(self.results, 'band4', '03'), 90.000, places=3)


class CommandLineTest(unittest.TestCase):
    """명령줄 실행 : 표를 stdout에 쓰고 종료 코드 0."""

    def test_prints_tables(self):
        result = subprocess.run([sys.executable, '-B', str(SCRIPT)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('(1) run 하나를 빼고 나머지 300창으로', result.stdout)
        self.assertIn('(2) 끝번호가 같은 정상·이상 run 두 개를 빼고 나머지 240창으로', result.stdout)
        self.assertIn('모은 balanced accuracy', result.stdout)


if __name__ == '__main__':
    unittest.main()

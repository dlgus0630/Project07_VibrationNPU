"""float_model.py 시험 : 실수 모델 손 계산, 오차 보고, PyTorch conv1d와 출력 길이·패딩 비교.

실행 (저장소 루트에서) : python3 -B -m unittest discover -s model/ref -p 'test_*.py' -v
PyTorch가 없으면 PyTorch 비교 시험만 건너뛴다.
"""
import unittest

import numpy as np

from arith import HwParams
from float_model import (
    compare_layer,
    error_report,
    format_error_report,
    run_layer_float,
)
from layers import Conv1dLayer, FcLayer, GapLayer, run_layer_int

try:
    import torch
    import torch.nn.functional as torch_functional
    HAVE_TORCH = True
except ImportError:
    HAVE_TORCH = False


# 시험 전용 하드웨어 parameter. 1-1 값이 아니다.
TEST_HW = HwParams(acc_width=24, bias_width=24, mult_width=12, shift_max=20, k_max=64)


class FloatLayerTest(unittest.TestCase):
    """실수 모델의 층 계산과 층 하나의 오차."""

    def make_two_channel_layer(self):
        """test_layers.py의 두 채널 층과 같다. o0 : bias 1, s 0. o1 : bias 0, s 1."""
        return Conv1dLayer(
            in_ch=2, out_ch=2, kernel=2, stride=1, pad=0,
            weights=[[[1, 2], [-1, 1]], [[0, -3], [2, 2]]],
            bias=[1, 0], multiplier=[1, 1], shift=[0, 1], relu=False,
        )

    def test_float_values(self):
        # 누산 [[−7, 3], [14, −11]]
        # o0 : (−7 + 1) = −6, (3 + 1) = 4
        # o1 : 14 ÷ 2 = 7, −11 ÷ 2 = −5.5 (반올림하지 않음)
        values = np.array([[1, -2, 3], [4, 0, -1]], dtype=np.float64)
        output = run_layer_float(self.make_two_channel_layer(), values)
        self.assertEqual(output.tolist(), [[-6.0, 4.0], [7.0, -5.5]])

    def test_rounding_error_of_one_layer(self):
        # 정수 [[−6, 4], [7, −5]], 실수 [[−6, 4], [7, −5.5]] → 오차 0, 0, 0, +0.5
        # 최대 0.5, 평균 0.5 ÷ 4 = 0.125, RMS √(0.25 ÷ 4) = 0.25
        layer = self.make_two_channel_layer()
        tensor = [[1, -2, 3], [4, 0, -1]]
        int_output = run_layer_int(layer, tensor, TEST_HW)
        float_output = run_layer_float(layer, np.array(tensor, dtype=np.float64))
        result = compare_layer(0, int_output, float_output)
        self.assertEqual(result.count, 4)
        self.assertEqual(result.max_abs, 0.5)
        self.assertEqual(result.mean, 0.125)
        self.assertEqual(result.rms, 0.25)
        self.assertEqual(result.upto_half, 4)
        self.assertEqual(result.upto_one, 0)
        self.assertEqual(result.above_four, 0)
        self.assertEqual(result.outside_int8, 0)

    def test_saturation_error(self):
        # kernel 1, 가중치 127, 배율 1. x = [127, −128, 1]
        # 실수 [16,129, −16,256, 127], 정수 [127, −128, 127]
        # 오차 127 − 16,129 = −16,002, −128 + 16,256 = 16,128, 0
        # 평균 (−16,002 + 16,128 + 0) ÷ 3 = 42. 포화 크기 2개
        layer = Conv1dLayer(
            in_ch=1, out_ch=1, kernel=1, stride=1, pad=0,
            weights=[[[127]]], bias=[0], multiplier=[1], shift=[0], relu=False,
        )
        tensor = [[127, -128, 1]]
        int_output = run_layer_int(layer, tensor, TEST_HW)
        float_output = run_layer_float(layer, np.array(tensor, dtype=np.float64))
        result = compare_layer(0, int_output, float_output)
        self.assertEqual(int_output, [[127, -128, 127]])
        self.assertEqual(result.max_abs, 16128.0)
        self.assertEqual(result.mean, 42.0)
        self.assertEqual(result.upto_half, 1)
        self.assertEqual(result.above_four, 2)
        self.assertEqual(result.outside_int8, 2)

    def test_gap_float(self):
        # 1 + 2 + 3 + 4 = 10, M 1, s 2 → 2.5 (정수 모델은 3)
        layer = GapLayer(channels=1, bias=[0], multiplier=[1], shift=[2], relu=False)
        output = run_layer_float(layer, np.array([[1, 2, 3, 4]], dtype=np.float64))
        self.assertEqual(output.tolist(), [[2.5]])

    def test_unknown_layer_type(self):
        # 층이 아닌 object → 실수 계산 함수를 고르지 못해 ValueError
        with self.assertRaises(ValueError):
            run_layer_float(object(), np.array([[1, 2]], dtype=np.float64))


class ErrorReportTest(unittest.TestCase):
    """모델 전체 오차 보고 : 오차가 다음 층으로 전해지는지, 정확한 모델이면 0인지."""

    def make_rounding_model(self):
        """conv(1 → 1, kernel 1, 가중치 1, s 1) → FC(1채널 × 길이 2 → 1, 가중치 [1, 1])."""
        conv = Conv1dLayer(
            in_ch=1, out_ch=1, kernel=1, stride=1, pad=0,
            weights=[[[1]]], bias=[0], multiplier=[1], shift=[1], relu=False,
        )
        fc = FcLayer(
            in_ch=1, in_len=2, out_ch=1, weights=[[[1, 1]]],
            bias=[0], multiplier=[1], shift=[0], relu=False,
        )
        return [conv, fc]

    def make_exact_model(self):
        """test_layers.py ModelTest와 같은 모델. 나눗셈이 모두 나누어떨어진다."""
        conv = Conv1dLayer(
            in_ch=1, out_ch=2, kernel=1, stride=1, pad=0,
            weights=[[[2]], [[-1]]], bias=[0, 0], multiplier=[1, 1], shift=[0, 0], relu=True,
        )
        gap = GapLayer(channels=2, bias=[0, 0], multiplier=[1, 1], shift=[2, 2], relu=False)
        fc = FcLayer(
            in_ch=2, in_len=1, out_ch=3,
            weights=[[[1], [0]], [[0], [1]], [[1], [1]]],
            bias=[0, 0, 0], multiplier=[1, 1, 1], shift=[0, 0, 0], relu=False,
        )
        return [conv, gap, fc]

    def test_error_propagates(self):
        # x = [1, 3]
        # 층 0 : 정수 round(0.5) = 1, round(1.5) = 2. 실수 0.5, 1.5 → 오차 +0.5, +0.5
        # 층 1 : 정수 1 + 2 = 3, 실수 0.5 + 1.5 = 2 → 오차 +1
        report = error_report(self.make_rounding_model(), [[1, 3]], TEST_HW)
        self.assertEqual(report.layers[0].max_abs, 0.5)
        self.assertEqual(report.layers[0].mean, 0.5)
        self.assertEqual(report.layers[1].max_abs, 1.0)
        self.assertEqual(report.layers[1].upto_one, 1)

    def test_exact_model_has_zero_error(self):
        report = error_report(self.make_exact_model(), [[1, 2, 3, 4]], TEST_HW)
        self.assertEqual(report.layers[0].max_abs, 0.0)
        self.assertEqual(report.layers[1].max_abs, 0.0)
        self.assertEqual(report.layers[2].max_abs, 0.0)

    def test_argmax_same_tie_rule(self):
        # 점수 [5, 0, 5] : 두 모델 모두 작은 번호 0
        report = error_report(self.make_exact_model(), [[1, 2, 3, 4]], TEST_HW)
        self.assertEqual(report.int_argmax, 0)
        self.assertEqual(report.float_argmax, 0)

    def test_format_has_one_line_per_layer(self):
        # 설명 1줄 + 머리 1줄 + 층 3줄 + argmax 1줄 = 6줄
        report = error_report(self.make_exact_model(), [[1, 2, 3, 4]], TEST_HW)
        text = format_error_report(report)
        self.assertEqual(len(text.splitlines()), 6)
        self.assertEqual(text.splitlines()[-1], 'argmax : 정수 0, 실수 0')


def small_input(in_ch, in_len):
    """−3 ~ 3의 정해진 입력 : x[c][t] = (7c + 3t) mod 7 − 3."""
    tensor = []
    for channel in range(in_ch):
        channel_values = []
        for position in range(in_len):
            channel_values.append((channel * 7 + position * 3) % 7 - 3)
        tensor.append(channel_values)
    return tensor


def small_weights(out_ch, in_ch, kernel):
    """−2 ~ 2의 정해진 가중치 : w[o][c][j] = (5o + 3c + j) mod 5 − 2."""
    weights = []
    for out_c in range(out_ch):
        per_input = []
        for in_c in range(in_ch):
            taps = []
            for tap in range(kernel):
                taps.append((out_c * 5 + in_c * 3 + tap) % 5 - 2)
            per_input.append(taps)
        weights.append(per_input)
    return weights


def compare_with_torch(stride, pad, in_len):
    """입력 2, 출력 2, kernel 3, 배율 1인 층을 정수 모델, 실수 모델, PyTorch conv1d로 계산해 셋을 돌려준다.

    |합| ≤ 2 × 3 × 3 × 2 = 36이라 포화·반올림이 없어 세 값이 같아야 한다.
    """
    weights = small_weights(2, 2, 3)
    layer = Conv1dLayer(
        in_ch=2, out_ch=2, kernel=3, stride=stride, pad=pad,
        weights=weights, bias=[0, 0], multiplier=[1, 1], shift=[0, 0], relu=False,
    )
    tensor = small_input(2, in_len)
    int_output = run_layer_int(layer, tensor, TEST_HW)
    float_output = run_layer_float(layer, np.array(tensor, dtype=np.float64)).tolist()
    torch_input = torch.tensor([tensor], dtype=torch.float64)
    torch_weight = torch.tensor(weights, dtype=torch.float64)
    torch_output = torch_functional.conv1d(torch_input, torch_weight, stride=stride, padding=pad)[0].tolist()
    return int_output, float_output, torch_output


@unittest.skipUnless(HAVE_TORCH, 'PyTorch 없음')
class TorchGeometryTest(unittest.TestCase):
    """출력 길이와 패딩 규칙이 PyTorch Conv1d(padding = pad)와 같은지 본다."""

    def test_stride_1_pad_1(self):
        # 출력 길이 (10 + 2 − 3) + 1 = 10
        int_output, float_output, torch_output = compare_with_torch(1, 1, 10)
        self.assertEqual(len(int_output[0]), 10)
        self.assertEqual(int_output, torch_output)
        self.assertEqual(float_output, torch_output)

    def test_stride_2_pad_1_drop(self):
        # 출력 길이 ⌊(10 + 2 − 3) ÷ 2⌋ + 1 = 5, 끝 입력 하나를 쓰지 않음
        int_output, float_output, torch_output = compare_with_torch(2, 1, 10)
        self.assertEqual(len(int_output[0]), 5)
        self.assertEqual(int_output, torch_output)
        self.assertEqual(float_output, torch_output)

    def test_stride_4_pad_2(self):
        # 출력 길이 ⌊(10 + 4 − 3) ÷ 4⌋ + 1 = 3
        int_output, float_output, torch_output = compare_with_torch(4, 2, 10)
        self.assertEqual(len(int_output[0]), 3)
        self.assertEqual(int_output, torch_output)
        self.assertEqual(float_output, torch_output)

    def test_shortest_input_largest_pad(self):
        # 입력 1개, pad 2 : 출력 길이 (1 + 4 − 3) + 1 = 3. 모든 창이 패딩에 걸친다
        int_output, float_output, torch_output = compare_with_torch(1, 2, 1)
        self.assertEqual(len(int_output[0]), 3)
        self.assertEqual(int_output, torch_output)
        self.assertEqual(float_output, torch_output)


if __name__ == '__main__':
    unittest.main()

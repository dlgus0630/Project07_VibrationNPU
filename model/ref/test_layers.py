"""layers.py 시험 : 출력 길이와 패딩, CONV1D·GAP·FC 손 계산, 층 안의 되돌아감, 모델 연결, argmax, 범위 검사.

실행 (저장소 루트에서) : python3 -B -m unittest discover -s model/ref -p 'test_*.py' -v
기대값은 모두 손으로 계산해 주석에 적었다.
"""
import unittest

from arith import HwParams, ParameterRangeError
from layers import (
    CAUSE_OVER_MAX,
    CAUSE_SIZE_ZERO,
    CAUSE_UNSUPPORTED_TYPE,
    Conv1dLayer,
    FcLayer,
    GapLayer,
    ModelRejected,
    argmax_first,
    check_input,
    check_model,
    class_scores,
    conv1d_accumulators,
    conv_output_length,
    layer_accumulators,
    run_layer_int,
    run_model_int,
)


# 시험 전용 하드웨어 parameter. 1-1 값이 아니다.
TEST_HW = HwParams(acc_width=24, bias_width=24, mult_width=12, shift_max=20, k_max=64)


def unit_requant_conv(in_ch, out_ch, kernel, stride, pad):
    """가중치가 모두 1이고 bias 0, M 1, s 0, ReLU 없는 CONV1D (범위 검사 시험용)."""
    weights = []
    for out_c in range(out_ch):
        per_input = []
        for in_c in range(in_ch):
            taps = []
            for tap in range(kernel):
                taps.append(1)
            per_input.append(taps)
        weights.append(per_input)
    return Conv1dLayer(
        in_ch=in_ch, out_ch=out_ch, kernel=kernel, stride=stride, pad=pad,
        weights=weights, bias=[0] * out_ch, multiplier=[1] * out_ch, shift=[0] * out_ch, relu=False,
    )


def ones_fc(in_ch, in_len, out_ch):
    """가중치가 모두 1이고 bias 0, M 1, s 0인 FC (범위 검사 시험용)."""
    weights = []
    for out_c in range(out_ch):
        per_input = []
        for in_c in range(in_ch):
            per_input.append([1] * in_len)
        weights.append(per_input)
    return FcLayer(
        in_ch=in_ch, in_len=in_len, out_ch=out_ch, weights=weights,
        bias=[0] * out_ch, multiplier=[1] * out_ch, shift=[0] * out_ch, relu=False,
    )


def unit_gap(channels):
    """bias 0, M 1, s 0인 GAP (범위 검사 시험용)."""
    return GapLayer(channels=channels, bias=[0] * channels, multiplier=[1] * channels, shift=[0] * channels, relu=False)


class OutputLengthTest(unittest.TestCase):
    """출력 길이 = ⌊(in_len + 2 × pad − kernel) ÷ stride⌋ + 1."""

    def test_stride_1_same_length(self):
        # (10 + 2 − 3) ÷ 1 + 1 = 10
        self.assertEqual(conv_output_length(10, 3, 1, 1), 10)

    def test_stride_2(self):
        # ⌊9 ÷ 2⌋ + 1 = 5
        self.assertEqual(conv_output_length(10, 3, 2, 1), 5)

    def test_stride_4(self):
        # ⌊9 ÷ 4⌋ + 1 = 3
        self.assertEqual(conv_output_length(10, 3, 4, 1), 3)

    def test_stride_2_exact(self):
        # (11 + 2 − 3) = 10, 2로 나누어떨어짐 → 6
        self.assertEqual(conv_output_length(11, 3, 2, 1), 6)

    def test_stride_2_drops_last_input(self):
        # (12 + 2 − 3) = 11 → ⌊11 ÷ 2⌋ + 1 = 6. 입력이 하나 늘어도 출력은 그대로
        self.assertEqual(conv_output_length(12, 3, 2, 1), 6)

    def test_shortest_input_with_padding(self):
        # 입력 1개, kernel 3, pad 1 : (1 + 2 − 3) ÷ 1 + 1 = 1
        self.assertEqual(conv_output_length(1, 3, 1, 1), 1)

    def test_shortest_input_largest_pad_stride_4(self):
        # 입력 1개, kernel 5, pad 4 : ⌊(1 + 8 − 5) ÷ 4⌋ + 1 = 2
        self.assertEqual(conv_output_length(1, 5, 4, 4), 2)

    def test_too_short_gives_zero(self):
        # 1 + 0 < 3 → 0
        self.assertEqual(conv_output_length(1, 3, 1, 0), 0)


class Conv1dTest(unittest.TestCase):
    """CONV1D 손 계산."""

    def make_sum3_layer(self, stride):
        """입력 1, 출력 1, kernel 3, pad 1, 가중치 [1, 1, 1], 배율 1."""
        return Conv1dLayer(
            in_ch=1, out_ch=1, kernel=3, stride=stride, pad=1,
            weights=[[[1, 1, 1]]], bias=[0], multiplier=[1], shift=[0], relu=False,
        )

    def make_two_channel_layer(self, relu):
        """입력 2, 출력 2, kernel 2, stride 1, pad 0.

        weights[0] = [[1, 2], [−1, 1]], bias 1, M 1, s 0
        weights[1] = [[0, −3], [2, 2]], bias 0, M 1, s 1
        """
        return Conv1dLayer(
            in_ch=2, out_ch=2, kernel=2, stride=1, pad=0,
            weights=[[[1, 2], [-1, 1]], [[0, -3], [2, 2]]],
            bias=[1, 0], multiplier=[1, 1], shift=[0, 1], relu=relu,
        )

    def test_padding_stride_1(self):
        # x = [1, 2, 3], 양쪽에 0 → [0, 1, 2, 3, 0]
        # t0 : 0 + 1 + 2 = 3, t1 : 1 + 2 + 3 = 6, t2 : 2 + 3 + 0 = 5
        layer = self.make_sum3_layer(1)
        output = run_layer_int(layer, [[1, 2, 3]], TEST_HW)
        self.assertEqual(output, [[3, 6, 5]])

    def test_padding_stride_2(self):
        # 출력 길이 ⌊(3 + 2 − 3) ÷ 2⌋ + 1 = 2. t0 창 위치 −1 ~ 1 : 3, t1 창 위치 1 ~ 3 : 2 + 3 + 0 = 5
        layer = self.make_sum3_layer(2)
        output = run_layer_int(layer, [[1, 2, 3]], TEST_HW)
        self.assertEqual(output, [[3, 5]])

    def test_padding_stride_4(self):
        # 출력 길이 ⌊2 ÷ 4⌋ + 1 = 1. t0 : 3
        layer = self.make_sum3_layer(4)
        output = run_layer_int(layer, [[1, 2, 3]], TEST_HW)
        self.assertEqual(output, [[3]])

    def test_two_channel_accumulators(self):
        # x = [[1, −2, 3], [4, 0, −1]]
        # o0 t0 : 1×1 + (−2)×2 + 4×(−1) + 0×1 = −7
        # o0 t1 : (−2)×1 + 3×2 + 0×(−1) + (−1)×1 = 3
        # o1 t0 : 1×0 + (−2)×(−3) + 4×2 + 0×2 = 14
        # o1 t1 : (−2)×0 + 3×(−3) + 0×2 + (−1)×2 = −11
        layer = self.make_two_channel_layer(False)
        accumulators = conv1d_accumulators(layer, [[1, -2, 3], [4, 0, -1]], TEST_HW)
        self.assertEqual(accumulators, [[-7, 3], [14, -11]])

    def test_two_channel_requantized(self):
        # o0 : bias 1, 배율 1 → −6, 4
        # o1 : s 1 → 14 ÷ 2 = 7, −11 ÷ 2 = −5.5 → (−11 + 1) >> 1 = −5
        layer = self.make_two_channel_layer(False)
        output = run_layer_int(layer, [[1, -2, 3], [4, 0, -1]], TEST_HW)
        self.assertEqual(output, [[-6, 4], [7, -5]])

    def test_two_channel_relu(self):
        # 위와 같고 ReLU : −6 → 0, −5 → 0
        layer = self.make_two_channel_layer(True)
        output = run_layer_int(layer, [[1, -2, 3], [4, 0, -1]], TEST_HW)
        self.assertEqual(output, [[0, 4], [7, 0]])


class AccumulatorWrapInLayerTest(unittest.TestCase):
    """층 안의 A비트 되돌아감 (CA9, EX9) : 2 × (−128 × −128) = 32,768."""

    def make_layer(self):
        """입력 2, 출력 1, kernel 1, 가중치 −128, bias 0, M 1, s 8."""
        return Conv1dLayer(
            in_ch=2, out_ch=1, kernel=1, stride=1, pad=0,
            weights=[[[-128], [-128]]], bias=[0], multiplier=[1], shift=[8], relu=False,
        )

    def test_16_bit_accumulator_wraps(self):
        # 32,768 = 2^15 → 16비트에서 −32,768
        hw = HwParams(acc_width=16, bias_width=16, mult_width=12, shift_max=20, k_max=64)
        accumulators = conv1d_accumulators(self.make_layer(), [[-128], [-128]], hw)
        self.assertEqual(accumulators, [[-32768]])

    def test_16_bit_wrapped_output(self):
        # −32,768 ÷ 256 = −128 → (−32,768 + 128) >> 8 = −32,640 >> 8 = −128
        hw = HwParams(acc_width=16, bias_width=16, mult_width=12, shift_max=20, k_max=64)
        output = run_layer_int(self.make_layer(), [[-128], [-128]], hw)
        self.assertEqual(output, [[-128]])

    def test_17_bit_accumulator_does_not_wrap(self):
        # 17비트면 32,768이 그대로. 32,768 ÷ 256 = 128 → 포화 127
        hw = HwParams(acc_width=17, bias_width=17, mult_width=12, shift_max=20, k_max=64)
        output = run_layer_int(self.make_layer(), [[-128], [-128]], hw)
        self.assertEqual(output, [[127]])


class GapTest(unittest.TestCase):
    """GAP = 길이 축 합 + 재양자화. 1 ÷ 길이는 M ÷ 2^s에 들어 있다."""

    def test_average_of_four_half_cases(self):
        # 채널 0 : 1 + 2 + 3 + 4 = 10, M 1, s 2 → 10 ÷ 4 = 2.5 → 3
        # 채널 1 : −10 → −2.5 → (−10 + 2) >> 2 = −2
        layer = GapLayer(channels=2, bias=[0, 0], multiplier=[1, 1], shift=[2, 2], relu=False)
        output = run_layer_int(layer, [[1, 2, 3, 4], [-1, -2, -3, -4]], TEST_HW)
        self.assertEqual(output, [[3], [-2]])

    def test_average_of_three(self):
        # 3 + 4 + 5 = 12. 1/3 ≈ 2,731 ÷ 2^13. 12 × 2,731 = 32,772
        # (32,772 + 4,096) >> 13 = 36,868 >> 13 = 4 (36,868 ÷ 8,192 = 4.5005)
        layer = GapLayer(channels=1, bias=[0], multiplier=[2731], shift=[13], relu=False)
        output = run_layer_int(layer, [[3, 4, 5]], TEST_HW)
        self.assertEqual(output, [[4]])

    def test_gap_bias(self):
        # 합 10 + bias −2 = 8, s 2 → 2
        layer = GapLayer(channels=1, bias=[-2], multiplier=[1], shift=[2], relu=False)
        output = run_layer_int(layer, [[1, 2, 3, 4]], TEST_HW)
        self.assertEqual(output, [[2]])


class FcTest(unittest.TestCase):
    """FC 손 계산."""

    def test_after_gap_length_one(self):
        # x = [[2], [−1], [3]]
        # o0 : 2×1 + (−1)×2 + 3×3 = 9, bias 1 → 10, 배율 1 → 10
        # o1 : 2×(−1) + (−1)×0 + 3×4 = 10, bias −2 → 8, × 3 = 24, s 2 → 6
        layer = FcLayer(
            in_ch=3, in_len=1, out_ch=2,
            weights=[[[1], [2], [3]], [[-1], [0], [4]]],
            bias=[1, -2], multiplier=[1, 3], shift=[0, 2], relu=False,
        )
        output = run_layer_int(layer, [[2], [-1], [3]], TEST_HW)
        self.assertEqual(output, [[10], [6]])

    def test_weight_index_is_channel_then_position(self):
        # x = [[1, 2], [3, 4]]. weights[o][c][t]
        # o0 : weights[0][0][0] = 1만 1 → x[0][0] = 1
        # o1 : weights[1][1][1] = 1만 1 → x[1][1] = 4
        layer = FcLayer(
            in_ch=2, in_len=2, out_ch=2,
            weights=[[[1, 0], [0, 0]], [[0, 0], [0, 1]]],
            bias=[0, 0], multiplier=[1, 1], shift=[0, 0], relu=False,
        )
        output = run_layer_int(layer, [[1, 2], [3, 4]], TEST_HW)
        self.assertEqual(output, [[1], [4]])


class ModelTest(unittest.TestCase):
    """CONV1D → GAP → FC 연결과 argmax."""

    def make_model(self):
        """conv(1 → 2, kernel 1, 가중치 2와 −1, ReLU) → GAP(s 2) → FC(2 → 3)."""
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

    def test_layer_outputs(self):
        # x = [1, 2, 3, 4]
        # conv : 채널 0 = [2, 4, 6, 8], 채널 1 = [−1, −2, −3, −4] → ReLU → [0, 0, 0, 0]
        # GAP : 20 ÷ 4 = 5, 0
        # FC : [5, 0, 5 + 0 = 5]
        outputs = run_model_int(self.make_model(), [[1, 2, 3, 4]], TEST_HW)
        self.assertEqual(outputs[0], [[2, 4, 6, 8], [0, 0, 0, 0]])
        self.assertEqual(outputs[1], [[5], [0]])
        self.assertEqual(outputs[2], [[5], [0], [5]])

    def test_scores_and_tie_argmax(self):
        # 점수 [5, 0, 5] : 0번과 2번이 같으므로 작은 번호 0
        outputs = run_model_int(self.make_model(), [[1, 2, 3, 4]], TEST_HW)
        scores = class_scores(outputs[-1])
        self.assertEqual(scores, [5, 0, 5])
        self.assertEqual(argmax_first(scores), 0)

    def test_argmax_single_maximum(self):
        self.assertEqual(argmax_first([1, 3, 2]), 1)

    def test_argmax_tie_in_middle(self):
        self.assertEqual(argmax_first([1, 3, 3, 2]), 1)

    def test_argmax_all_negative_equal(self):
        self.assertEqual(argmax_first([-1, -1]), 0)

    def test_scores_need_length_one(self):
        with self.assertRaises(ValueError):
            class_scores([[1, 2]])


class RangeCheckTest(unittest.TestCase):
    """범위 검사 (EX1 ~ EX3). TEST_HW의 K_max는 64."""

    def test_kernel_zero(self):
        # EX1 : 크기 0 → 원인 0
        layer = unit_requant_conv(1, 1, 1, 1, 0)
        layer.kernel = 0
        with self.assertRaises(ModelRejected) as caught:
            check_model([layer], 1, 8, TEST_HW)
        self.assertEqual(caught.exception.cause, CAUSE_SIZE_ZERO)
        self.assertEqual(caught.exception.layer_index, 0)

    def test_stride_zero(self):
        layer = unit_requant_conv(1, 1, 3, 1, 1)
        layer.stride = 0
        with self.assertRaises(ModelRejected) as caught:
            check_model([layer], 1, 8, TEST_HW)
        self.assertEqual(caught.exception.cause, CAUSE_SIZE_ZERO)

    def test_no_layers(self):
        with self.assertRaises(ModelRejected) as caught:
            check_model([], 1, 8, TEST_HW)
        self.assertEqual(caught.exception.cause, CAUSE_SIZE_ZERO)

    def test_output_length_zero(self):
        # in_len 1, kernel 5, pad 1 : 1 + 2 < 5 → 출력 길이 0 → 원인 0
        layer = unit_requant_conv(1, 1, 5, 1, 1)
        with self.assertRaises(ModelRejected) as caught:
            check_model([layer], 1, 1, TEST_HW)
        self.assertEqual(caught.exception.cause, CAUSE_SIZE_ZERO)

    def test_pad_equal_to_kernel(self):
        # pad ≤ kernel − 1 규칙. kernel 3, pad 3 → 원인 1
        layer = unit_requant_conv(1, 1, 3, 1, 3)
        with self.assertRaises(ModelRejected) as caught:
            check_model([layer], 1, 8, TEST_HW)
        self.assertEqual(caught.exception.cause, CAUSE_OVER_MAX)

    def test_pad_kernel_minus_one_accepted(self):
        # kernel 3, pad 2, in_len 1 : 출력 길이 (1 + 4 − 3) + 1 = 3
        layer = unit_requant_conv(1, 1, 3, 1, 2)
        shapes = check_model([layer], 1, 1, TEST_HW)
        self.assertEqual(shapes[0].out_len, 3)

    def test_terms_equal_k_max_accepted(self):
        # in_ch 8 × kernel 8 = 64 = K_max
        layer = unit_requant_conv(8, 1, 8, 1, 0)
        shapes = check_model([layer], 8, 8, TEST_HW)
        self.assertEqual(shapes[0].terms, 64)

    def test_terms_above_k_max(self):
        # EX2 : 8 × 9 = 72 > 64 → 원인 1
        layer = unit_requant_conv(8, 1, 9, 1, 0)
        with self.assertRaises(ModelRejected) as caught:
            check_model([layer], 8, 9, TEST_HW)
        self.assertEqual(caught.exception.cause, CAUSE_OVER_MAX)

    def test_gap_length_equal_k_max_accepted(self):
        shapes = check_model([unit_gap(1)], 1, 64, TEST_HW)
        self.assertEqual(shapes[0].terms, 64)

    def test_gap_length_above_k_max(self):
        # GAP 항 수 = 입력 길이 65 > 64
        with self.assertRaises(ModelRejected) as caught:
            check_model([unit_gap(1)], 1, 65, TEST_HW)
        self.assertEqual(caught.exception.cause, CAUSE_OVER_MAX)

    def test_fc_terms_above_k_max(self):
        # FC 항 수 = 5 × 13 = 65 > 64
        with self.assertRaises(ModelRejected) as caught:
            check_model([ones_fc(5, 13, 2)], 5, 13, TEST_HW)
        self.assertEqual(caught.exception.cause, CAUSE_OVER_MAX)

    def test_unsupported_layer_type(self):
        # EX3 : 지원하지 않는 층 종류 → 원인 2
        with self.assertRaises(ModelRejected) as caught:
            check_model([object()], 1, 8, TEST_HW)
        self.assertEqual(caught.exception.cause, CAUSE_UNSUPPORTED_TYPE)

    def test_layer_index_of_second_layer(self):
        # 두 번째 층(번호 1)의 kernel이 0
        first = unit_requant_conv(1, 2, 3, 1, 1)
        second = unit_requant_conv(2, 1, 3, 1, 1)
        second.kernel = 0
        with self.assertRaises(ModelRejected) as caught:
            check_model([first, second], 1, 8, TEST_HW)
        self.assertEqual(caught.exception.layer_index, 1)

    def test_channel_mismatch_is_shape_error(self):
        # 앞 층 출력 2채널, 다음 층 in_ch 3 → 범위 밖이 아니라 크기 불일치 (ValueError)
        first = unit_requant_conv(1, 2, 3, 1, 1)
        second = unit_requant_conv(3, 1, 3, 1, 1)
        with self.assertRaises(ValueError) as caught:
            check_model([first, second], 1, 8, TEST_HW)
        self.assertNotIsInstance(caught.exception, ModelRejected)

    def test_weight_outside_int8(self):
        layer = unit_requant_conv(1, 1, 1, 1, 0)
        layer.weights[0][0][0] = 128
        with self.assertRaises(ParameterRangeError):
            check_model([layer], 1, 8, TEST_HW)

    def test_input_outside_int8(self):
        layer = unit_requant_conv(1, 1, 1, 1, 0)
        with self.assertRaises(ValueError):
            run_model_int([layer], [[0, 128]], TEST_HW)

    def test_input_length_zero(self):
        # 유효한 층 하나, 입력 길이 0 → 층을 보기 전에 원인 0, 층 번호 0
        layer = unit_requant_conv(1, 1, 1, 1, 0)
        with self.assertRaises(ModelRejected) as caught:
            check_model([layer], 1, 0, TEST_HW)
        self.assertEqual(caught.exception.cause, CAUSE_SIZE_ZERO)
        self.assertEqual(caught.exception.layer_index, 0)

    def test_gap_channels_zero(self):
        # 입력 1채널에 GAP 채널 선언 0 → 크기 0, 원인 0
        with self.assertRaises(ModelRejected) as caught:
            check_model([unit_gap(0)], 1, 8, TEST_HW)
        self.assertEqual(caught.exception.cause, CAUSE_SIZE_ZERO)

    def test_gap_channel_mismatch_is_shape_error(self):
        # 입력 1채널에 GAP 채널 선언 2 → 범위 밖이 아니라 크기 불일치 (ValueError)
        with self.assertRaises(ValueError) as caught:
            check_model([unit_gap(2)], 1, 8, TEST_HW)
        self.assertNotIsInstance(caught.exception, ModelRejected)

    def test_fc_out_ch_zero(self):
        # 입력 [1][2]에 FC 출력 0 → 크기 0, 원인 0
        with self.assertRaises(ModelRejected) as caught:
            check_model([ones_fc(1, 2, 0)], 1, 2, TEST_HW)
        self.assertEqual(caught.exception.cause, CAUSE_SIZE_ZERO)

    def test_fc_in_len_mismatch_is_shape_error(self):
        # 입력 [1][2]에 FC in_len 3 → 크기 불일치 (ValueError)
        with self.assertRaises(ValueError) as caught:
            check_model([ones_fc(1, 3, 1)], 1, 2, TEST_HW)
        self.assertNotIsInstance(caught.exception, ModelRejected)

    def test_bias_count_below_out_ch(self):
        # 출력 채널 2에 bias 1개 → 재양자화 표 길이 불일치 (ValueError)
        layer = unit_requant_conv(1, 2, 1, 1, 0)
        layer.bias = [0]
        with self.assertRaises(ValueError) as caught:
            check_model([layer], 1, 8, TEST_HW)
        self.assertNotIsInstance(caught.exception, ModelRejected)
        self.assertNotIsInstance(caught.exception, ParameterRangeError)

    def test_weights_missing_out_channel(self):
        # 기대 모양 [1][1][2] (in_ch 1, out_ch 1, kernel 2)에 [] → 출력 채널 수 0 ≠ 1
        layer = unit_requant_conv(1, 1, 2, 1, 0)
        layer.weights = []
        with self.assertRaises(ValueError) as caught:
            check_model([layer], 1, 8, TEST_HW)
        self.assertNotIsInstance(caught.exception, ModelRejected)

    def test_weights_missing_in_channel(self):
        # 기대 모양 [1][1][2]에 [[]] → [0]의 입력 채널 수 0 ≠ 1
        layer = unit_requant_conv(1, 1, 2, 1, 0)
        layer.weights = [[]]
        with self.assertRaises(ValueError) as caught:
            check_model([layer], 1, 8, TEST_HW)
        self.assertNotIsInstance(caught.exception, ModelRejected)

    def test_weights_short_taps(self):
        # 기대 모양 [1][1][2]에 [[[1]]] → [0][0]의 길이 1 ≠ 2
        layer = unit_requant_conv(1, 1, 2, 1, 0)
        layer.weights = [[[1]]]
        with self.assertRaises(ValueError) as caught:
            check_model([layer], 1, 8, TEST_HW)
        self.assertNotIsInstance(caught.exception, ModelRejected)

    def test_check_input_missing_channel(self):
        # 기대 [1][2]에 [] → 입력 채널 수 0 ≠ 1
        with self.assertRaises(ValueError):
            check_input([], 1, 2)

    def test_check_input_short_channel(self):
        # 기대 [1][2]에 [[1]] → 채널 0의 길이 1 ≠ 2
        with self.assertRaises(ValueError):
            check_input([[1]], 1, 2)

    def test_layer_accumulators_unknown_type(self):
        # 층이 아닌 object → 누산 함수를 고르지 못해 ValueError
        with self.assertRaises(ValueError):
            layer_accumulators(object(), [[1, 2]], TEST_HW)


if __name__ == '__main__':
    unittest.main()

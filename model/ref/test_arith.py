"""arith.py 시험 : 반올림(CA10), 포화·되돌아감(CA9), ReLU 순서와 재양자화(CA8), 범위 검사.

실행 (저장소 루트에서) : python3 -B -m unittest discover -s model/ref -p 'test_*.py' -v
기대값은 모두 손으로 계산해 주석에 적었다.
"""
import unittest

from arith import (
    HwParams,
    ParameterRangeError,
    check_hw_params,
    fits_signed,
    fits_unsigned,
    min_acc_width,
    relu,
    requantize,
    round_shift,
    saturate_int8,
    wrap_signed,
)


# 시험 전용 하드웨어 parameter. 1-1 값이 아니다.
TEST_HW = HwParams(acc_width=24, bias_width=24, mult_width=12, shift_max=20, k_max=64)


class RoundShiftTest(unittest.TestCase):
    """round(value ÷ 2^s) = (value + 2^(s−1)) >> s, s = 0이면 그대로 (CA10)."""

    def test_positive_half_goes_up(self):
        # 5 ÷ 2 = 2.5 → (5 + 1) >> 1 = 3
        self.assertEqual(round_shift(5, 1), 3)

    def test_negative_half_goes_toward_plus_infinity(self):
        # −5 ÷ 2 = −2.5 → (−5 + 1) >> 1 = −4 >> 1 = −2 (0에서 먼 쪽이면 −3이다)
        self.assertEqual(round_shift(-5, 1), -2)

    def test_minus_half_becomes_zero(self):
        # −1 ÷ 2 = −0.5 → (−1 + 1) >> 1 = 0
        self.assertEqual(round_shift(-1, 1), 0)

    def test_plus_half_becomes_one(self):
        # 1 ÷ 2 = 0.5 → (1 + 1) >> 1 = 1
        self.assertEqual(round_shift(1, 1), 1)

    def test_zero(self):
        # 0 ÷ 8 → (0 + 4) >> 3 = 0
        self.assertEqual(round_shift(0, 3), 0)

    def test_positive_one_and_half(self):
        # 6 ÷ 4 = 1.5 → (6 + 2) >> 2 = 2
        self.assertEqual(round_shift(6, 2), 2)

    def test_negative_one_and_half(self):
        # −6 ÷ 4 = −1.5 → (−6 + 2) >> 2 = −4 >> 2 = −1
        self.assertEqual(round_shift(-6, 2), -1)

    def test_positive_below_half_goes_down(self):
        # 5 ÷ 4 = 1.25 → (5 + 2) >> 2 = 7 >> 2 = 1
        self.assertEqual(round_shift(5, 2), 1)

    def test_positive_above_half_goes_up(self):
        # 7 ÷ 4 = 1.75 → (7 + 2) >> 2 = 9 >> 2 = 2
        self.assertEqual(round_shift(7, 2), 2)

    def test_negative_below_half_goes_toward_zero(self):
        # −5 ÷ 4 = −1.25 → (−5 + 2) >> 2 = −3 >> 2 = −1
        self.assertEqual(round_shift(-5, 2), -1)

    def test_negative_above_half_goes_away_from_zero(self):
        # −7 ÷ 4 = −1.75 → (−7 + 2) >> 2 = −5 >> 2 = −2
        self.assertEqual(round_shift(-7, 2), -2)

    def test_shift_zero_positive(self):
        # s = 0 : 더할 값 0, 시프트 없음 → 7
        self.assertEqual(round_shift(7, 0), 7)

    def test_shift_zero_negative(self):
        # s = 0 : −7 그대로
        self.assertEqual(round_shift(-7, 0), -7)

    def test_shift_zero_zero(self):
        self.assertEqual(round_shift(0, 0), 0)

    def test_negative_shift_is_rejected(self):
        with self.assertRaises(ValueError):
            round_shift(5, -1)


class SaturateAndReluTest(unittest.TestCase):
    """INT8 포화 (CA9)와 ReLU (CA8)."""

    def test_saturate_upper_edge_kept(self):
        self.assertEqual(saturate_int8(127), 127)

    def test_saturate_one_above_upper_edge(self):
        self.assertEqual(saturate_int8(128), 127)

    def test_saturate_far_above(self):
        self.assertEqual(saturate_int8(1000), 127)

    def test_saturate_lower_edge_kept(self):
        self.assertEqual(saturate_int8(-128), -128)

    def test_saturate_one_below_lower_edge(self):
        self.assertEqual(saturate_int8(-129), -128)

    def test_saturate_zero(self):
        self.assertEqual(saturate_int8(0), 0)

    def test_relu_negative(self):
        self.assertEqual(relu(-1), 0)

    def test_relu_zero(self):
        self.assertEqual(relu(0), 0)

    def test_relu_positive(self):
        self.assertEqual(relu(5), 5)


class WrapTest(unittest.TestCase):
    """누산기 A비트 되돌아감 (CA9, 0-2 M4)."""

    def test_inside_range_unchanged(self):
        self.assertEqual(wrap_signed(100, 8), 100)

    def test_upper_edge_unchanged(self):
        self.assertEqual(wrap_signed(127, 8), 127)

    def test_one_above_upper_edge_wraps_to_lower_edge(self):
        # 128 = 0x80 → 8비트 2의 보수로 −128
        self.assertEqual(wrap_signed(128, 8), -128)

    def test_one_below_lower_edge_wraps_to_upper_edge(self):
        # −129 → 아래 8비트 0x7F = 127
        self.assertEqual(wrap_signed(-129, 8), 127)

    def test_full_turn(self):
        # 256 = 0x100 → 아래 8비트 0
        self.assertEqual(wrap_signed(256, 8), 0)

    def test_mac_pipe_2047_terms_fit_26_bits(self):
        # 0-2 설계 3.5절 : 2,047 × 16,384 = 33,538,048 ≤ 2^25 − 1 = 33,554,431
        self.assertEqual(wrap_signed(2047 * 16384, 26), 33538048)

    def test_mac_pipe_2048_terms_wrap_26_bits(self):
        # 2,048 × 16,384 = 33,554,432 = 2^25 → 26비트에서 −2^25 = −33,554,432
        self.assertEqual(wrap_signed(2048 * 16384, 26), -33554432)

    def test_negative_wrap_26_bits(self):
        # −2^25 − 1 → 2^25 − 1 = 33,554,431
        self.assertEqual(wrap_signed(-33554433, 26), 33554431)


class WidthTest(unittest.TestCase):
    """폭 검사와 A_min 식 (CA9)."""

    def test_fits_signed_upper_edge(self):
        self.assertTrue(fits_signed(127, 8))

    def test_fits_signed_above_upper_edge(self):
        self.assertFalse(fits_signed(128, 8))

    def test_fits_signed_lower_edge(self):
        self.assertTrue(fits_signed(-128, 8))

    def test_fits_signed_below_lower_edge(self):
        self.assertFalse(fits_signed(-129, 8))

    def test_fits_unsigned_upper_edge(self):
        self.assertTrue(fits_unsigned(255, 8))

    def test_fits_unsigned_above_upper_edge(self):
        self.assertFalse(fits_unsigned(256, 8))

    def test_fits_unsigned_negative(self):
        self.assertFalse(fits_unsigned(-1, 8))

    def test_min_acc_width_2047(self):
        # ⌊log2 2047⌋ + 16 = 10 + 16 = 26 (0-2의 26비트와 같다)
        self.assertEqual(min_acc_width(2047), 26)

    def test_min_acc_width_2048(self):
        # ⌊log2 2048⌋ + 16 = 11 + 16 = 27
        self.assertEqual(min_acc_width(2048), 27)

    def test_min_acc_width_one_term(self):
        # 항 하나 : 2^15 − 1 ≥ 2^14 → 16
        self.assertEqual(min_acc_width(1), 16)

    def test_min_acc_width_zero_terms_is_rejected(self):
        # K_max는 1 이상
        with self.assertRaises(ValueError):
            min_acc_width(0)

    def test_hw_acc_width_one_is_rejected(self):
        # A는 2 이상 (부호 비트 하나만으로는 누산기가 아니다)
        hw = HwParams(acc_width=1, bias_width=1, mult_width=12, shift_max=20, k_max=64)
        with self.assertRaises(ValueError):
            check_hw_params(hw)

    def test_hw_bias_width_zero_is_rejected(self):
        # bias 폭은 1 이상
        hw = HwParams(acc_width=24, bias_width=0, mult_width=12, shift_max=20, k_max=64)
        with self.assertRaises(ValueError):
            check_hw_params(hw)

    def test_hw_mult_width_zero_is_rejected(self):
        # W_M은 1 이상
        hw = HwParams(acc_width=24, bias_width=24, mult_width=0, shift_max=20, k_max=64)
        with self.assertRaises(ValueError):
            check_hw_params(hw)

    def test_hw_negative_shift_max_is_rejected(self):
        # s 최댓값은 0 이상
        hw = HwParams(acc_width=24, bias_width=24, mult_width=12, shift_max=-1, k_max=64)
        with self.assertRaises(ValueError):
            check_hw_params(hw)

    def test_hw_k_max_zero_is_rejected(self):
        # K_max는 1 이상
        hw = HwParams(acc_width=24, bias_width=24, mult_width=12, shift_max=20, k_max=0)
        with self.assertRaises(ValueError):
            check_hw_params(hw)

    def test_hw_bias_wider_than_acc_is_rejected(self):
        # CA9 : bias 폭 ≤ A
        hw = HwParams(acc_width=24, bias_width=25, mult_width=12, shift_max=20, k_max=64)
        with self.assertRaises(ValueError):
            check_hw_params(hw)

    def test_hw_test_params_accepted(self):
        check_hw_params(TEST_HW)


class RequantizeTest(unittest.TestCase):
    """y = sat8(relu(round((acc + bias) × M ÷ 2^s))) (CA8, CA9, CA10). TEST_HW : M 12비트, s ≤ 20."""

    def test_identity_scale(self):
        # (100 + 0) × 1, s = 0 → 100
        self.assertEqual(requantize(100, 0, 1, 0, False, TEST_HW), 100)

    def test_bias_multiplier_shift(self):
        # (1000 + 24) × 3 = 3,072. 3,072 ÷ 32 = 96 → (3,072 + 16) >> 5 = 96
        self.assertEqual(requantize(1000, 24, 3, 5, False, TEST_HW), 96)

    def test_negative_bias(self):
        # (10 − 30) × 1 = −20. −20 ÷ 4 = −5 → (−20 + 2) >> 2 = −18 >> 2 = −5
        self.assertEqual(requantize(10, -30, 1, 2, False, TEST_HW), -5)

    def test_positive_half(self):
        # 5 ÷ 2 = 2.5 → 3
        self.assertEqual(requantize(5, 0, 1, 1, False, TEST_HW), 3)

    def test_negative_half(self):
        # −5 ÷ 2 = −2.5 → −2
        self.assertEqual(requantize(-5, 0, 1, 1, False, TEST_HW), -2)

    def test_largest_multiplier(self):
        # 1 × 4,095 ÷ 4,096 = 0.9998 → (4,095 + 2,048) >> 12 = 6,143 >> 12 = 1
        self.assertEqual(requantize(1, 0, 4095, 12, False, TEST_HW), 1)

    def test_saturate_positive(self):
        # 1,000 → 127
        self.assertEqual(requantize(1000, 0, 1, 0, False, TEST_HW), 127)

    def test_saturate_negative(self):
        # −1,000 → −128
        self.assertEqual(requantize(-1000, 0, 1, 0, False, TEST_HW), -128)

    def test_relu_large_negative_gives_zero(self):
        # −300 → ReLU 0 → 포화 0. 포화를 먼저 해도 −128 → ReLU 0으로 같다
        self.assertEqual(requantize(-300, 0, 1, 0, True, TEST_HW), 0)

    def test_relu_large_positive_saturates(self):
        # 300 → ReLU 300 → 포화 127
        self.assertEqual(requantize(300, 0, 1, 0, True, TEST_HW), 127)

    def test_no_relu_large_negative_saturates(self):
        # ReLU 없음 : −300 → −128
        self.assertEqual(requantize(-300, 0, 1, 0, False, TEST_HW), -128)

    def test_relu_on_wide_value_not_low_byte_positive(self):
        # 200 : 넓은 값에 ReLU → 200 → 포화 127.
        # 아래 8비트(0xC8 = −56)의 부호로 ReLU를 하면 0이 되어 틀린다
        self.assertEqual(requantize(200, 0, 1, 0, True, TEST_HW), 127)

    def test_relu_on_wide_value_not_low_byte_negative(self):
        # −200 : 넓은 값에 ReLU → 0.
        # 아래 8비트(0x38 = 56)로 ReLU를 하면 56이 되어 틀린다
        self.assertEqual(requantize(-200, 0, 1, 0, True, TEST_HW), 0)

    def test_relu_after_rounding_to_zero(self):
        # −1 ÷ 2 = −0.5 → 반올림 0 → ReLU 0
        self.assertEqual(requantize(-1, 0, 1, 1, True, TEST_HW), 0)

    def test_bias_upper_edge_accepted(self):
        # 24비트 bias 최댓값 2^23 − 1 = 8,388,607. 0 + 8,388,607 → 포화 127
        self.assertEqual(requantize(0, 8388607, 1, 0, False, TEST_HW), 127)

    def test_bias_above_width_rejected(self):
        # 2^23 = 8,388,608은 24비트 부호 있는 범위 밖
        with self.assertRaises(ParameterRangeError):
            requantize(0, 8388608, 1, 0, False, TEST_HW)

    def test_bias_below_width_rejected(self):
        # −2^23 − 1 = −8,388,609
        with self.assertRaises(ParameterRangeError):
            requantize(0, -8388609, 1, 0, False, TEST_HW)

    def test_multiplier_above_width_rejected(self):
        # M 12비트 최댓값 4,095. 4,096은 범위 밖
        with self.assertRaises(ParameterRangeError):
            requantize(0, 0, 4096, 0, False, TEST_HW)

    def test_negative_multiplier_rejected(self):
        with self.assertRaises(ParameterRangeError):
            requantize(0, 0, -1, 0, False, TEST_HW)

    def test_shift_above_max_rejected(self):
        # s 최댓값 20
        with self.assertRaises(ParameterRangeError):
            requantize(0, 0, 1, 21, False, TEST_HW)

    def test_negative_shift_rejected(self):
        with self.assertRaises(ParameterRangeError):
            requantize(0, 0, 1, -1, False, TEST_HW)

    def test_acc_outside_accumulator_rejected(self):
        # 24비트 누산기 값은 2^23 − 1 이하. 2^23은 되돌아간 값일 수 없다
        with self.assertRaises(ValueError):
            requantize(8388608, 0, 1, 0, False, TEST_HW)


if __name__ == '__main__':
    unittest.main()

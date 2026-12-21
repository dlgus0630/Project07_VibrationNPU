"""gen_vectors.py 시험 : 결정성, 파일 형식(손으로 만든 모델), 배율 고르기, 경계 사례 고르기, 누산 경계 사례의 되돌아감.

실행 (저장소 루트에서) : python3 -B -m unittest discover -s model/ref -p 'test_*.py' -v
파일은 임시 폴더에 쓰고 시험이 끝나면 지운다.
"""
from dataclasses import replace
from pathlib import Path
import random
import subprocess
import sys
import tempfile
import unittest

from arith import HwParams
from gen_vectors import (
    GenConfig,
    channels_not_divisible,
    check_config,
    choose_multiplier_shift,
    clamp_bias,
    draw_int,
    edge_acc_extreme,
    generate_all,
    length_edge_cases,
    signed_hex,
    unsigned_hex,
    write_case,
)
from layers import Conv1dLayer, FcLayer, run_model_int


# 시험 전용 하드웨어 parameter와 생성 범위. 1-1 값이 아니다.
TEST_HW = HwParams(acc_width=24, bias_width=24, mult_width=12, shift_max=20, k_max=64)
TEST_CFG = GenConfig(
    in_ch=2, in_len=12, conv_layers_min=1, conv_layers_max=2, ch_max=5, kernel_max=3,
    strides=(1, 2, 4), classes=3, pe_count=4, random_models=2,
)

GENERATOR = Path(__file__).resolve().parent / 'gen_vectors.py'


def read_data_words(path):
    """hex 파일에서 // 주석과 빈 줄을 빼고 데이터 단어만 목록으로 돌려준다."""
    words = []
    for line in Path(path).read_text(encoding='ascii').splitlines():
        data = line.split('//')[0].strip()
        if data:
            words.append(data)
    return words


def all_file_bytes(folder):
    """폴더 아래 모든 파일의 {상대 경로: 내용}."""
    contents = {}
    for path in sorted(Path(folder).rglob('*')):
        if path.is_file():
            contents[str(path.relative_to(folder))] = path.read_bytes()
    return contents


class DrawTest(unittest.TestCase):
    """정수 뽑기가 양 끝을 포함한 범위 안에 있는지."""

    def test_draw_int_stays_in_range_and_reaches_both_ends(self):
        rng = random.Random('draw')
        seen = set()
        for draw_index in range(1000):
            seen.add(draw_int(rng, -2, 2))
        self.assertEqual(seen, {-2, -1, 0, 1, 2})


class ChooseMultiplierShiftTest(unittest.TestCase):
    """M이 12비트(≤ 4,095)에 들어가는 가장 큰 s (s ≤ 20)."""

    def test_scale_one(self):
        # s = 12면 M = 4,096 > 4,095. s = 11 → M = 2,048
        self.assertEqual(choose_multiplier_shift(1.0, TEST_HW), (2048, 11))

    def test_scale_half(self):
        # s = 12 → 0.5 × 4,096 = 2,048
        self.assertEqual(choose_multiplier_shift(0.5, TEST_HW), (2048, 12))

    def test_scale_one_third(self):
        # s = 14 → 5,461.3 > 4,095. s = 13 → 8,192 ÷ 3 = 2,730.67 → 2,731
        self.assertEqual(choose_multiplier_shift(1.0 / 3.0, TEST_HW), (2731, 13))

    def test_tiny_scale_uses_smallest_nonzero(self):
        # 1e−9 × 2^20 ≈ 0.001 → 0으로 반올림되므로 M = 1, s = 20
        self.assertEqual(choose_multiplier_shift(1e-9, TEST_HW), (1, 20))

    def test_too_large_scale(self):
        # s = 0에서도 5,000 > 4,095
        with self.assertRaises(ValueError):
            choose_multiplier_shift(5000.0, TEST_HW)

    def test_zero_scale(self):
        with self.assertRaises(ValueError):
            choose_multiplier_shift(0.0, TEST_HW)


class EdgeChoiceTest(unittest.TestCase):
    """경계 사례의 채널 수와 길이 고르기."""

    def test_channels_not_divisible_by_4(self):
        # 후보 3, 5, 7, 9 가운데 8 이하 → 3, 5, 7
        self.assertEqual(channels_not_divisible(4, 8), [3, 5, 7])

    def test_channels_not_divisible_by_2(self):
        # 후보 1, 3, 3(중복), 5 → 1, 3, 5
        self.assertEqual(channels_not_divisible(2, 8), [1, 3, 5])

    def test_channels_not_divisible_limited_by_ch_max(self):
        # 후보 3, 5, 7, 9 가운데 4 이하 → 3
        self.assertEqual(channels_not_divisible(4, 4), [3])

    def test_one_pe_divides_everything(self):
        self.assertEqual(channels_not_divisible(1, 8), [])

    def test_length_edge_cases(self):
        # in_ch 2, in_len 10, kernel_max 3, K_max 64 → kernel 3
        # stride 1 : min (pad 2, 길이 1), exact (pad 1, (10 + 2 − 3) mod 1 = 0 → 10)
        # stride 2 : min, exact ((10 + 2 − 3) mod 2 = 1 → 9), drop (9 + 1 = 10)
        cfg = GenConfig(
            in_ch=2, in_len=10, conv_layers_min=1, conv_layers_max=1, ch_max=4, kernel_max=3,
            strides=(1, 2), classes=2, pe_count=2, random_models=0,
        )
        cases = length_edge_cases(cfg, TEST_HW)
        self.assertEqual(cases, [
            ('edge_len_s1_min', 1, 3, 2, 1),
            ('edge_len_s1_exact', 1, 3, 1, 10),
            ('edge_len_s2_min', 2, 3, 2, 1),
            ('edge_len_s2_exact', 2, 3, 1, 9),
            ('edge_len_s2_drop', 2, 3, 1, 10),
        ])


class ConfigCheckTest(unittest.TestCase):
    """생성 범위 검사(check_config) : 받아들이는 설정에서 값 하나(또는 짝 하나)만 어긋나게 한다."""

    def make_small_cfg(self):
        """K_max 4에서 받아들이는 설정 : in_ch 2, in_len 4, ch_max 4 ≤ 4, classes 2 ≤ ch_max."""
        return GenConfig(
            in_ch=2, in_len=4, conv_layers_min=1, conv_layers_max=1, ch_max=4, kernel_max=2,
            strides=(1,), classes=2, pe_count=2, random_models=0,
        )

    def test_test_config_accepted(self):
        check_config(TEST_CFG, TEST_HW)

    def test_in_len_zero(self):
        with self.assertRaises(ValueError):
            check_config(replace(TEST_CFG, in_len=0), TEST_HW)

    def test_layers_min_above_max(self):
        # 최소 2 > 최대 1
        with self.assertRaises(ValueError):
            check_config(replace(TEST_CFG, conv_layers_min=2, conv_layers_max=1), TEST_HW)

    def test_pe_count_zero(self):
        with self.assertRaises(ValueError):
            check_config(replace(TEST_CFG, pe_count=0), TEST_HW)

    def test_random_models_negative(self):
        with self.assertRaises(ValueError):
            check_config(replace(TEST_CFG, random_models=-1), TEST_HW)

    def test_strides_empty(self):
        with self.assertRaises(ValueError):
            check_config(replace(TEST_CFG, strides=()), TEST_HW)

    def test_stride_zero(self):
        with self.assertRaises(ValueError):
            check_config(replace(TEST_CFG, strides=(0,)), TEST_HW)

    def test_small_config_accepted_with_k_max_4(self):
        hw = HwParams(acc_width=24, bias_width=24, mult_width=12, shift_max=20, k_max=4)
        check_config(self.make_small_cfg(), hw)

    def test_in_ch_above_k_max(self):
        # in_ch 5 > K_max 4 (커널 1인 층의 항 수가 in_ch)
        hw = HwParams(acc_width=24, bias_width=24, mult_width=12, shift_max=20, k_max=4)
        with self.assertRaises(ValueError):
            check_config(replace(self.make_small_cfg(), in_ch=5), hw)

    def test_in_len_above_k_max(self):
        # in_len 5 > K_max 4 (GAP의 항 수가 in_len)
        hw = HwParams(acc_width=24, bias_width=24, mult_width=12, shift_max=20, k_max=4)
        with self.assertRaises(ValueError):
            check_config(replace(self.make_small_cfg(), in_len=5), hw)

    def test_classes_above_ch_max(self):
        # classes 3 > ch_max 2
        with self.assertRaises(ValueError):
            check_config(replace(TEST_CFG, ch_max=2, classes=3), TEST_HW)


class ClampBiasTest(unittest.TestCase):
    """bias 폭 3비트의 범위 : −2^2 ~ 2^2 − 1 = −4 ~ 3."""

    def make_hw(self):
        return HwParams(acc_width=24, bias_width=3, mult_width=12, shift_max=20, k_max=64)

    def test_below_range_becomes_minus_4(self):
        self.assertEqual(clamp_bias(-100, self.make_hw()), -4)

    def test_above_range_becomes_3(self):
        self.assertEqual(clamp_bias(100, self.make_hw()), 3)

    def test_lower_edge_kept(self):
        self.assertEqual(clamp_bias(-4, self.make_hw()), -4)

    def test_upper_edge_kept(self):
        self.assertEqual(clamp_bias(3, self.make_hw()), 3)


class HexTest(unittest.TestCase):
    """16진 문자열 : 4비트 부호 있는 범위 −8 ~ 7, 부호 없는 범위 0 ~ 15."""

    def test_signed_upper_edge(self):
        self.assertEqual(signed_hex(7, 4), '7')

    def test_signed_lower_edge(self):
        # −8 = 0b1000 → 8
        self.assertEqual(signed_hex(-8, 4), '8')

    def test_signed_above_range(self):
        with self.assertRaises(ValueError):
            signed_hex(8, 4)

    def test_unsigned_upper_edge(self):
        self.assertEqual(unsigned_hex(15, 4), 'f')

    def test_unsigned_above_range(self):
        with self.assertRaises(ValueError):
            unsigned_hex(16, 4)


class AccExtremeTest(unittest.TestCase):
    """누산 항 수 경계 사례 : in_ch 2, ch_max 2, kernel_max 4, K_max 64 → 항 수 2 × 4 = 8.

    층 1 채널 0의 정확한 합 8 × 16,384 = 131,072 = 2^17, 채널 1은 8 × (−16,256) = −130,048.
    """

    def make_cfg(self):
        return GenConfig(
            in_ch=2, in_len=4, conv_layers_min=1, conv_layers_max=1, ch_max=2, kernel_max=4,
            strides=(1,), classes=2, pe_count=2, random_models=0,
        )

    def test_no_wrap_with_24_bits(self):
        # 채널 0 : 배율 100 ÷ 131,072 → s 20, M 800. 131,072 × 800 ÷ 2^20 = 100
        # 채널 1 : 배율 100 ÷ 130,048 → s 20, M 806. −130,048 × 806 ÷ 2^20 = −99.96 → −100
        layers, tensor, notes = edge_acc_extreme(random.Random('acc'), self.make_cfg(), TEST_HW)
        outputs = run_model_int(layers, tensor, TEST_HW)
        self.assertEqual(outputs[0], [[-128, -128, -128, -128], [-128, -128, -128, -128]])
        self.assertEqual(outputs[1], [[100], [-100]])

    def test_wrap_with_16_bits(self):
        # 16비트 되돌아감 : 131,072 → 0, −130,048 → −130,048 + 2 × 65,536 = 1,024
        # 채널 0 : 0 → 0. 채널 1 : 1,024 × 806 ÷ 2^20 = 0.79 → 1
        hw = HwParams(acc_width=16, bias_width=16, mult_width=12, shift_max=20, k_max=64)
        layers, tensor, notes = edge_acc_extreme(random.Random('acc'), self.make_cfg(), hw)
        outputs = run_model_int(layers, tensor, hw)
        self.assertEqual(outputs[1], [[0], [1]])
        self.assertIn('되돌아감 있음', notes[1])


class CaseFormatTest(unittest.TestCase):
    """손으로 만든 모델 하나를 write_case로 쓰고 파일 내용을 손 계산과 비교한다.

    모델 : conv(2 → 1, kernel 1, 가중치 [1, −1], bias −3) → FC(1채널 × 길이 2 → 2, 가중치 [1, 1]과 [0, −1])
    입력 x = [[5, −6], [1, 2]]
    층 0 : [5 − 1, −6 − 2] − 3 = [1, −11]
    층 1 : o0 = 1 − 11 = −10, o1 = −(−11) = 11 → argmax 1
    """

    def write_hand_case(self, folder):
        conv = Conv1dLayer(
            in_ch=2, out_ch=1, kernel=1, stride=1, pad=0,
            weights=[[[1], [-1]]], bias=[-3], multiplier=[1], shift=[0], relu=False,
        )
        fc = FcLayer(
            in_ch=1, in_len=2, out_ch=2, weights=[[[1, 1]], [[0, -1]]],
            bias=[0, 0], multiplier=[1, 1], shift=[0, 0], relu=False,
        )
        write_case(Path(folder), 'hand', 0, [conv, fc], [[5, -6], [1, 2]], TEST_HW, ['손 계산'])
        return Path(folder) / 'hand'

    def test_input_is_position_major(self):
        # t0 : c0 5, c1 1. t1 : c0 −6 = 0xfa, c1 2
        with tempfile.TemporaryDirectory() as folder:
            case_dir = self.write_hand_case(folder)
            self.assertEqual(read_data_words(case_dir / 'input.hex'), ['05', '01', 'fa', '02'])

    def test_weights_order(self):
        # 층 0 : o0 c0 = 1, o0 c1 = −1 = 0xff. 층 1 : o0 [1, 1], o1 [0, −1]
        with tempfile.TemporaryDirectory() as folder:
            case_dir = self.write_hand_case(folder)
            self.assertEqual(read_data_words(case_dir / 'weights.hex'), ['01', 'ff', '01', '01', '00', 'ff'])

    def test_requant_tables(self):
        # bias 24비트 → 6자리, −3 = 0xfffffd. M 12비트 → 3자리. s 최댓값 20 → 5비트 → 2자리
        with tempfile.TemporaryDirectory() as folder:
            case_dir = self.write_hand_case(folder)
            self.assertEqual(read_data_words(case_dir / 'bias.hex'), ['fffffd', '000000', '000000'])
            self.assertEqual(read_data_words(case_dir / 'mult.hex'), ['001', '001', '001'])
            self.assertEqual(read_data_words(case_dir / 'shift.hex'), ['00', '00', '00'])

    def test_layer_outputs_scores_argmax(self):
        # 층 0 [1, −11] → 01, f5. 층 1 [−10, 11] → f6, 0b
        with tempfile.TemporaryDirectory() as folder:
            case_dir = self.write_hand_case(folder)
            self.assertEqual(read_data_words(case_dir / 'layer0_out.hex'), ['01', 'f5'])
            self.assertEqual(read_data_words(case_dir / 'layer1_out.hex'), ['f6', '0b'])
            self.assertEqual(read_data_words(case_dir / 'scores.hex'), ['f6', '0b'])
            self.assertEqual(read_data_words(case_dir / 'argmax.hex'), ['00000001'])

    def test_hw_params_file(self):
        # A 24, bias 폭 24, W_M 12, s 최댓값 20, K_max 64
        with tempfile.TemporaryDirectory() as folder:
            case_dir = self.write_hand_case(folder)
            self.assertEqual(read_data_words(case_dir / 'hw_params.hex'),
                             ['00000018', '00000018', '0000000c', '00000014', '00000040'])

    def test_layers_file(self):
        # 층 수 2
        # 층 0 : CONV1D(0), in_ch 2, out_ch 1, in_len 2, out_len 2, kernel 1, stride 1, pad 0, relu 0, 가중치 0, 표 0
        # 층 1 : FC(1), in_ch 1, out_ch 2, in_len 2, out_len 1, kernel 칸 = in_len 2, stride 1, pad 0, relu 0,
        #        가중치 2 (층 0의 가중치 2개 뒤), 표 1 (층 0의 출력 채널 1개 뒤)
        with tempfile.TemporaryDirectory() as folder:
            case_dir = self.write_hand_case(folder)
            words = read_data_words(case_dir / 'layers.hex')
            self.assertEqual(words[0], '00000002')
            self.assertEqual(words[1:12], [
                '00000000', '00000002', '00000001', '00000002', '00000002', '00000001',
                '00000001', '00000000', '00000000', '00000000', '00000000',
            ])
            self.assertEqual(words[12:23], [
                '00000001', '00000001', '00000002', '00000002', '00000001', '00000002',
                '00000001', '00000000', '00000000', '00000002', '00000001',
            ])
            self.assertEqual(len(words), 23)


class DeterminismTest(unittest.TestCase):
    """같은 시드 → 같은 파일, 다른 시드 → 다른 파일."""

    def test_same_seed_same_files(self):
        with tempfile.TemporaryDirectory() as first, tempfile.TemporaryDirectory() as second:
            generate_all(Path(first), 11, TEST_CFG, TEST_HW)
            generate_all(Path(second), 11, TEST_CFG, TEST_HW)
            first_files = all_file_bytes(first)
            second_files = all_file_bytes(second)
            self.assertGreater(len(first_files), 0)
            self.assertEqual(first_files, second_files)

    def test_different_seed_different_files(self):
        with tempfile.TemporaryDirectory() as first, tempfile.TemporaryDirectory() as second:
            generate_all(Path(first), 11, TEST_CFG, TEST_HW)
            generate_all(Path(second), 12, TEST_CFG, TEST_HW)
            self.assertNotEqual(all_file_bytes(first), all_file_bytes(second))

    def test_case_list(self):
        # 입력 경계 3 + bias 1 + 누산 1 + 길이 (stride 1 : 2, stride 2·4 : 3씩) 8 + PE 1 + 무작위 2 = 16
        with tempfile.TemporaryDirectory() as folder:
            names = generate_all(Path(folder), 11, TEST_CFG, TEST_HW)
            self.assertEqual(len(names), 16)
            self.assertEqual(read_data_words(Path(folder) / 'cases.txt'), names)
            self.assertEqual(names[0], 'edge_input_min')
            self.assertEqual(names[-1], 'random_001')

    def test_one_pe_skips_remainder_case(self):
        # PE 1은 모든 채널 수를 나누므로 edge_pe_remainder가 빠진다 : 16 − 1 = 15개
        # skipped.txt에 사유 한 줄
        with tempfile.TemporaryDirectory() as folder:
            names = generate_all(Path(folder), 11, replace(TEST_CFG, pe_count=1), TEST_HW)
            self.assertEqual(len(names), 15)
            self.assertNotIn('edge_pe_remainder', names)
            self.assertFalse((Path(folder) / 'edge_pe_remainder').exists())
            skipped = (Path(folder) / 'skipped.txt').read_text(encoding='utf-8').splitlines()
            self.assertEqual(len(skipped), 1)
            self.assertTrue(skipped[0].startswith('edge_pe_remainder : PE 수 1'))


class CommandLineTest(unittest.TestCase):
    """명령줄 실행 : 빈 폴더에는 쓰고, 비어 있지 않은 폴더는 거부한다. 잘못된 인수는 역추적 없이 종료 코드 2로 멈춘다."""

    def command(self, out_dir):
        return [
            sys.executable, '-B', str(GENERATOR), '--out', str(out_dir), '--seed', '3',
            '--acc-width', '24', '--bias-width', '24', '--mult-width', '12', '--shift-max', '20', '--k-max', '64',
            '--pe-count', '4', '--in-ch', '2', '--in-len', '12', '--conv-layers-min', '1', '--conv-layers-max', '2',
            '--ch-max', '5', '--kernel-max', '3', '--strides', '1,2,4', '--classes', '3', '--random-models', '1',
        ]

    def test_writes_into_new_folder(self):
        with tempfile.TemporaryDirectory() as folder:
            out_dir = Path(folder) / 'vectors'
            result = subprocess.run(self.command(out_dir), capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue((out_dir / 'cases.txt').is_file())
            self.assertTrue((out_dir / 'generator.txt').is_file())

    def test_refuses_non_empty_folder(self):
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / 'old.txt').write_text('x', encoding='ascii')
            result = subprocess.run(self.command(folder), capture_output=True, text=True)
            self.assertEqual(result.returncode, 2)

    def test_bias_wider_than_acc_stops_without_traceback(self):
        # 기존 인수에서 bias 폭만 25로 바꾼다. 25 > A 24 → check_hw_params의 ValueError (CA9 : bias 폭 ≤ A)
        # main이 잡아 "멈춤 : …" 한 줄과 종료 코드 2로 끝낸다. 검사가 폴더를 만들기 전이라 폴더가 생기지 않고,
        # "일부 사례만 남았다" 안내도 나오지 않는다
        with tempfile.TemporaryDirectory() as folder:
            out_dir = Path(folder) / 'vectors'
            command = self.command(out_dir)
            command[command.index('--bias-width') + 1] = '25'
            result = subprocess.run(command, capture_output=True, text=True)
            self.assertEqual(result.returncode, 2)
            self.assertIn('멈춤 :', result.stderr)
            self.assertNotIn('Traceback', result.stderr)
            self.assertNotIn('Traceback', result.stdout)
            self.assertNotIn('일부 사례만 남았다', result.stderr)
            self.assertFalse(out_dir.exists())

    def test_mult_width_one_stops_after_partial_cases(self):
        # 기존 인수에서 W_M만 1로 바꾼다. M ≤ 2^1 − 1 = 1이라 s = 0에서 배율 1.5 이상을 담지 못한다
        # (M = ⌊배율 + 0.5⌋ ≥ 2). 시드 3에서 경계 사례는 edge_input_min ~ edge_len_s1_exact(7개)까지 쓰이고,
        # edge_len_s2_min(입력 길이 1이라 누산이 작아 배율 4.11)에서 choose_multiplier_shift가 ValueError를 낸다
        # main은 "멈춤 : …"과 "일부 사례만 남았다" 안내를 쓰고 종료 코드 2. cases.txt는 끝에 쓰므로 없다
        with tempfile.TemporaryDirectory() as folder:
            out_dir = Path(folder) / 'vectors'
            command = self.command(out_dir)
            command[command.index('--mult-width') + 1] = '1'
            result = subprocess.run(command, capture_output=True, text=True)
            self.assertEqual(result.returncode, 2)
            self.assertIn('멈춤 :', result.stderr)
            self.assertNotIn('Traceback', result.stderr)
            self.assertNotIn('Traceback', result.stdout)
            self.assertIn('일부 사례만 남았다', result.stderr)
            self.assertTrue((out_dir / 'edge_input_min').is_dir())
            self.assertTrue((out_dir / 'edge_len_s1_exact').is_dir())
            self.assertFalse((out_dir / 'edge_len_s2_min').exists())
            self.assertFalse((out_dir / 'cases.txt').exists())

    def test_one_pe_reports_skipped_case(self):
        # 기존 인수에서 PE 수만 1로 바꾼다. edge_pe_remainder가 빠져
        # 사례 수 = 입력 경계 3 + bias 1 + 누산 1 + 길이 (stride 1 : 2, stride 2·4 : 3씩) 8 + 무작위 1 = 14
        # stdout에 "건너뛴 사례 :"와 skipped.txt의 사유 줄
        with tempfile.TemporaryDirectory() as folder:
            out_dir = Path(folder) / 'vectors'
            command = self.command(out_dir)
            command[command.index('--pe-count') + 1] = '1'
            result = subprocess.run(command, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('사례 14개', result.stdout)
            self.assertIn('건너뛴 사례 :', result.stdout)
            self.assertIn('edge_pe_remainder : PE 수 1', result.stdout)


if __name__ == '__main__':
    unittest.main()

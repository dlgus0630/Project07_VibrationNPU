"""생성된 Python 모듈 시험 : 디스크립터·재양자화 표 항목 인코딩 → 디코딩 왕복, 폭 밖 값 거부,
기준 모델(model/ref)의 층 객체를 인코딩한 워드(손 계산), 규칙 상수와 기준 모델의 일치.

실행 (저장소 루트에서) : python3 -B -m unittest discover -s spec -p 'test_*.py' -v
시험용 사양(spec/test_specs/small.toml)으로 만든 모듈을 쓴다. 그 사양의 디스크립터 배치 (손 계산) :
    워드 0 : kind [1:0], act [2], last [3], src [5:4], dst [7:6], kernel [10:8], stride [13:11], pad [16:14]
    워드 1 : in_ch [3:0], out_ch [7:4]
    워드 2 : in_len [5:0], out_len [11:6]
    워드 3 : src_off [8:0]   워드 4 : dst_off [8:0]   워드 5 : w_off [10:0]   워드 6 : q_off [5:0]
재양자화 표 항목 : 워드 0 bias [19:0] (부호 있음), 워드 1 mult [11:0], shift [16:12]
"""
import sys
import unittest

from spec_test_helpers import REPO, generate, load_generated_module, small_spec_text, work_dir

sys.path.insert(0, str(REPO / 'model' / 'ref'))
from arith import INT8_MAX, INT8_MIN, HwParams, min_acc_width  # noqa: E402  (model/ref를 모듈 경로에 넣은 뒤)
from layers import Conv1dLayer, FcLayer, check_model  # noqa: E402


# 시험용 사양과 같은 하드웨어 parameter (시험 전용 값)
TEST_HW = HwParams(acc_width=24, bias_width=20, mult_width=12, shift_max=20, k_max=60)


def weights_of(out_ch, in_ch, length):
    """[out_ch][in_ch][length] 가중치. 값은 시험에 상관없어 작은 결정적 값을 쓴다."""
    weights = []
    for out_c in range(out_ch):
        per_out = []
        for in_c in range(in_ch):
            row = []
            for position in range(length):
                row.append((out_c + in_c + position) % 5 - 2)
            per_out.append(row)
        weights.append(per_out)
    return weights


class GeneratedModuleTest(unittest.TestCase):
    """시험용 사양으로 만든 accel_spec.py를 한 번 만들어 모든 사례가 함께 쓴다."""

    @classmethod
    def setUpClass(cls):
        cls.folder = work_dir()
        cls.spec = load_generated_module(generate(cls.folder.name, small_spec_text()))

    @classmethod
    def tearDownClass(cls):
        cls.folder.cleanup()


class DescriptorRoundTripTest(GeneratedModuleTest):
    """디스크립터 인코딩 → 디코딩이 같은 값을 돌려주는지."""

    def test_all_zero(self):
        m = self.spec
        desc = m.Descriptor(kind=0, act=0, last=0, src=0, dst=0, kernel=0, stride=0, pad=0,
                            in_ch=0, out_ch=0, in_len=0, out_len=0, src_off=0, dst_off=0, w_off=0, q_off=0)
        words = m.encode_descriptor(desc)
        self.assertEqual(words, [0, 0, 0, 0, 0, 0, 0])
        self.assertEqual(m.decode_descriptor(words), desc)

    def test_every_field_at_its_largest_value(self):
        # 필드마다 그 폭의 최댓값 2^W − 1. 워드 0은 [16:0]이 모두 1, 워드 1 [7:0], 워드 2 [11:0], ...
        m = self.spec
        desc = m.Descriptor(kind=3, act=1, last=1, src=3, dst=3, kernel=7, stride=7, pad=7,
                            in_ch=15, out_ch=15, in_len=63, out_len=63, src_off=511, dst_off=511, w_off=2047, q_off=63)
        words = m.encode_descriptor(desc)
        self.assertEqual(words, [0x1FFFF, 0xFF, 0xFFF, 0x1FF, 0x1FF, 0x7FF, 0x3F])
        self.assertEqual(m.decode_descriptor(words), desc)

    def test_mixed_values(self):
        m = self.spec
        desc = m.Descriptor(kind=m.KIND_GAP, act=m.ACT_RELU, last=0, src=m.BUF_ACT_B, dst=m.BUF_ACT_A,
                            kernel=0, stride=0, pad=0, in_ch=9, out_ch=9, in_len=17, out_len=1,
                            src_off=300, dst_off=7, w_off=0, q_off=41)
        self.assertEqual(m.decode_descriptor(m.encode_descriptor(desc)), desc)

    def test_value_wider_than_field_is_rejected(self):
        # kernel 폭 3비트 → 0 ~ 7. 8은 거부
        m = self.spec
        desc = m.Descriptor(kind=0, act=0, last=0, src=0, dst=0, kernel=8, stride=1, pad=0,
                            in_ch=1, out_ch=1, in_len=1, out_len=1, src_off=0, dst_off=0, w_off=0, q_off=0)
        with self.assertRaisesRegex(ValueError, 'kernel 8 : 3비트 부호 없는 범위 0 ~ 7 밖'):
            m.encode_descriptor(desc)

    def test_negative_value_is_rejected(self):
        m = self.spec
        desc = m.Descriptor(kind=0, act=0, last=0, src=0, dst=0, kernel=1, stride=1, pad=0,
                            in_ch=1, out_ch=1, in_len=1, out_len=1, src_off=-1, dst_off=0, w_off=0, q_off=0)
        with self.assertRaisesRegex(ValueError, 'src_off -1'):
            m.encode_descriptor(desc)

    def test_reserved_bit_is_rejected_on_decode(self):
        # 워드 0의 비트 17은 예약 (pad가 [16:14])
        m = self.spec
        with self.assertRaisesRegex(ValueError, '디스크립터 워드 0 : 예약 비트 0x00020000가 0이 아니다'):
            m.decode_descriptor([1 << 17, 0, 0, 0, 0, 0, 0])

    def test_wrong_word_count_is_rejected_on_decode(self):
        m = self.spec
        with self.assertRaisesRegex(ValueError, '워드 6개 — 7개여야 한다'):
            m.decode_descriptor([0, 0, 0, 0, 0, 0])


class ReferenceLayerEncodingTest(GeneratedModuleTest):
    """model/ref의 층 객체와 check_model 크기로 디스크립터를 채워 인코딩한 워드 (손 계산)."""

    def test_conv1d_layer_by_hand(self):
        # 준비 : 입력 [3][11], CONV1D 3 → 5채널, kernel 3, stride 2, pad 1, ReLU. 첫 층이라 입력 링에서 읽고 A에 쓴다
        layer = Conv1dLayer(in_ch=3, out_ch=5, kernel=3, stride=2, pad=1, weights=weights_of(5, 3, 3),
                            bias=[0] * 5, multiplier=[1] * 5, shift=[0] * 5, relu=True)
        shape = check_model([layer], 3, 11, TEST_HW)[0]
        self.assertEqual(shape.out_len, 6)     # ⌊(11 + 2 × 1 − 3) ÷ 2⌋ + 1 = 6 (CA13)
        m = self.spec
        desc = m.Descriptor(kind=m.KIND_CONV1D, act=m.ACT_RELU, last=0, src=m.BUF_INPUT_RING, dst=m.BUF_ACT_A,
                            kernel=layer.kernel, stride=layer.stride, pad=layer.pad,
                            in_ch=shape.in_ch, out_ch=shape.out_ch, in_len=shape.in_len, out_len=shape.out_len,
                            src_off=0, dst_off=0, w_off=0, q_off=0)
        # 실행
        words = m.encode_descriptor(desc)
        # 확인 (손 계산)
        #   워드 0 = act 1 << 2 (0x4) + dst 1 << 6 (0x40) + kernel 3 << 8 (0x300) + stride 2 << 11 (0x1000)
        #            + pad 1 << 14 (0x4000) = 0x5344
        #   워드 1 = in_ch 3 + out_ch 5 << 4 = 0x53
        #   워드 2 = in_len 11 + out_len 6 << 6 = 11 + 384 = 395 = 0x18B
        self.assertEqual(words, [0x5344, 0x53, 0x18B, 0, 0, 0, 0])

    def test_fc_layer_after_conv_by_hand(self):
        # 준비 : 위 CONV1D 뒤의 FC [5][6] → 4클래스, 마지막 층. A에서 읽고 결과 버퍼에 쓴다.
        # 가중치는 CONV1D 5 × 3 × 3 = 45 B 뒤, 재양자화 표는 CONV1D 출력 채널 5개 뒤 (CA15 : FC는 kernel·stride·pad 0)
        conv = Conv1dLayer(in_ch=3, out_ch=5, kernel=3, stride=2, pad=1, weights=weights_of(5, 3, 3),
                           bias=[0] * 5, multiplier=[1] * 5, shift=[0] * 5, relu=True)
        fc = FcLayer(in_ch=5, in_len=6, out_ch=4, weights=weights_of(4, 5, 6),
                     bias=[0] * 4, multiplier=[1] * 4, shift=[0] * 4, relu=False)
        shapes = check_model([conv, fc], 3, 11, TEST_HW)
        shape = shapes[1]
        self.assertEqual(shape.terms, 30)      # 누산 항 수 in_ch × in_len = 30 ≤ K_max 60
        m = self.spec
        desc = m.Descriptor(kind=m.KIND_FC, act=m.ACT_NONE, last=1, src=m.BUF_ACT_A, dst=m.BUF_RESULT,
                            kernel=0, stride=0, pad=0,
                            in_ch=shape.in_ch, out_ch=shape.out_ch, in_len=shape.in_len, out_len=shape.out_len,
                            src_off=0, dst_off=0, w_off=5 * 3 * 3, q_off=conv.out_ch)
        # 실행
        words = m.encode_descriptor(desc)
        # 확인 (손 계산)
        #   워드 0 = kind 1 + last 1 << 3 (0x8) + src 1 << 4 (0x10) + dst 3 << 6 (0xC0) = 0xD9
        #   워드 1 = 5 + 4 << 4 = 0x45,  워드 2 = 6 + 1 << 6 = 0x46,  워드 5 = 45 = 0x2D,  워드 6 = 5
        self.assertEqual(words, [0xD9, 0x45, 0x46, 0, 0, 0x2D, 5])
        self.assertEqual(m.decode_descriptor(words), desc)


class RequantEntryTest(GeneratedModuleTest):
    """재양자화 표 항목 : 부호 있는 bias, 부호 없는 M, s."""

    def test_negative_bias_by_hand(self):
        # bias −3 → 20비트 2의 보수 0xFFFFD. 워드 1 = mult 1000 (0x3E8) + shift 12 << 12 (0xC000) = 0xC3E8
        m = self.spec
        entry = m.RequantEntry(bias=-3, mult=1000, shift=12)
        words = m.encode_requant_entry(entry)
        self.assertEqual(words, [0x000FFFFD, 0x0000C3E8])
        self.assertEqual(m.decode_requant_entry(words), entry)

    def test_bias_extremes_round_trip(self):
        m = self.spec
        lowest = m.RequantEntry(bias=-(1 << 19), mult=0, shift=0)
        highest = m.RequantEntry(bias=(1 << 19) - 1, mult=4095, shift=31)
        self.assertEqual(m.encode_requant_entry(lowest), [0x80000, 0])
        self.assertEqual(m.decode_requant_entry(m.encode_requant_entry(lowest)), lowest)
        self.assertEqual(m.decode_requant_entry(m.encode_requant_entry(highest)), highest)

    def test_bias_outside_its_width_is_rejected(self):
        m = self.spec
        with self.assertRaisesRegex(ValueError, 'bias 524288 : 20비트 부호 있는 범위 -524288 ~ 524287 밖'):
            m.encode_requant_entry(m.RequantEntry(bias=1 << 19, mult=0, shift=0))


class ReferenceModelAgreementTest(GeneratedModuleTest):
    """생성된 상수가 기준 모델(model/ref)의 정의와 같은지."""

    def test_saturation_range_matches_reference_model(self):
        self.assertEqual(self.spec.SAT_MIN, INT8_MIN)
        self.assertEqual(self.spec.SAT_MAX, INT8_MAX)

    def test_a_min_matches_reference_model(self):
        self.assertEqual(self.spec.A_MIN, min_acc_width(60))

    def test_rule_names_and_decisions(self):
        m = self.spec
        self.assertEqual(m.RULE_ROUNDING, 'add_half_shift')
        self.assertEqual(m.RULE_ROUNDING_DECISION, 'CA10')
        self.assertEqual(m.RULE_RELU_POSITION, 'before_saturation')
        self.assertEqual(m.RULE_RELU_POSITION_DECISION, 'CA8')
        self.assertEqual(m.RULE_GAP_MODE, 'single_pe')          # model/perf의 gap_mode 이름과 같다
        self.assertEqual(m.RULE_ROUNDING_ADD_HALF_SHIFT, 1)

    def test_layer_kind_codes_match_vector_format(self):
        # model/ref 벡터 형식 layers.hex의 종류 번호 (README 6절) : CONV1D 0, FC 1, GAP 2
        try:
            import gen_vectors
        except ImportError as exc:
            self.skipTest(f'model/ref/gen_vectors를 읽지 못했다 ({exc})')
        self.assertEqual(self.spec.KIND_CONV1D, gen_vectors.TYPE_CODE_CONV1D)
        self.assertEqual(self.spec.KIND_FC, gen_vectors.TYPE_CODE_FC)
        self.assertEqual(self.spec.KIND_GAP, gen_vectors.TYPE_CODE_GAP)

    def test_stride_set_and_mask(self):
        # stride {1, 2, 4} → 비트 1, 2, 4 = 0b10110
        self.assertEqual(self.spec.STRIDE_SET, (1, 2, 4))
        self.assertEqual(self.spec.STRIDE_ALLOWED, 0b10110)
        self.assertEqual(self.spec.STRIDE_MAX, 4)


if __name__ == '__main__':
    unittest.main()

"""기준 모델(model/ref)과의 일치 시험 : 층 크기, 누산 항 수, 유효 MAC이 check_model의 LayerShape와 같은지.

실행 (저장소 루트에서) : python3 -B -m unittest discover -s model/perf -p 'test_*.py' -v
기준 모델의 층 객체를 그대로 받아 LayerSpec으로 바꾸고, 같은 층을 check_model로 검사한 결과와 비교한다.
하드웨어 parameter와 층 크기는 시험 전용 값이고 1-1 값이 아니다.
"""
import unittest

from cycle_model import predict_inference
from hardware import GAP_SINGLE_PE, HardwareParams
from shapes import specs_from_ref_layers

# shapes가 model/ref를 모듈 경로에 넣은 뒤에 기준 모델을 불러온다.
from arith import HwParams  # noqa: E402
from layers import Conv1dLayer, FcLayer, GapLayer, check_model  # noqa: E402


# 시험 전용 기준 모델 parameter. 1-1 값이 아니다.
REF_HW = HwParams(acc_width=24, bias_width=24, mult_width=12, shift_max=20, k_max=64)

# 시험 전용 성능 모델 parameter. 1-1 값이 아니다.
PERF_HW = HardwareParams(
    pe_count=2, mul_stages=1, requant_units=2, requant_stages=1, mem_read_latency=1,
    act_read_bytes=1, weight_read_bytes=2, out_write_bytes=2, clock_mhz=100.0,
    descriptor_read_cycles=1, layer_switch_cycles=1, gap_mode=GAP_SINGLE_PE,
)


def ones_weights(out_ch, in_ch, length):
    """모양이 [out_ch][in_ch][length]이고 값이 모두 1인 가중치."""
    weights = []
    for out_c in range(out_ch):
        per_input = []
        for in_c in range(in_ch):
            per_input.append([1] * length)
        weights.append(per_input)
    return weights


def ref_conv(in_ch, out_ch, kernel, stride, pad):
    """기준 모델 CONV1D 층 (가중치 1, bias 0, M 1, s 0)."""
    return Conv1dLayer(
        in_ch=in_ch, out_ch=out_ch, kernel=kernel, stride=stride, pad=pad,
        weights=ones_weights(out_ch, in_ch, kernel),
        bias=[0] * out_ch, multiplier=[1] * out_ch, shift=[0] * out_ch, relu=True,
    )


def ref_gap(channels):
    """기준 모델 GAP 층 (bias 0, M 1, s 0)."""
    return GapLayer(channels=channels, bias=[0] * channels, multiplier=[1] * channels, shift=[0] * channels, relu=False)


def ref_fc(in_ch, in_len, out_ch):
    """기준 모델 FC 층 (가중치 1, bias 0, M 1, s 0)."""
    return FcLayer(
        in_ch=in_ch, in_len=in_len, out_ch=out_ch,
        weights=ones_weights(out_ch, in_ch, in_len),
        bias=[0] * out_ch, multiplier=[1] * out_ch, shift=[0] * out_ch, relu=False,
    )


class ConvGapFcTest(unittest.TestCase):
    """CONV1D(3 → 4, k 3, s 2, p 1) → GAP → FC(4 → 2), 입력 3×10."""

    def setUp(self):
        self.layers = [ref_conv(3, 4, 3, 2, 1), ref_gap(4), ref_fc(4, 1, 2)]
        self.shapes = check_model(self.layers, 3, 10, REF_HW)
        self.specs = specs_from_ref_layers(self.layers, 3, 10)
        self.inference = predict_inference(self.specs, PERF_HW)

    def test_conv_layer(self):
        # out_len = (10 + 2 − 3) ÷ 2 + 1 = 5, 항 수 3 × 3 = 9, MAC = 4 × 5 × 9 = 180
        shape = self.shapes[0]
        spec = self.specs[0]
        self.assertEqual(spec.in_ch, shape.in_ch)
        self.assertEqual(spec.in_len, shape.in_len)
        self.assertEqual(spec.out_ch, shape.out_ch)
        self.assertEqual(spec.out_len, shape.out_len)
        self.assertEqual(spec.terms, shape.terms)
        self.assertEqual(self.inference.layers[0].mac, shape.out_ch * shape.out_len * shape.terms)
        self.assertEqual(self.inference.layers[0].mac, 180)

    def test_gap_layer(self):
        # 항 수 = in_len 5, 누산 횟수 = 4 × 5 = 20, 유효 MAC 0
        shape = self.shapes[1]
        spec = self.specs[1]
        self.assertEqual(spec.in_ch, shape.in_ch)
        self.assertEqual(spec.in_len, shape.in_len)
        self.assertEqual(spec.out_ch, shape.out_ch)
        self.assertEqual(spec.out_len, shape.out_len)
        self.assertEqual(spec.terms, shape.terms)
        self.assertEqual(self.inference.layers[1].gap_accumulations, shape.out_ch * shape.terms)
        self.assertEqual(self.inference.layers[1].gap_accumulations, 20)
        self.assertEqual(self.inference.layers[1].mac, 0)

    def test_fc_layer(self):
        # GAP 뒤 in_len 1, 항 수 4 × 1 = 4, MAC = 2 × 4 = 8
        shape = self.shapes[2]
        spec = self.specs[2]
        self.assertEqual(spec.in_ch, shape.in_ch)
        self.assertEqual(spec.in_len, shape.in_len)
        self.assertEqual(spec.out_ch, shape.out_ch)
        self.assertEqual(spec.out_len, shape.out_len)
        self.assertEqual(spec.terms, shape.terms)
        self.assertEqual(self.inference.layers[2].mac, shape.out_ch * shape.out_len * shape.terms)
        self.assertEqual(self.inference.layers[2].mac, 8)


class ConvFcWithoutGapTest(unittest.TestCase):
    """CONV1D(2 → 3, k 4, s 4, p 0) → FC(3×3 → 2), 입력 2×12. FC의 in_len이 1이 아니다."""

    def setUp(self):
        self.layers = [ref_conv(2, 3, 4, 4, 0), ref_fc(3, 3, 2)]
        self.shapes = check_model(self.layers, 2, 12, REF_HW)
        self.specs = specs_from_ref_layers(self.layers, 2, 12)
        self.inference = predict_inference(self.specs, PERF_HW)

    def test_conv_layer(self):
        # out_len = (12 − 4) ÷ 4 + 1 = 3, 항 수 2 × 4 = 8, MAC = 3 × 3 × 8 = 72
        shape = self.shapes[0]
        self.assertEqual(self.specs[0].out_len, shape.out_len)
        self.assertEqual(self.specs[0].terms, shape.terms)
        self.assertEqual(self.inference.layers[0].mac, shape.out_ch * shape.out_len * shape.terms)
        self.assertEqual(self.inference.layers[0].mac, 72)

    def test_fc_layer(self):
        # 항 수 = in_ch × in_len = 3 × 3 = 9, MAC = 2 × 9 = 18
        shape = self.shapes[1]
        self.assertEqual(self.specs[1].in_len, shape.in_len)
        self.assertEqual(self.specs[1].terms, shape.terms)
        self.assertEqual(self.inference.layers[1].mac, shape.out_ch * shape.out_len * shape.terms)
        self.assertEqual(self.inference.layers[1].mac, 18)


class MismatchTest(unittest.TestCase):
    """앞 층 출력과 다음 층 입력이 다르면 거부한다 (기준 모델 check_model과 같은 판정)."""

    def test_fc_input_length_mismatch(self):
        # CONV1D 출력 3×3인데 FC가 3×2를 기대한다
        layers = [ref_conv(2, 3, 4, 4, 0), ref_fc(3, 2, 2)]
        with self.assertRaises(ValueError):
            specs_from_ref_layers(layers, 2, 12)
        with self.assertRaises(ValueError):
            check_model(layers, 2, 12, REF_HW)


if __name__ == '__main__':
    unittest.main()

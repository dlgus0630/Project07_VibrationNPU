"""cycle_model.py, latency.py, hardware.py, model_json.py 시험.

실행 (저장소 루트에서) : python3 -B -m unittest discover -s model/perf -p 'test_*.py' -v
기대값은 모두 손으로 계산해 주석에 적었다. 하드웨어 parameter와 층 크기는 시험 전용 값이고 1-1 값이 아니다.
"""
import unittest

from cycle_model import predict_inference, predict_layer
from hardware import (
    GAP_DIAGONAL_FC,
    GAP_SINGLE_PE,
    GAP_WIDE_ACTIVATION,
    HardwareParams,
    hardware_file_from_dict,
    hardware_for_pe_count,
)
from latency import (
    LatencyInputs,
    hop_seconds,
    latency_for,
    latency_max_seconds,
    latency_mean_seconds,
    window_seconds,
)
from model_json import model_from_dict
from shapes import conv1d_spec, fc_spec, gap_spec, valid_window_positions


def make_hw(pe_count, requant_units, act_read_bytes, weight_read_bytes, out_write_bytes, gap_mode):
    """시험 전용 하드웨어 parameter. 1-1 값이 아니다.

    고정 비용 쪽 값은 모든 시험에서 같다 : 디스크립터 3, 읽기 지연 1, 곱셈 단수 1(PE 지연 1 + 2 = 3),
    재양자화 단수 2, 층 전환 2, 100 MHz. 그래서 고정 비용 = 3 + 1 + 3 + 마지막 배출 + 2 + 2 = 11 + 마지막 배출.
    """
    return HardwareParams(
        pe_count=pe_count,
        mul_stages=1,
        requant_units=requant_units,
        requant_stages=2,
        mem_read_latency=1,
        act_read_bytes=act_read_bytes,
        weight_read_bytes=weight_read_bytes,
        out_write_bytes=out_write_bytes,
        clock_mhz=100.0,
        descriptor_read_cycles=3,
        layer_switch_cycles=2,
        gap_mode=gap_mode,
    )


def sample_hardware_dict():
    """하드웨어 JSON 시험용 dict. 시험 전용 값이다."""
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


class ConvCycleTest(unittest.TestCase):
    """CONV1D 계산 사이클 = ⌈out_ch ÷ N⌉ × out_len × in_ch × k (CA1)."""

    def test_pe_count_divides_out_ch(self):
        # in 2×8, out_ch 8, k 3, s 1, p 1 → out_len = (8 + 2 − 3) ÷ 1 + 1 = 8, 항 수 2 × 3 = 6
        # N 4 : ⌈8 ÷ 4⌉ × 8 × 6 = 2 × 48 = 96. 유효 MAC = 8 × 8 × 6 = 384
        spec = conv1d_spec(in_ch=2, in_len=8, out_ch=8, kernel=3, stride=1, pad=1)
        prediction = predict_layer(0, spec, make_hw(4, 4, 1, 4, 4, GAP_SINGLE_PE))
        self.assertEqual(spec.out_len, 8)
        self.assertEqual(spec.terms, 6)
        self.assertEqual(prediction.compute_cycles, 96)
        self.assertEqual(prediction.mac, 384)

    def test_pe_count_does_not_divide_out_ch(self):
        # out_ch 6, N 4 : ⌈6 ÷ 4⌉ = 2 묶음이라 사이클은 out_ch 8과 같은 2 × 8 × 6 = 96
        # 유효 MAC = 6 × 8 × 6 = 288. 둘째 묶음은 PE 4개 가운데 2개만 쓴다
        spec = conv1d_spec(in_ch=2, in_len=8, out_ch=6, kernel=3, stride=1, pad=1)
        prediction = predict_layer(0, spec, make_hw(4, 4, 1, 4, 4, GAP_SINGLE_PE))
        self.assertEqual(prediction.compute_cycles, 96)
        self.assertEqual(prediction.mac, 288)

    def test_stride_2_output_length(self):
        # in 1×9, k 3, s 2, p 0 → out_len = (9 − 3) ÷ 2 + 1 = 4. out_ch 3, N 2 : ⌈3 ÷ 2⌉ × 4 × 3 = 24
        spec = conv1d_spec(in_ch=1, in_len=9, out_ch=3, kernel=3, stride=2, pad=0)
        prediction = predict_layer(0, spec, make_hw(2, 2, 1, 2, 2, GAP_SINGLE_PE))
        self.assertEqual(spec.out_len, 4)
        self.assertEqual(prediction.compute_cycles, 24)

    def test_buffer_bytes(self):
        # 입력 안 창 위치 : 출력 8곳 × 탭 3 = 24쌍에서 패딩 2쌍(t 0의 −1, t 7의 8)을 빼면 22
        # 활성화 읽기 = ⌈8 ÷ 4⌉ × in_ch 2 × 22 = 88, 가중치 읽기 = MAC 384, 출력 쓰기 = 8 × 8 = 64
        spec = conv1d_spec(in_ch=2, in_len=8, out_ch=8, kernel=3, stride=1, pad=1)
        prediction = predict_layer(0, spec, make_hw(4, 4, 1, 4, 4, GAP_SINGLE_PE))
        self.assertEqual(valid_window_positions(spec), 22)
        self.assertEqual(prediction.act_read_bytes, 88)
        self.assertEqual(prediction.weight_read_bytes, 384)
        self.assertEqual(prediction.out_write_bytes, 64)


class FcCycleTest(unittest.TestCase):
    """FC 계산 사이클 = ⌈out_ch ÷ N⌉ × in_ch × in_len (CA1, CA15)."""

    def test_fc_cycles_and_mac(self):
        # in 4×2, out_ch 3, N 2 : 항 수 4 × 2 = 8, ⌈3 ÷ 2⌉ × 1 × 8 = 16. 유효 MAC = 3 × 8 = 24
        spec = fc_spec(in_ch=4, in_len=2, out_ch=3)
        prediction = predict_layer(0, spec, make_hw(2, 2, 1, 2, 2, GAP_SINGLE_PE))
        self.assertEqual(spec.terms, 8)
        self.assertEqual(prediction.compute_cycles, 16)
        self.assertEqual(prediction.mac, 24)

    def test_fc_buffer_bytes(self):
        # 활성화 읽기 = ⌈3 ÷ 2⌉ × 4 × 2 = 16, 가중치 읽기 = 24, 출력 쓰기 = 3
        spec = fc_spec(in_ch=4, in_len=2, out_ch=3)
        prediction = predict_layer(0, spec, make_hw(2, 2, 1, 2, 2, GAP_SINGLE_PE))
        self.assertEqual(prediction.act_read_bytes, 16)
        self.assertEqual(prediction.weight_read_bytes, 24)
        self.assertEqual(prediction.out_write_bytes, 3)


class GapModeTest(unittest.TestCase):
    """GAP 처리 방식 세 가지 (CA14). 채널 5, 길이 6, N 2. 누산 횟수는 셋 다 5 × 6 = 30, 유효 MAC 0."""

    def test_diagonal_fc(self):
        # (a) ⌈5 ÷ 2⌉ × 5 × 6 = 3 × 30 = 90. 출력 하나의 누산 슬롯 5 × 6 = 30
        # 활성화 읽기 3 × 30 = 90, 대각 가중치 읽기 5 × 5 × 6 = 150
        spec = gap_spec(channels=5, in_len=6)
        prediction = predict_layer(0, spec, make_hw(2, 2, 1, 2, 2, GAP_DIAGONAL_FC))
        self.assertEqual(prediction.compute_cycles, 90)
        self.assertEqual(prediction.hardware_terms, 30)
        self.assertEqual(prediction.act_read_bytes, 90)
        self.assertEqual(prediction.weight_read_bytes, 150)
        self.assertEqual(prediction.gap_accumulations, 30)
        self.assertEqual(prediction.mac, 0)

    def test_single_pe(self):
        # (b) 5 × 6 = 30. 활성화 읽기 30, 가중치 읽기 0 (상수 1)
        spec = gap_spec(channels=5, in_len=6)
        prediction = predict_layer(0, spec, make_hw(2, 2, 1, 2, 2, GAP_SINGLE_PE))
        self.assertEqual(prediction.compute_cycles, 30)
        self.assertEqual(prediction.hardware_terms, 6)
        self.assertEqual(prediction.act_read_bytes, 30)
        self.assertEqual(prediction.weight_read_bytes, 0)
        self.assertEqual(prediction.gap_accumulations, 30)

    def test_wide_activation(self):
        # (c) ⌈5 ÷ 2⌉ × 6 = 18. 활성화 포트 2 B면 제한이 없다. 활성화 읽기 30, 가중치 0
        spec = gap_spec(channels=5, in_len=6)
        prediction = predict_layer(0, spec, make_hw(2, 2, 2, 2, 2, GAP_WIDE_ACTIVATION))
        self.assertEqual(prediction.compute_cycles, 18)
        self.assertEqual(prediction.limited_compute_cycles, 18)
        self.assertFalse(prediction.bandwidth.act_limited)
        self.assertEqual(prediction.act_read_bytes, 30)
        self.assertEqual(prediction.weight_read_bytes, 0)

    def test_wide_activation_needs_n_byte_port(self):
        # (c)에서 활성화 포트 1 B : 묶음 n 2, 2, 1 → 슬롯 클럭 2, 2, 1
        # 제한 사이클 = 6 × 2 + 6 × 2 + 6 × 1 = 30 (CA1 식 18보다 12 많다)
        spec = gap_spec(channels=5, in_len=6)
        prediction = predict_layer(0, spec, make_hw(2, 2, 1, 2, 2, GAP_WIDE_ACTIVATION))
        self.assertEqual(prediction.compute_cycles, 18)
        self.assertEqual(prediction.limited_compute_cycles, 30)
        self.assertTrue(prediction.bandwidth.act_limited)
        self.assertEqual(prediction.bandwidth.act_need, 2)


class BubbleTest(unittest.TestCase):
    """재양자화 배출 거품 (CA7) : 앞 묶음 배출 ⌈n ÷ R⌉ − 다음 묶음 누산 슬롯, 0보다 클 때만."""

    def test_small_fc_with_one_requantizer_has_bubble(self):
        # FC in 2×1, out_ch 16, N 8, R 1 : 항 수 2, 출력 묶음 2개, 배출 ⌈8 ÷ 1⌉ = 8
        # 묶음 사이 한 번 : 거품 8 − 2 = 6. 계산 2 × 2 = 4, 고정 11 + 8 = 19, 전체 4 + 6 + 19 = 29
        spec = fc_spec(in_ch=2, in_len=1, out_ch=16)
        prediction = predict_layer(0, spec, make_hw(8, 1, 1, 8, 8, GAP_SINGLE_PE))
        self.assertEqual(prediction.compute_cycles, 4)
        self.assertEqual(prediction.bubble_cycles, 6)
        self.assertEqual(prediction.fixed.last_drain, 8)
        self.assertEqual(prediction.total_cycles, 29)

    def test_conv_kernel_1_bubble_every_position(self):
        # CONV1D in 1×4, out_ch 4, k 1 : out_len 4, 항 수 1. N 4, R 1 : 배출 4
        # 출력 묶음 4개 사이 세 번 × (4 − 1) = 9
        spec = conv1d_spec(in_ch=1, in_len=4, out_ch=4, kernel=1, stride=1, pad=0)
        prediction = predict_layer(0, spec, make_hw(4, 1, 1, 4, 4, GAP_SINGLE_PE))
        self.assertEqual(prediction.compute_cycles, 4)
        self.assertEqual(prediction.bubble_cycles, 9)

    def test_requantizer_per_pe_has_no_bubble(self):
        # 같은 FC에 R = N = 8 : 배출 1 ≤ 항 수 2 → 거품 0. 고정 11 + 1 = 12, 전체 4 + 0 + 12 = 16
        spec = fc_spec(in_ch=2, in_len=1, out_ch=16)
        prediction = predict_layer(0, spec, make_hw(8, 8, 1, 8, 8, GAP_SINGLE_PE))
        self.assertEqual(prediction.bubble_cycles, 0)
        self.assertEqual(prediction.total_cycles, 16)

    def test_long_accumulation_hides_drain(self):
        # CONV1D 항 수 6, N 4, R 1 : 배출 4 ≤ 6 → 거품 0
        spec = conv1d_spec(in_ch=2, in_len=8, out_ch=8, kernel=3, stride=1, pad=1)
        prediction = predict_layer(0, spec, make_hw(4, 1, 1, 4, 4, GAP_SINGLE_PE))
        self.assertEqual(prediction.bubble_cycles, 0)


class UtilizationTest(unittest.TestCase):
    """η = 유효 MAC ÷ (N × 층 전체 사이클)."""

    def test_conv_utilization(self):
        # CONV1D MAC 384, N 4, R 4 : 계산 96, 거품 0, 고정 11 + 1 = 12, 전체 108
        # η = 384 ÷ (4 × 108) = 384 ÷ 432 = 8 ÷ 9
        spec = conv1d_spec(in_ch=2, in_len=8, out_ch=8, kernel=3, stride=1, pad=1)
        prediction = predict_layer(0, spec, make_hw(4, 4, 1, 4, 4, GAP_SINGLE_PE))
        self.assertEqual(prediction.total_cycles, 108)
        self.assertAlmostEqual(prediction.utilization, 8 / 9)

    def test_small_fc_utilization(self):
        # FC MAC 16 × 2 = 32, N 8, 전체 16 → η = 32 ÷ 128 = 0.25
        spec = fc_spec(in_ch=2, in_len=1, out_ch=16)
        prediction = predict_layer(0, spec, make_hw(8, 8, 1, 8, 8, GAP_SINGLE_PE))
        self.assertAlmostEqual(prediction.utilization, 0.25)


class BandwidthTest(unittest.TestCase):
    """포트 폭과 필요한 바이트/클럭 비교."""

    def test_weight_port_narrower_than_n(self):
        # CONV1D N 4는 슬롯마다 가중치 4 B. 포트 2 B면 슬롯 2클럭
        # 제한 계산 = 2 × 8 × 6 × 2 = 192, 거품 0(배출 1 ≤ 12), 고정 12, 전체 204. 제한 없을 때 108 → 늘어난 96
        spec = conv1d_spec(in_ch=2, in_len=8, out_ch=8, kernel=3, stride=1, pad=1)
        prediction = predict_layer(0, spec, make_hw(4, 4, 1, 2, 4, GAP_SINGLE_PE))
        self.assertTrue(prediction.bandwidth.weight_limited)
        self.assertTrue(prediction.bandwidth.limited())
        self.assertEqual(prediction.bandwidth.weight_need, 4)
        self.assertEqual(prediction.compute_cycles, 96)
        self.assertEqual(prediction.limited_compute_cycles, 192)
        self.assertEqual(prediction.total_cycles, 204)
        self.assertEqual(prediction.unlimited_total_cycles, 108)
        self.assertEqual(prediction.bandwidth.extra_cycles, 96)

    def test_ports_wide_enough(self):
        # 같은 층, 가중치 포트 4 B : 제한 없음, 늘어난 사이클 0
        spec = conv1d_spec(in_ch=2, in_len=8, out_ch=8, kernel=3, stride=1, pad=1)
        prediction = predict_layer(0, spec, make_hw(4, 4, 1, 4, 4, GAP_SINGLE_PE))
        self.assertFalse(prediction.bandwidth.limited())
        self.assertEqual(prediction.bandwidth.extra_cycles, 0)
        self.assertEqual(prediction.total_cycles, prediction.unlimited_total_cycles)

    def test_output_port_slows_drain(self):
        # FC in 2×1, out_ch 16, N 8, R 8, 출력 포트 2 B : 배출 ⌈8 ÷ min(8, 2)⌉ = 4 > 항 수 2
        # 거품 4 − 2 = 2, 마지막 배출 4, 고정 11 + 4 = 15, 전체 4 + 2 + 15 = 21 (제한 없으면 16)
        spec = fc_spec(in_ch=2, in_len=1, out_ch=16)
        prediction = predict_layer(0, spec, make_hw(8, 8, 1, 8, 2, GAP_SINGLE_PE))
        self.assertTrue(prediction.bandwidth.out_limited)
        self.assertEqual(prediction.bandwidth.out_need, 8)
        self.assertEqual(prediction.bubble_cycles, 2)
        self.assertEqual(prediction.total_cycles, 21)
        self.assertEqual(prediction.bandwidth.extra_cycles, 5)


class FixedCostTest(unittest.TestCase):
    """고정 비용 항목과 합."""

    def test_items_and_sum(self):
        # 디스크립터 3, 읽기 지연 1, PE 지연 1 + 2 = 3, 마지막 배출 ⌈4 ÷ 4⌉ = 1, 재양자화 2, 층 전환 2 → 합 12
        spec = conv1d_spec(in_ch=2, in_len=8, out_ch=8, kernel=3, stride=1, pad=1)
        fixed = predict_layer(0, spec, make_hw(4, 4, 1, 4, 4, GAP_SINGLE_PE)).fixed
        self.assertEqual(fixed.descriptor, 3)
        self.assertEqual(fixed.mem_read, 1)
        self.assertEqual(fixed.mac_pipeline, 3)
        self.assertEqual(fixed.last_drain, 1)
        self.assertEqual(fixed.requant, 2)
        self.assertEqual(fixed.layer_switch, 2)
        self.assertEqual(fixed.total(), 12)

    def test_last_drain_uses_valid_outputs_of_last_batch(self):
        # out_ch 6, N 4, R 1 : 마지막 묶음의 결과는 2개 → 마지막 배출 ⌈2 ÷ 1⌉ = 2, 합 11 + 2 = 13
        spec = conv1d_spec(in_ch=2, in_len=8, out_ch=6, kernel=3, stride=1, pad=1)
        fixed = predict_layer(0, spec, make_hw(4, 1, 1, 4, 4, GAP_SINGLE_PE)).fixed
        self.assertEqual(fixed.last_drain, 2)
        self.assertEqual(fixed.total(), 13)


class InferenceTest(unittest.TestCase):
    """추론 전체 = 층 합, T_c = 사이클 ÷ f_clk."""

    def test_three_layer_model(self):
        # CONV1D(2×8 → 8×8, k3 p1) : 108 (UtilizationTest와 같다)
        # GAP (b) 8채널 × 8 : 계산 64, 거품 0, 고정 11 + 1 = 12 → 76
        # FC 8×1 → 3 : 항 수 8, 묶음 1(n 3), 계산 8, 배출 ⌈3 ÷ 4⌉ = 1, 고정 12 → 20
        # 합 108 + 76 + 20 = 204, T_c = 204 ÷ 100 MHz = 2.04 µs
        # MAC 384 + 24 = 408, GAP 누산 64, η = (408 + 64) ÷ (4 × 204) = 472 ÷ 816
        conv = conv1d_spec(in_ch=2, in_len=8, out_ch=8, kernel=3, stride=1, pad=1)
        gap = gap_spec(channels=8, in_len=8)
        fc = fc_spec(in_ch=8, in_len=1, out_ch=3)
        inference = predict_inference([conv, gap, fc], make_hw(4, 4, 1, 4, 4, GAP_SINGLE_PE))
        self.assertEqual(inference.layers[0].total_cycles, 108)
        self.assertEqual(inference.layers[1].total_cycles, 76)
        self.assertEqual(inference.layers[2].total_cycles, 20)
        self.assertEqual(inference.total_cycles, 204)
        self.assertAlmostEqual(inference.t_c_us, 2.04)
        self.assertEqual(inference.total_mac, 408)
        self.assertEqual(inference.total_gap_accumulations, 64)
        self.assertAlmostEqual(inference.utilization, 472 / 816)


class LatencyTest(unittest.TestCase):
    """요구사항 5.1절 : L = f·W + (k − 1)·H + H/2 + T_c, L_max = f·W + k·H + T_c."""

    def test_v1_values(self):
        # v1 : fs 250 Hz, N_s 64, 홉 64, k 3, f 1, T_c 0.108 ms
        # W = H = 0.256 s. L = 0.256 + 0.512 + 0.128 + 0.000108 = 0.896108
        # L_max = 0.256 + 0.768 + 0.000108 = 1.024108 (요구사항 5.1절의 약 770 ~ 1,030 ms 위쪽 끝)
        window_s = window_seconds(64, 250)
        hop_s = hop_seconds(64, 250)
        self.assertAlmostEqual(window_s, 0.256)
        self.assertAlmostEqual(hop_s, 0.256)
        mean = latency_mean_seconds(fault_fraction=1.0, window_s=window_s, decisions_to_trip=3, hop_s=hop_s, compute_s=0.000108)
        worst = latency_max_seconds(fault_fraction=1.0, window_s=window_s, decisions_to_trip=3, hop_s=hop_s, compute_s=0.000108)
        self.assertAlmostEqual(mean, 0.896108)
        self.assertAlmostEqual(worst, 1.024108)

    def test_partial_fill_and_overlap(self):
        # fs 1 kHz, N_s 100, 홉 50, f 0.5, k 3, T_c 2,000 µs
        # W 0.1, H 0.05. L = 0.05 + 0.1 + 0.025 + 0.002 = 0.177, L_max = 0.05 + 0.15 + 0.002 = 0.202
        inputs = LatencyInputs(sample_rate_hz=1000, window_samples=100, hop_samples=50, fault_fraction=0.5, decisions_to_trip=3)
        result = latency_for(inputs, 2000.0)
        self.assertAlmostEqual(result.window_s, 0.1)
        self.assertAlmostEqual(result.hop_s, 0.05)
        self.assertAlmostEqual(result.latency_s, 0.177)
        self.assertAlmostEqual(result.latency_max_s, 0.202)
        self.assertTrue(result.meets_hop())

    def test_compute_longer_than_hop(self):
        # 홉 50 샘플 @ 1 kHz = 50 ms < T_c 60 ms → 실시간 조건 T_c ≤ H를 못 맞춘다
        inputs = LatencyInputs(sample_rate_hz=1000, window_samples=100, hop_samples=50, fault_fraction=1.0, decisions_to_trip=1)
        result = latency_for(inputs, 60000.0)
        self.assertFalse(result.meets_hop())


class RequiredParameterTest(unittest.TestCase):
    """필수 parameter가 빠지거나 범위 밖이면 거부한다."""

    def test_missing_constructor_argument(self):
        # gap_mode를 빼면 dataclass가 TypeError를 낸다 (기본값이 없다)
        with self.assertRaises(TypeError):
            HardwareParams(
                pe_count=4, mul_stages=1, requant_units=4, requant_stages=2, mem_read_latency=1,
                act_read_bytes=1, weight_read_bytes=4, out_write_bytes=4, clock_mhz=100.0,
                descriptor_read_cycles=3, layer_switch_cycles=2,
            )

    def test_missing_json_key(self):
        data = sample_hardware_dict()
        del data['clock_mhz']
        with self.assertRaises(ValueError):
            hardware_file_from_dict(data)

    def test_unknown_json_key(self):
        data = sample_hardware_dict()
        data['clock_hz'] = 100
        with self.assertRaises(ValueError):
            hardware_file_from_dict(data)

    def test_n_only_where_allowed(self):
        data = sample_hardware_dict()
        data['mul_stages'] = 'N'
        with self.assertRaises(ValueError):
            hardware_file_from_dict(data)

    def test_requant_units_must_be_1_or_n(self):
        # N 4에 R 2는 CA8의 선택지(1 또는 N)가 아니다
        spec = fc_spec(in_ch=2, in_len=1, out_ch=4)
        with self.assertRaises(ValueError):
            predict_layer(0, spec, make_hw(4, 2, 1, 4, 4, GAP_SINGLE_PE))

    def test_n_is_resolved_per_pe_count(self):
        # "N" 자리는 PE 수로 바뀐다 : N 8이면 R 8, 가중치 포트 8, 출력 포트 8
        hw = hardware_for_pe_count(hardware_file_from_dict(sample_hardware_dict()), 8)
        self.assertEqual(hw.requant_units, 8)
        self.assertEqual(hw.weight_read_bytes, 8)
        self.assertEqual(hw.out_write_bytes, 8)
        self.assertEqual(hw.act_read_bytes, 1)

    def test_missing_model_key(self):
        data = {
            'name': 'missing_latency',
            'input': {'channels': 2, 'length': 8},
            'layers': [{'type': 'fc', 'out_ch': 2}],
        }
        with self.assertRaises(ValueError):
            model_from_dict(data)


class ModelJsonTest(unittest.TestCase):
    """모델 JSON → LayerSpec : 입력 크기가 앞 층 출력에서 이어진다."""

    def test_conv_gap_fc(self):
        # 입력 3×16 → CONV1D(out 4, k 3, s 2, p 1) : out_len = (16 + 2 − 3) ÷ 2 + 1 = 8
        # → GAP 4×8 → 4×1 → FC 4×1 → 2
        data = {
            'name': 'json_case',
            'input': {'channels': 3, 'length': 16},
            'latency': {'sample_rate_hz': 1000, 'hop_samples': 8, 'fault_fraction': 1.0, 'decisions_to_trip': 2},
            'layers': [
                {'type': 'conv1d', 'out_ch': 4, 'kernel': 3, 'stride': 2, 'pad': 1},
                {'type': 'gap'},
                {'type': 'fc', 'out_ch': 2},
            ],
        }
        model = model_from_dict(data)
        self.assertEqual(model.latency.window_samples, 16)
        self.assertEqual(model.specs[0].out_len, 8)
        self.assertEqual(model.specs[0].terms, 9)
        self.assertEqual(model.specs[1].in_ch, 4)
        self.assertEqual(model.specs[1].in_len, 8)
        self.assertEqual(model.specs[1].terms, 8)
        self.assertEqual(model.specs[2].in_ch, 4)
        self.assertEqual(model.specs[2].in_len, 1)
        self.assertEqual(model.specs[2].terms, 4)


if __name__ == '__main__':
    unittest.main()

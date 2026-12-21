"""roofline.py, dataflow.py 시험.

실행 (저장소 루트에서) : python3 -B -m unittest discover -s model/perf -p 'test_*.py' -v
기대값은 모두 손으로 계산해 주석에 적었다. 하드웨어 parameter와 층 크기는 시험 전용 값이고 1-1 값이 아니다.
"""
import unittest

from cycle_model import predict_inference
from dataflow import (
    OUTPUT_POSITION_PARALLEL,
    WEIGHT_STATIONARY,
    compare_dataflows,
    output_position_counts,
    output_stationary_counts,
    port_needs,
    weight_stationary_counts,
)
from hardware import GAP_SINGLE_PE, HardwareParams
from roofline import LIMIT_BANDWIDTH, LIMIT_COMPUTE, roofline_points
from shapes import conv1d_spec, fc_spec, gap_spec


def make_hw(pe_count, weight_read_bytes):
    """시험 전용 하드웨어 parameter. 1-1 값이 아니다.

    R = N, 활성화 포트 1 B, 출력 포트 N B, 100 MHz. 고정 비용 = 3 + 1 + 3 + 1 + 2 + 2 = 12 (배출 1).
    """
    return HardwareParams(
        pe_count=pe_count,
        mul_stages=1,
        requant_units=pe_count,
        requant_stages=2,
        mem_read_latency=1,
        act_read_bytes=1,
        weight_read_bytes=weight_read_bytes,
        out_write_bytes=pe_count,
        clock_mhz=100.0,
        descriptor_read_cycles=3,
        layer_switch_cycles=2,
        gap_mode=GAP_SINGLE_PE,
    )


def conv_case():
    """CONV1D in 2×8 → 8×8, k 3, s 1, p 1. 입력 안 창 위치 22, MAC 384."""
    return conv1d_spec(in_ch=2, in_len=8, out_ch=8, kernel=3, stride=1, pad=1)


class RooflineTest(unittest.TestCase):
    """연산 강도 = 유효 연산 ÷ 읽은 바이트, 천장 N × f_clk와 (포트 폭 합) × f_clk."""

    def test_compute_bound_conv(self):
        # N 4, 가중치 포트 4 B : 읽은 바이트 = 활성화 88 + 가중치 384 = 472, 강도 384 ÷ 472
        # 연산 천장 4 × 100 MHz = 4e8, 대역폭 천장 (1 + 4) × 100 MHz = 5e8 B/s
        # 강도 × 대역폭 = 384 ÷ 472 × 5e8 ≈ 4.07e8 > 4e8 → 연산 제한, 닿을 수 있는 값 4e8
        # 능선 강도 = 4e8 ÷ 5e8 = 0.8 ≤ 강도 0.814
        # 도달 = 384 ÷ (108 ÷ 1e8) = 384e8 ÷ 108
        inference = predict_inference([conv_case()], make_hw(4, 4))
        point = roofline_points(inference)[0]
        self.assertEqual(point.read_bytes, 472)
        self.assertAlmostEqual(point.intensity, 384 / 472)
        self.assertAlmostEqual(point.compute_ceiling, 4e8)
        self.assertAlmostEqual(point.bandwidth_ceiling, 5e8)
        self.assertAlmostEqual(point.ridge_intensity, 0.8)
        self.assertEqual(point.limit, LIMIT_COMPUTE)
        self.assertAlmostEqual(point.attainable_ops_per_s, 4e8)
        self.assertAlmostEqual(point.achieved_ops_per_s, 384e8 / 108)

    def test_bandwidth_bound_conv(self):
        # 가중치 포트 1 B : 대역폭 천장 (1 + 1) × 1e8 = 2e8, 강도 × 대역폭 = 384 ÷ 472 × 2e8 ≈ 1.63e8 < 4e8 → 대역폭 제한
        inference = predict_inference([conv_case()], make_hw(4, 1))
        point = roofline_points(inference)[0]
        self.assertAlmostEqual(point.bandwidth_ceiling, 2e8)
        self.assertEqual(point.limit, LIMIT_BANDWIDTH)
        self.assertAlmostEqual(point.attainable_ops_per_s, 384 / 472 * 2e8)

    def test_gap_uses_accumulations(self):
        # GAP (b) 8채널 × 8 : 유효 연산 = 누산 64, 읽은 바이트 = 활성화 64 (가중치 0) → 강도 1
        inference = predict_inference([gap_spec(channels=8, in_len=8)], make_hw(4, 4))
        point = roofline_points(inference)[0]
        self.assertEqual(point.useful_ops, 64)
        self.assertEqual(point.read_bytes, 64)
        self.assertAlmostEqual(point.intensity, 1.0)


class ConvDataflowTest(unittest.TestCase):
    """CONV1D in 2×8 → 8×8, k 3, p 1, N 4, 가중치 포트 4 B. 누산 항 수 6, 입력 안 창 위치 22."""

    def test_output_stationary(self):
        # 활성화 ⌈8 ÷ 4⌉ × 2 × 22 = 88, 가중치 8 × 8 × 6 = 384, 부분합 0, 출력 64 → 합 536, 계산 96
        counts = output_stationary_counts(conv_case(), make_hw(4, 4))
        self.assertEqual(counts.act_reads, 88)
        self.assertEqual(counts.weight_reads, 384)
        self.assertEqual(counts.psum_writes, 0)
        self.assertEqual(counts.psum_reads, 0)
        self.assertEqual(counts.out_writes, 64)
        self.assertEqual(counts.total(), 536)
        self.assertEqual(counts.compute_cycles, 96)

    def test_weight_stationary(self):
        # 활성화 88, 가중치 8 × 6 = 48, 부분합 쓰기 = 읽기 = 8 × 8 × (6 − 1) = 320, 출력 64 → 합 840
        # 계산 : 묶음 2개 × 6바퀴 × (8 + ⌈4 ÷ 4⌉) = 2 × 54 = 108
        # 부분합 3 B로 센 바이트 = 88 + 48 + 64 + 640 × 3 = 2,120
        counts = weight_stationary_counts(conv_case(), make_hw(4, 4))
        self.assertEqual(counts.act_reads, 88)
        self.assertEqual(counts.weight_reads, 48)
        self.assertEqual(counts.psum_writes, 320)
        self.assertEqual(counts.psum_reads, 320)
        self.assertEqual(counts.out_writes, 64)
        self.assertEqual(counts.total(), 840)
        self.assertEqual(counts.compute_cycles, 108)
        self.assertEqual(counts.total_bytes(3), 2120)

    def test_output_position_parallel(self):
        # 위치 묶음 ⌈8 ÷ 4⌉ = 2. 활성화 8 × 2 × 22 = 352, 가중치 8 × 2 × 6 = 96, 출력 64 → 합 512, 계산 96
        counts = output_position_counts(conv_case(), make_hw(4, 4))
        self.assertEqual(counts.act_reads, 352)
        self.assertEqual(counts.weight_reads, 96)
        self.assertEqual(counts.psum_writes, 0)
        self.assertEqual(counts.out_writes, 64)
        self.assertEqual(counts.total(), 512)
        self.assertEqual(counts.compute_cycles, 96)

    def test_small_difference_keeps_output_stationary(self):
        # 출력 위치 병렬 (536 − 512) ÷ 536 = 4.48 % 적음 < 20 %, 가중치 고정은 (536 − 840) ÷ 536 = −56.7 %
        comparison = compare_dataflows([conv_case()], make_hw(4, 4), 20.0)
        weight_verdict = comparison.verdicts[0]
        position_verdict = comparison.verdicts[1]
        self.assertEqual(weight_verdict.dataflow, WEIGHT_STATIONARY)
        self.assertAlmostEqual(weight_verdict.reduction_percent, (536 - 840) / 536 * 100)
        self.assertFalse(weight_verdict.reopen)
        self.assertEqual(position_verdict.dataflow, OUTPUT_POSITION_PARALLEL)
        self.assertAlmostEqual(position_verdict.reduction_percent, 24 / 536 * 100)
        self.assertFalse(position_verdict.reopen)


class ClosedFormTest(unittest.TestCase):
    """README 2.8절의 닫힌 식 두 가지."""

    def test_weight_stationary_minus_output_stationary(self):
        # 가중치 고정 − 출력 고정 = out_ch × (K + out_len × (K − 2)) = 8 × (6 + 8 × 4) = 304 (= 840 − 536)
        spec = conv_case()
        hw = make_hw(4, 4)
        difference = weight_stationary_counts(spec, hw).total() - output_stationary_counts(spec, hw).total()
        self.assertEqual(difference, 304)

    def test_output_position_equals_output_stationary_without_padding_and_remainder(self):
        # in 2×8, out_ch 8, k 3, p 0 → out_len 6. N 2는 8과 6을 나눈다. 입력 안 창 위치 6 × 3 = 18
        # 출력 고정 : 활성화 4 × 2 × 18 = 144, 가중치 8 × 6 × 6 = 288, 출력 48 → 480
        # 출력 위치 병렬 : 활성화 8 × 2 × 18 = 288, 가중치 8 × 3 × 6 = 144, 출력 48 → 480
        spec = conv1d_spec(in_ch=2, in_len=8, out_ch=8, kernel=3, stride=1, pad=0)
        hw = make_hw(2, 2)
        self.assertEqual(output_stationary_counts(spec, hw).total(), 480)
        self.assertEqual(output_position_counts(spec, hw).total(), 480)


class FcDataflowTest(unittest.TestCase):
    """FC in 4×2 → 3, N 2, 가중치 포트 2 B. 누산 항 수 8."""

    def test_three_dataflows(self):
        # 출력 고정 : 활성화 ⌈3 ÷ 2⌉ × 8 = 16, 가중치 24, 출력 3 → 43, 계산 16
        # 가중치 고정 : 활성화 16, 가중치 3 × 8 = 24, 부분합 3 × 1 × 7 = 21씩, 출력 3 → 85
        #               계산 묶음(n 2) 8 × (1 + 1) + 묶음(n 1) 8 × (1 + 1) = 32
        # 출력 위치 병렬 : 활성화 3 × 4 × 2 = 24, 가중치 3 × 1 × 8 = 24, 출력 3 → 51, 계산 3 × 1 × 8 = 24
        spec = fc_spec(in_ch=4, in_len=2, out_ch=3)
        hw = make_hw(2, 2)
        stationary = output_stationary_counts(spec, hw)
        weight = weight_stationary_counts(spec, hw)
        position = output_position_counts(spec, hw)
        self.assertEqual(stationary.total(), 43)
        self.assertEqual(stationary.compute_cycles, 16)
        self.assertEqual(weight.psum_writes, 21)
        self.assertEqual(weight.total(), 85)
        self.assertEqual(weight.compute_cycles, 32)
        self.assertEqual(position.act_reads, 24)
        self.assertEqual(position.total(), 51)
        self.assertEqual(position.compute_cycles, 24)


class ReopenThresholdTest(unittest.TestCase):
    """출력 채널이 N보다 적고 커널 1인 층 : CONV1D in 1×8 → 1×8, k 1, N 4."""

    def test_alternatives_reach_20_percent(self):
        # 출력 고정 : 활성화 1 × 1 × 8 = 8, 가중치 1 × 8 × 1 = 8, 출력 8 → 24
        # 가중치 고정 : 활성화 8, 가중치 1, 부분합 0(항 수 1), 출력 8 → 17, 감소 7 ÷ 24 = 29.2 %
        # 출력 위치 병렬 : 활성화 8, 가중치 1 × 2 × 1 = 2, 출력 8 → 18, 감소 6 ÷ 24 = 25 %
        spec = conv1d_spec(in_ch=1, in_len=8, out_ch=1, kernel=1, stride=1, pad=0)
        comparison = compare_dataflows([spec], make_hw(4, 4), 20.0)
        self.assertEqual(comparison.totals[0].total(), 24)
        self.assertEqual(comparison.verdicts[0].total_accesses, 17)
        self.assertAlmostEqual(comparison.verdicts[0].reduction_percent, 7 / 24 * 100)
        self.assertTrue(comparison.verdicts[0].reopen)
        self.assertEqual(comparison.verdicts[1].total_accesses, 18)
        self.assertAlmostEqual(comparison.verdicts[1].reduction_percent, 25.0)
        self.assertTrue(comparison.verdicts[1].reopen)

    def test_threshold_is_an_argument(self):
        # 같은 층, 기준 30 % : 29.2 %와 25 % 모두 기준 아래
        spec = conv1d_spec(in_ch=1, in_len=8, out_ch=1, kernel=1, stride=1, pad=0)
        comparison = compare_dataflows([spec], make_hw(4, 4), 30.0)
        self.assertFalse(comparison.verdicts[0].reopen)
        self.assertFalse(comparison.verdicts[1].reopen)


class GapAndPortTest(unittest.TestCase):
    """GAP은 세 방식이 같은 셈이고, 뱅크·폭은 방식마다 다르다."""

    def test_gap_same_in_all_dataflows(self):
        # GAP (b) 5채널 × 6 : 활성화 30, 가중치 0, 출력 5, 계산 30
        spec = gap_spec(channels=5, in_len=6)
        hw = make_hw(2, 2)
        self.assertEqual(output_stationary_counts(spec, hw).total(), 35)
        self.assertEqual(weight_stationary_counts(spec, hw).total(), 35)
        self.assertEqual(output_position_counts(spec, hw).total(), 35)

    def test_port_needs(self):
        # N 8, A 24 : 출력 고정 가중치 8뱅크 8 B, 가중치 고정 부분합 8뱅크 8 × 24 = 192비트, 출력 위치 병렬 활성화 8뱅크
        self.assertEqual(port_needs('output_stationary', 8, 24).weight_banks, 8)
        self.assertEqual(port_needs('output_stationary', 8, 24).psum_banks, 0)
        self.assertEqual(port_needs('weight_stationary', 8, 24).psum_bits_per_clk, 192)
        self.assertEqual(port_needs('output_position_parallel', 8, 24).act_banks, 8)
        self.assertEqual(port_needs('output_position_parallel', 8, 24).weight_bytes_per_clk, 1)


if __name__ == '__main__':
    unittest.main()

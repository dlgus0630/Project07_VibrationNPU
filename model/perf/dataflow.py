"""데이터 흐름 비교 (분석만, RTL은 출력 고정 하나만 만든다. CA1).

같은 층 목록과 N에서 세 방식의 버퍼 접근 횟수, 계산 사이클, 필요한 뱅크 수와 포트 폭을 센다.
접근 횟수는 원소 단위다 : 활성화·가중치·출력은 INT8 하나, 부분합은 A비트 하나가 접근 한 번이다.

    출력 고정 (시작 구조) : PE N개 = 출력 채널 N개, 활성화 방송, 부분합은 PE 안 (cycle_model과 같은 셈)
    가중치 고정           : PE N개가 같은 (in_c, tap)의 출력 채널 N개 가중치를 붙잡고 출력 위치를 훑는다.
                            가중치는 층마다 한 번 읽지만 부분합을 버퍼에 쓰고 다시 읽는다 [판단]
    출력 위치 병렬        : PE N개 = 같은 출력 채널의 출력 위치 N개, 가중치 방송, 부분합은 PE 안.
                            활성화는 PE마다 다른 위치라 N뱅크가 필요하다 [판단]

GAP은 가중치가 없고 세 방식이 다를 까닭이 없어 모두 출력 고정의 셈(고른 GAP 방식)을 쓴다 [판단].
판정 기준은 CA1의 다시 열 조건 "버퍼 접근 횟수 20 % 이상 차이"이고, 기준값은 인자로 받는다.
"""
from dataclasses import dataclass

from cycle_model import (
    activation_read_bytes,
    ceil_div,
    compute_cycles,
    layer_schedule,
    output_write_bytes,
    weight_read_bytes,
)
from shapes import KIND_GAP, valid_window_positions


OUTPUT_STATIONARY = 'output_stationary'
WEIGHT_STATIONARY = 'weight_stationary'
OUTPUT_POSITION_PARALLEL = 'output_position_parallel'

DATAFLOWS_IN_ORDER = (OUTPUT_STATIONARY, WEIGHT_STATIONARY, OUTPUT_POSITION_PARALLEL)

DATAFLOW_LABELS = {
    OUTPUT_STATIONARY: '출력 고정',
    WEIGHT_STATIONARY: '가중치 고정',
    OUTPUT_POSITION_PARALLEL: '출력 위치 병렬',
}


@dataclass(frozen=True)
class AccessCounts:
    """층 하나(또는 합)의 버퍼 접근 횟수와 계산 사이클(고정 비용·거품 제외)."""
    act_reads: int
    weight_reads: int
    psum_writes: int
    psum_reads: int
    out_writes: int
    compute_cycles: int

    def total(self):
        """접근 횟수 합 (원소 단위)."""
        return self.act_reads + self.weight_reads + self.psum_writes + self.psum_reads + self.out_writes

    def total_bytes(self, psum_bytes):
        """바이트 합. 부분합 하나는 psum_bytes 바이트로 센다."""
        int8_bytes = self.act_reads + self.weight_reads + self.out_writes
        return int8_bytes + (self.psum_writes + self.psum_reads) * psum_bytes


def add_counts(first, second):
    """두 AccessCounts를 더한다."""
    return AccessCounts(
        act_reads=first.act_reads + second.act_reads,
        weight_reads=first.weight_reads + second.weight_reads,
        psum_writes=first.psum_writes + second.psum_writes,
        psum_reads=first.psum_reads + second.psum_reads,
        out_writes=first.out_writes + second.out_writes,
        compute_cycles=first.compute_cycles + second.compute_cycles,
    )


ZERO_COUNTS = AccessCounts(act_reads=0, weight_reads=0, psum_writes=0, psum_reads=0, out_writes=0, compute_cycles=0)


def output_stationary_counts(spec, hw):
    """출력 고정 : cycle_model의 버퍼 접근과 CA1 계산 사이클을 그대로 쓴다. 부분합 왕복 0."""
    return AccessCounts(
        act_reads=activation_read_bytes(spec, hw),
        weight_reads=weight_read_bytes(spec, hw),
        psum_writes=0,
        psum_reads=0,
        out_writes=output_write_bytes(spec),
        compute_cycles=compute_cycles(layer_schedule(spec, hw), hw, use_port_limits=False),
    )


def weight_stationary_counts(spec, hw):
    """가중치 고정 [판단].

    채널 묶음(n개)마다 누산 항 하나((in_c, tap) 쌍)씩 "한 바퀴"를 돈다. 바퀴마다 가중치 n개를 PE에 적재하고,
    출력 위치 out_len곳을 훑으며 방송 활성화 × 가중치를 버퍼의 부분합에 더한다.
        활성화 읽기 = 출력 고정과 같다 (채널 묶음마다 입력 창 전체, 패딩 제외)
        가중치 읽기 = out_ch × 누산 항 수 (층마다 한 번)
        부분합 쓰기 = 부분합 읽기 = out_ch × out_len × (누산 항 수 − 1) (첫 바퀴는 읽지 않고 마지막 바퀴는 재양자화로 간다)
        계산 사이클 = Σ 채널 묶음 누산 항 수 × (out_len + ⌈n ÷ 가중치 포트⌉) (적재는 훑기와 겹치지 않는다)
    """
    if spec.kind == KIND_GAP:
        return output_stationary_counts(spec, hw)
    cycles = 0
    batch_count = ceil_div(spec.out_ch, hw.pe_count)
    for batch_index in range(batch_count):
        outputs = min(hw.pe_count, spec.out_ch - batch_index * hw.pe_count)
        weight_load = ceil_div(outputs, hw.weight_read_bytes)
        cycles += spec.terms * (spec.out_len + weight_load)
    psum_round_trips = spec.out_ch * spec.out_len * (spec.terms - 1)
    return AccessCounts(
        act_reads=activation_read_bytes(spec, hw),
        weight_reads=spec.out_ch * spec.terms,
        psum_writes=psum_round_trips,
        psum_reads=psum_round_trips,
        out_writes=output_write_bytes(spec),
        compute_cycles=cycles,
    )


def output_position_counts(spec, hw):
    """출력 위치 병렬 [판단].

    출력 채널 하나씩, 출력 위치를 N곳씩 묶어 PE에 나눈다. 슬롯마다 가중치 1개를 방송하고 PE마다 자기 위치의 활성화를 읽는다.
        활성화 읽기 = out_ch × in_ch × (입력 안 창 위치 수) (출력 채널마다 입력을 다시 읽는다)
        가중치 읽기 = out_ch × ⌈out_len ÷ N⌉ × 누산 항 수
        부분합 왕복 0
        계산 사이클 = out_ch × ⌈out_len ÷ N⌉ × 누산 항 수
    """
    if spec.kind == KIND_GAP:
        return output_stationary_counts(spec, hw)
    position_batches = ceil_div(spec.out_len, hw.pe_count)
    return AccessCounts(
        act_reads=spec.out_ch * spec.in_ch * valid_window_positions(spec),
        weight_reads=spec.out_ch * position_batches * spec.terms,
        psum_writes=0,
        psum_reads=0,
        out_writes=output_write_bytes(spec),
        compute_cycles=spec.out_ch * position_batches * spec.terms,
    )


def dataflow_counts(dataflow, spec, hw):
    """방식 이름에 맞는 셈 함수를 부른다."""
    if dataflow == OUTPUT_STATIONARY:
        return output_stationary_counts(spec, hw)
    if dataflow == WEIGHT_STATIONARY:
        return weight_stationary_counts(spec, hw)
    if dataflow == OUTPUT_POSITION_PARALLEL:
        return output_position_counts(spec, hw)
    raise ValueError(f'모르는 데이터 흐름 {dataflow}')


# ---------------------------------------------------------------------------
# 뱅크와 포트
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class PortNeeds:
    """방식 하나가 쓰는 버퍼 뱅크 수와 클럭당 폭 [판단]."""
    act_banks: int
    act_bytes_per_clk: int
    weight_banks: int
    weight_bytes_per_clk: int
    psum_banks: int
    psum_bits_per_clk: int
    note: str


def port_needs(dataflow, pe_count, acc_width_bits):
    """방식마다 필요한 뱅크 수와 폭. 부분합 폭은 읽기와 쓰기 각각이다."""
    if dataflow == OUTPUT_STATIONARY:
        return PortNeeds(
            act_banks=1, act_bytes_per_clk=1,
            weight_banks=pe_count, weight_bytes_per_clk=pe_count,
            psum_banks=0, psum_bits_per_clk=0,
            note='활성화 1 B 방송, PE마다 가중치 뱅크 (CA1)',
        )
    if dataflow == WEIGHT_STATIONARY:
        return PortNeeds(
            act_banks=1, act_bytes_per_clk=1,
            weight_banks=1, weight_bytes_per_clk=pe_count,
            psum_banks=pe_count, psum_bits_per_clk=pe_count * acc_width_bits,
            note='가중치는 바퀴마다 N개 적재(포트가 좁으면 적재가 길어진다). 부분합은 같은 클럭에 읽고 쓴다(이중 포트)',
        )
    if dataflow == OUTPUT_POSITION_PARALLEL:
        return PortNeeds(
            act_banks=pe_count, act_bytes_per_clk=pe_count,
            weight_banks=1, weight_bytes_per_clk=1,
            psum_banks=0, psum_bits_per_clk=0,
            note='위치 N곳의 활성화를 한 클럭에 읽는다. stride > 1이면 위치 나머지로 나눈 뱅크가 겹칠 수 있다',
        )
    raise ValueError(f'모르는 데이터 흐름 {dataflow}')


# ---------------------------------------------------------------------------
# 비교
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class LayerDataflowCounts:
    """층 하나의 세 방식 셈. counts는 DATAFLOWS_IN_ORDER 순서의 tuple이다."""
    layer_index: int
    kind: str
    counts: tuple


@dataclass(frozen=True)
class DataflowVerdict:
    """출력 고정 대비 다른 방식 하나의 판정.

    reduction_percent : (출력 고정 접근 합 − 이 방식 접근 합) ÷ 출력 고정 접근 합 × 100. 음수면 더 많다
    reopen            : reduction_percent ≥ 기준이면 True (CA1 다시 열 조건의 수치 부분)
    """
    dataflow: str
    total_accesses: int
    reduction_percent: float
    reopen: bool


@dataclass(frozen=True)
class DataflowComparison:
    """층 목록 하나, N 하나의 데이터 흐름 비교."""
    layers: tuple
    totals: tuple
    verdicts: tuple
    threshold_percent: float


def compare_dataflows(specs, hw, threshold_percent):
    """세 방식의 층별 셈과 합을 구하고, 출력 고정 대비 접근 감소가 기준 이상인지 판정한다."""
    if threshold_percent <= 0:
        raise ValueError(f'기준 {threshold_percent} % : 0보다 커야 한다')
    layer_rows = []
    totals = [ZERO_COUNTS, ZERO_COUNTS, ZERO_COUNTS]
    for index in range(len(specs)):
        spec = specs[index]
        per_dataflow = []
        for position in range(len(DATAFLOWS_IN_ORDER)):
            counts = dataflow_counts(DATAFLOWS_IN_ORDER[position], spec, hw)
            per_dataflow.append(counts)
            totals[position] = add_counts(totals[position], counts)
        layer_rows.append(LayerDataflowCounts(layer_index=index, kind=spec.kind, counts=tuple(per_dataflow)))

    baseline = totals[0].total()
    verdicts = []
    for position in range(1, len(DATAFLOWS_IN_ORDER)):
        alternative = totals[position].total()
        reduction = (baseline - alternative) / baseline * 100
        verdicts.append(DataflowVerdict(
            dataflow=DATAFLOWS_IN_ORDER[position],
            total_accesses=alternative,
            reduction_percent=reduction,
            reopen=reduction >= threshold_percent,
        ))
    return DataflowComparison(
        layers=tuple(layer_rows),
        totals=tuple(totals),
        verdicts=tuple(verdicts),
        threshold_percent=threshold_percent,
    )


def verdict_text(verdict, threshold_percent):
    """판정 한 줄. 다시 열 조건에 닿으면 까닭(모델 특성)을 사람이 확인해야 한다고 적는다."""
    label = DATAFLOW_LABELS[verdict.dataflow]
    if verdict.reopen:
        return (f'{label}이 출력 고정보다 접근 {verdict.reduction_percent:.1f} % 적다. 기준 {threshold_percent:g} % 이상 : '
                f'CA1 다시 열 조건의 수치 부분에 닿는다. 까닭을 모델 특성(채널 수, 입력 길이, 커널)으로 설명할 수 있는지 확인한다')
    if verdict.reduction_percent > 0:
        return f'{label}이 출력 고정보다 접근 {verdict.reduction_percent:.1f} % 적다. 기준 {threshold_percent:g} %보다 작았다 : 출력 고정 유지'
    return f'{label}이 출력 고정보다 접근 {-verdict.reduction_percent:.1f} % 많다 : 출력 고정 유지'

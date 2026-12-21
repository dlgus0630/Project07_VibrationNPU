"""층별 사이클 모델 (출력 고정 데이터 흐름, CA1).

구조 (docs/architecture.md 2절) :
    - PE N개가 서로 다른 출력 채널을 맡고, 입력 활성화 하나를 모든 PE에 방송한다 (CA1).
    - "출력 묶음"은 PE N개가 함께 누산하는 결과 묶음이다. CONV1D는 (채널 묶음, 출력 위치)마다 하나다.
    - 출력 묶음 하나는 누산 항 수만큼 슬롯을 쓴다. 슬롯 하나 = 클럭 하나 = 방송 활성화 1개.
    - 누산이 끝난 결과는 재양자화기 R개로 꺼낸다(배출). 배출은 다음 묶음의 누산과 겹친다 [판단] (CA7).

층 전체 사이클 = 계산 사이클 + 배출 거품 + 고정 비용 (README 2절).
식에 쓰는 값은 hardware.HardwareParams에서 온다. 기본값이 없다.
"""
from dataclasses import dataclass

from hardware import GAP_DIAGONAL_FC, GAP_SINGLE_PE, GAP_WIDE_ACTIVATION, check_hardware
from shapes import KIND_CONV1D, KIND_FC, KIND_GAP, valid_window_positions


# 예측 판. 모델 식을 고치면 판을 올리고, 처음 예측은 지우지 않는다 (README 5절 예측 순서).
MODEL_VERSION = 'v0'


def ceil_div(numerator, denominator):
    """⌈numerator ÷ denominator⌉ (0 이상의 정수와 양의 정수)."""
    return -(-numerator // denominator)


# ---------------------------------------------------------------------------
# 층 하나의 일정
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class ChannelBatch:
    """출력 채널 묶음 하나의 일정. 같은 채널 묶음 안의 출력 묶음은 모두 같은 일을 한다.

    outputs_per_group     : 출력 묶음 하나가 내는 결과 수 n (PE에 든 유효 결과 수)
    groups                : 이 채널 묶음의 출력 묶음 수 (CONV1D는 out_len)
    slots_per_group       : 출력 묶음 하나의 누산 슬롯 수
    act_bytes_per_slot    : 슬롯마다 활성화 포트에서 읽는 바이트 (봉우리 값)
    weight_bytes_per_slot : 슬롯마다 가중치 포트에서 읽는 바이트
    """
    outputs_per_group: int
    groups: int
    slots_per_group: int
    act_bytes_per_slot: int
    weight_bytes_per_slot: int


def _broadcast_batches(out_ch, groups, slots, pe_count):
    """방송 구조의 채널 묶음 목록 : 출력 채널을 N개씩 묶고, 슬롯마다 활성화 1 B와 가중치 n B를 읽는다."""
    batches = []
    batch_count = ceil_div(out_ch, pe_count)
    for batch_index in range(batch_count):
        first_channel = batch_index * pe_count
        outputs = min(pe_count, out_ch - first_channel)
        batches.append(ChannelBatch(
            outputs_per_group=outputs,
            groups=groups,
            slots_per_group=slots,
            act_bytes_per_slot=1,
            weight_bytes_per_slot=outputs,
        ))
    return batches


def layer_schedule(spec, hw):
    """층 하나를 채널 묶음 목록으로 나눈다. 순서는 채널 묶음 바깥, 출력 위치 안쪽이다 [판단].

    CONV1D, FC : ⌈out_ch ÷ N⌉ 채널 묶음 × 출력 위치 out_len, 묶음마다 슬롯 = 누산 항 수 (CA1)
    GAP (a) 대각 가중치 FC : 입력 [C][in_len], 출력 C인 FC로 돈다(자기 채널만 1인 대각 가중치). 슬롯 = C × in_len
    GAP (b) 채널씩 PE 하나 : 채널 C개를 차례로, 묶음마다 결과 1개, 슬롯 = in_len. 가중치는 상수 1 [판단]
    GAP (c) N채널 너비 활성화 : ⌈C ÷ N⌉ 채널 묶음, 슬롯마다 활성화 n B를 읽어 PE마다 자기 채널. 가중치는 상수 1 [판단]
    """
    if spec.kind == KIND_CONV1D or spec.kind == KIND_FC:
        return _broadcast_batches(spec.out_ch, spec.out_len, spec.terms, hw.pe_count)
    if spec.kind != KIND_GAP:
        raise ValueError(f'지원하지 않는 층 종류 {spec.kind}')
    channels = spec.in_ch
    if hw.gap_mode == GAP_DIAGONAL_FC:
        return _broadcast_batches(channels, 1, channels * spec.in_len, hw.pe_count)
    if hw.gap_mode == GAP_SINGLE_PE:
        return [ChannelBatch(
            outputs_per_group=1,
            groups=channels,
            slots_per_group=spec.in_len,
            act_bytes_per_slot=1,
            weight_bytes_per_slot=0,
        )]
    if hw.gap_mode == GAP_WIDE_ACTIVATION:
        batches = []
        batch_count = ceil_div(channels, hw.pe_count)
        for batch_index in range(batch_count):
            first_channel = batch_index * hw.pe_count
            outputs = min(hw.pe_count, channels - first_channel)
            batches.append(ChannelBatch(
                outputs_per_group=outputs,
                groups=1,
                slots_per_group=spec.in_len,
                act_bytes_per_slot=outputs,
                weight_bytes_per_slot=0,
            ))
        return batches
    raise ValueError(f'모르는 GAP 처리 방식 {hw.gap_mode}')


# ---------------------------------------------------------------------------
# 슬롯, 배출, 거품
# ---------------------------------------------------------------------------

def slot_cycles(batch, hw, use_port_limits):
    """슬롯 하나에 드는 클럭. 포트 제한을 보지 않으면 1이다.

    포트 제한을 보면 max(1, ⌈활성화 바이트 ÷ 활성화 포트⌉, ⌈가중치 바이트 ÷ 가중치 포트⌉)다.
    """
    if not use_port_limits:
        return 1
    act_cycles = ceil_div(batch.act_bytes_per_slot, hw.act_read_bytes)
    weight_cycles = ceil_div(batch.weight_bytes_per_slot, hw.weight_read_bytes)
    return max(1, act_cycles, weight_cycles)


def accumulate_cycles(batch, hw, use_port_limits):
    """출력 묶음 하나의 누산 사이클 = 슬롯 수 × 슬롯 클럭."""
    return batch.slots_per_group * slot_cycles(batch, hw, use_port_limits)


def drain_cycles(outputs, hw, use_port_limits):
    """출력 묶음 하나의 결과 n개를 꺼내는 사이클 (CA7).

    포트 제한을 보지 않으면 ⌈n ÷ R⌉, 보면 ⌈n ÷ min(R, 출력 쓰기 포트)⌉다.
    """
    rate = hw.requant_units
    if use_port_limits:
        rate = min(hw.requant_units, hw.out_write_bytes)
    return ceil_div(outputs, rate)


def bubble_cycles(batches, hw, use_port_limits):
    """층 안의 재양자화 배출 거품 합 (CA7).

    앞 출력 묶음의 배출이 다음 묶음의 누산보다 길면 그 차이만큼 다음 누산을 미룬다.
    층의 첫 출력 묶음 앞에는 거품이 없다(층 사이는 고정 비용의 마지막 배출이 맡는다).
    """
    total = 0
    previous_drain = None
    for batch in batches:
        this_accumulate = accumulate_cycles(batch, hw, use_port_limits)
        this_drain = drain_cycles(batch.outputs_per_group, hw, use_port_limits)
        for group in range(batch.groups):
            if previous_drain is not None and previous_drain > this_accumulate:
                total += previous_drain - this_accumulate
            previous_drain = this_drain
    return total


def compute_cycles(batches, hw, use_port_limits):
    """누산 사이클 합 = Σ 출력 묶음 수 × 묶음 누산 사이클. 포트 제한이 없으면 CA1 식과 같다."""
    total = 0
    for batch in batches:
        total += batch.groups * accumulate_cycles(batch, hw, use_port_limits)
    return total


# ---------------------------------------------------------------------------
# 고정 비용
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class FixedCosts:
    """층마다 한 번 드는 사이클, 항목별 [판단].

    descriptor   : 디스크립터 읽기
    mem_read     : 첫 슬롯의 버퍼 읽기 지연 (파이프라인 채움)
    mac_pipeline : PE 지연 MUL_STAGES + 2 (입력·곱·누산 레지스터, 0-2 M2. 채움·비움)
    last_drain   : 층의 마지막 출력 묶음 배출 (다음 누산과 겹칠 수 없다)
    requant      : 재양자화 파이프라인 단수
    layer_switch : 층 전환
    """
    descriptor: int
    mem_read: int
    mac_pipeline: int
    last_drain: int
    requant: int
    layer_switch: int

    def total(self):
        """항목의 합."""
        return (self.descriptor + self.mem_read + self.mac_pipeline
                + self.last_drain + self.requant + self.layer_switch)


def fixed_costs(batches, hw, use_port_limits):
    """층 하나의 고정 비용 항목을 계산한다."""
    last_batch = batches[-1]
    return FixedCosts(
        descriptor=hw.descriptor_read_cycles,
        mem_read=hw.mem_read_latency,
        mac_pipeline=hw.mul_stages + 2,
        last_drain=drain_cycles(last_batch.outputs_per_group, hw, use_port_limits),
        requant=hw.requant_stages,
        layer_switch=hw.layer_switch_cycles,
    )


# ---------------------------------------------------------------------------
# 버퍼 접근 (출력 고정)
# ---------------------------------------------------------------------------

def activation_read_bytes(spec, hw):
    """층 하나의 활성화 버퍼 읽기 바이트.

    CONV1D : ⌈out_ch ÷ N⌉ × in_ch × (입력 안 창 위치 수). 채널 묶음마다 입력을 다시 읽고 패딩은 읽지 않는다
    FC     : ⌈out_ch ÷ N⌉ × in_ch × in_len
    GAP    : (a) ⌈C ÷ N⌉ × C × in_len, (b)·(c) C × in_len
    """
    if spec.kind == KIND_CONV1D or spec.kind == KIND_FC:
        batch_count = ceil_div(spec.out_ch, hw.pe_count)
        return batch_count * spec.in_ch * valid_window_positions(spec)
    if hw.gap_mode == GAP_DIAGONAL_FC:
        batch_count = ceil_div(spec.in_ch, hw.pe_count)
        return batch_count * spec.in_ch * spec.in_len
    return spec.in_ch * spec.in_len


def weight_read_bytes(spec, hw):
    """층 하나의 가중치 버퍼 읽기 바이트.

    CONV1D, FC : out_ch × out_len × 누산 항 수 (MAC마다 가중치 하나. 출력 고정이라 재사용이 없다)
    GAP        : (a) 대각 가중치 C × C × in_len, (b)·(c) 0 (상수 1)
    """
    if spec.kind == KIND_CONV1D or spec.kind == KIND_FC:
        return spec.out_ch * spec.out_len * spec.terms
    if hw.gap_mode == GAP_DIAGONAL_FC:
        return spec.in_ch * spec.in_ch * spec.in_len
    return 0


def output_write_bytes(spec):
    """층 하나의 출력 쓰기 바이트 = out_ch × out_len (INT8)."""
    return spec.out_ch * spec.out_len


# ---------------------------------------------------------------------------
# 대역폭
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class BandwidthCheck:
    """포트마다 필요한 바이트/클럭(봉우리)과 포트 폭 비교.

    act_need, weight_need : 슬롯마다 읽는 바이트의 최댓값
    out_need              : 배출 한 클럭에 나오는 결과 수의 최댓값 min(R, n)
    extra_cycles          : 포트 제한 때문에 늘어난 사이클 (포트 제한 있는 전체 − 없는 전체)
    """
    act_need: int
    weight_need: int
    out_need: int
    act_limited: bool
    weight_limited: bool
    out_limited: bool
    extra_cycles: int

    def limited(self):
        """포트 하나라도 모자라면 True."""
        return self.act_limited or self.weight_limited or self.out_limited


def bandwidth_check(batches, hw, extra_cycles):
    """채널 묶음 목록에서 포트마다 필요한 바이트/클럭을 구해 포트 폭과 비교한다."""
    act_need = 0
    weight_need = 0
    out_need = 0
    for batch in batches:
        act_need = max(act_need, batch.act_bytes_per_slot)
        weight_need = max(weight_need, batch.weight_bytes_per_slot)
        out_need = max(out_need, min(hw.requant_units, batch.outputs_per_group))
    return BandwidthCheck(
        act_need=act_need,
        weight_need=weight_need,
        out_need=out_need,
        act_limited=act_need > hw.act_read_bytes,
        weight_limited=weight_need > hw.weight_read_bytes,
        out_limited=out_need > hw.out_write_bytes,
        extra_cycles=extra_cycles,
    )


# ---------------------------------------------------------------------------
# 층 예측
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class LayerPrediction:
    """층 하나의 예측.

    mac               : 유효 MAC (CONV1D out_ch × out_len × in_ch × k, FC out_ch × in_ch × in_len, GAP 0)
    gap_accumulations : GAP의 누산 횟수 C × in_len (다른 층은 0)
    hardware_terms    : 출력 묶음 하나의 누산 슬롯 수 (GAP (a)는 C × in_len이라 K_max 검사에 걸릴 수 있다)
    compute_cycles    : CA1 계산 사이클 (포트 제한 없음)
    bubble_cycles     : 배출 거품 (포트 제한 반영)
    fixed             : 고정 비용 항목 (포트 제한 반영)
    total_cycles      : 층 전체 사이클 (포트 제한 반영)
    utilization       : η = (유효 MAC + GAP 누산) ÷ (N × 전체 사이클)
    """
    index: int
    spec: object
    gap_mode: str
    mac: int
    gap_accumulations: int
    hardware_terms: int
    compute_cycles: int
    limited_compute_cycles: int
    bubble_cycles: int
    fixed: FixedCosts
    total_cycles: int
    unlimited_total_cycles: int
    utilization: float
    act_read_bytes: int
    weight_read_bytes: int
    out_write_bytes: int
    bandwidth: BandwidthCheck

    def useful_ops(self):
        """η와 roofline에 쓰는 유효 연산 수 = 유효 MAC + GAP 누산."""
        return self.mac + self.gap_accumulations


def predict_layer(index, spec, hw):
    """층 하나의 사이클, 고정 비용, 거품, η, 버퍼 접근, 대역폭 제한을 계산한다."""
    check_hardware(hw)
    batches = layer_schedule(spec, hw)

    ideal_compute = compute_cycles(batches, hw, use_port_limits=False)
    ideal_bubble = bubble_cycles(batches, hw, use_port_limits=False)
    ideal_fixed = fixed_costs(batches, hw, use_port_limits=False)
    unlimited_total = ideal_compute + ideal_bubble + ideal_fixed.total()

    limited_compute = compute_cycles(batches, hw, use_port_limits=True)
    limited_bubble = bubble_cycles(batches, hw, use_port_limits=True)
    limited_fixed = fixed_costs(batches, hw, use_port_limits=True)
    total = limited_compute + limited_bubble + limited_fixed.total()

    if spec.kind == KIND_GAP:
        mac = 0
        gap_accumulations = spec.in_ch * spec.in_len
        gap_mode = hw.gap_mode
    else:
        mac = spec.out_ch * spec.out_len * spec.terms
        gap_accumulations = 0
        gap_mode = ''

    hardware_terms = 0
    for batch in batches:
        hardware_terms = max(hardware_terms, batch.slots_per_group)

    return LayerPrediction(
        index=index,
        spec=spec,
        gap_mode=gap_mode,
        mac=mac,
        gap_accumulations=gap_accumulations,
        hardware_terms=hardware_terms,
        compute_cycles=ideal_compute,
        limited_compute_cycles=limited_compute,
        bubble_cycles=limited_bubble,
        fixed=limited_fixed,
        total_cycles=total,
        unlimited_total_cycles=unlimited_total,
        utilization=(mac + gap_accumulations) / (hw.pe_count * total),
        act_read_bytes=activation_read_bytes(spec, hw),
        weight_read_bytes=weight_read_bytes(spec, hw),
        out_write_bytes=output_write_bytes(spec),
        bandwidth=bandwidth_check(batches, hw, total - unlimited_total),
    )


# ---------------------------------------------------------------------------
# 추론 전체
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class InferencePrediction:
    """추론 한 번의 예측 : 층 예측 목록과 합."""
    hw: object
    layers: tuple
    total_cycles: int
    t_c_us: float
    total_mac: int
    total_gap_accumulations: int
    utilization: float


def predict_inference(specs, hw):
    """층 목록 전체를 예측한다. 추론 사이클은 층 사이클의 합이고 T_c(µs) = 사이클 ÷ f_clk(MHz)다."""
    check_hardware(hw)
    if len(specs) == 0:
        raise ValueError('층 목록이 비었다')
    layer_predictions = []
    total_cycles = 0
    total_mac = 0
    total_gap = 0
    for index in range(len(specs)):
        prediction = predict_layer(index, specs[index], hw)
        layer_predictions.append(prediction)
        total_cycles += prediction.total_cycles
        total_mac += prediction.mac
        total_gap += prediction.gap_accumulations
    return InferencePrediction(
        hw=hw,
        layers=tuple(layer_predictions),
        total_cycles=total_cycles,
        t_c_us=total_cycles / hw.clock_mhz,
        total_mac=total_mac,
        total_gap_accumulations=total_gap,
        utilization=(total_mac + total_gap) / (hw.pe_count * total_cycles),
    )

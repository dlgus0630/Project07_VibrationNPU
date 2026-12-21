"""성능 모델의 하드웨어 parameter와 하드웨어 JSON 파일 읽기.

parameter는 모두 필수이고 기본값이 없다. 값은 1-1 계산 뒤에 정한다.
PE 수 N은 스윕하는 값이라 하드웨어 JSON에 넣지 않고 명령줄 --pe-counts로 받는다.
그래서 JSON에서는 재양자화기 수와 포트 폭 자리에 문자열 "N"(= 그 스윕의 PE 수)을 쓸 수 있다.
"""
from dataclasses import dataclass
import json
import math


# GAP 처리 방식 (CA14. 성능 모델로 고른다)
GAP_DIAGONAL_FC = 'diagonal_fc'          # (a) 대각 가중치 FC로 방송 구조 그대로
GAP_SINGLE_PE = 'single_pe'              # (b) 채널씩 PE 하나로
GAP_WIDE_ACTIVATION = 'wide_activation'  # (c) 활성화를 N채널 너비로 읽어 PE마다 자기 채널

GAP_MODE_LABELS = {
    GAP_DIAGONAL_FC: '(a) 대각 가중치 FC',
    GAP_SINGLE_PE: '(b) 채널씩 PE 하나',
    GAP_WIDE_ACTIVATION: '(c) N채널 너비 활성화',
}

GAP_MODES_IN_ORDER = (GAP_DIAGONAL_FC, GAP_SINGLE_PE, GAP_WIDE_ACTIVATION)


@dataclass(frozen=True)
class HardwareParams:
    """성능 모델의 하드웨어 parameter. 기본값이 없어 하나라도 빠지면 TypeError가 난다.

    pe_count               : PE 수 N (CA2)
    mul_stages             : 곱셈 파이프라인 단수 MUL_STAGES (0-2 M2. PE 지연은 MUL_STAGES + 2)
    requant_units          : 재양자화기 수 R. 1 또는 N (CA8)
    requant_stages         : 재양자화 파이프라인 단수
    mem_read_latency       : 버퍼 동기 읽기 지연(클럭). 구조 문서 4절 메모리 래퍼 : 1 + 출력 레지스터 수
    act_read_bytes         : 활성화 버퍼 읽기 포트 폭 (바이트/클럭)
    weight_read_bytes      : 가중치 버퍼 읽기 포트 폭 (바이트/클럭)
    out_write_bytes        : 출력(활성화) 버퍼 쓰기 포트 폭 (바이트/클럭)
    clock_mhz              : clk_c 주파수 (MHz)
    descriptor_read_cycles : 층마다 디스크립터를 읽는 사이클
    layer_switch_cycles    : 층마다 층 전환 사이클
    gap_mode               : GAP 처리 방식 'diagonal_fc' / 'single_pe' / 'wide_activation'
    """
    pe_count: int
    mul_stages: int
    requant_units: int
    requant_stages: int
    mem_read_latency: int
    act_read_bytes: int
    weight_read_bytes: int
    out_write_bytes: int
    clock_mhz: float
    descriptor_read_cycles: int
    layer_switch_cycles: int
    gap_mode: str


def _check_int_at_least(name, value, low):
    """value가 정수이고 low 이상인지 본다."""
    if isinstance(value, bool) or not isinstance(value, int):
        raise ValueError(f'{name} {value!r} : 정수여야 한다')
    if value < low:
        raise ValueError(f'{name} {value} : {low} 이상이어야 한다')


def check_hardware(hw):
    """parameter 값이 범위 안이고 서로 맞는지 본다. 맞지 않으면 ValueError."""
    _check_int_at_least('pe_count', hw.pe_count, 1)
    _check_int_at_least('mul_stages', hw.mul_stages, 1)
    _check_int_at_least('requant_units', hw.requant_units, 1)
    if hw.requant_units != 1 and hw.requant_units != hw.pe_count:
        raise ValueError(f'requant_units {hw.requant_units} : 1 또는 N({hw.pe_count})이어야 한다 (CA8)')
    _check_int_at_least('requant_stages', hw.requant_stages, 0)
    _check_int_at_least('mem_read_latency', hw.mem_read_latency, 1)
    _check_int_at_least('act_read_bytes', hw.act_read_bytes, 1)
    _check_int_at_least('weight_read_bytes', hw.weight_read_bytes, 1)
    _check_int_at_least('out_write_bytes', hw.out_write_bytes, 1)
    if isinstance(hw.clock_mhz, bool) or not isinstance(hw.clock_mhz, (int, float)):
        raise ValueError(f'clock_mhz {hw.clock_mhz!r} : 수여야 한다')
    if not math.isfinite(hw.clock_mhz) or hw.clock_mhz <= 0:
        raise ValueError(f'clock_mhz {hw.clock_mhz} : 0보다 커야 한다')
    _check_int_at_least('descriptor_read_cycles', hw.descriptor_read_cycles, 0)
    _check_int_at_least('layer_switch_cycles', hw.layer_switch_cycles, 0)
    if hw.gap_mode not in GAP_MODE_LABELS:
        raise ValueError(f'gap_mode {hw.gap_mode!r} : {", ".join(GAP_MODES_IN_ORDER)} 가운데 하나여야 한다')


# ---------------------------------------------------------------------------
# 하드웨어 JSON
# ---------------------------------------------------------------------------

# JSON 키. 모두 필수다. "N"을 쓸 수 있는 키는 N_ALLOWED_KEYS다.
HARDWARE_JSON_KEYS = (
    'mul_stages',
    'requant_units',
    'requant_stages',
    'mem_read_latency',
    'act_read_bytes',
    'weight_read_bytes',
    'out_write_bytes',
    'clock_mhz',
    'descriptor_read_cycles',
    'layer_switch_cycles',
    'gap_mode',
    'acc_width_bits',
)

N_ALLOWED_KEYS = ('requant_units', 'act_read_bytes', 'weight_read_bytes', 'out_write_bytes')


@dataclass(frozen=True)
class HardwareFile:
    """하드웨어 JSON의 내용. values는 키 → 값이고, "N"은 아직 PE 수로 바꾸지 않은 상태다.

    acc_width_bits는 누산기 폭 A다. 사이클 모델은 쓰지 않고, 데이터 흐름 비교에서 부분합 크기로 쓴다.
    """
    values: dict
    acc_width_bits: int


def hardware_file_from_dict(data):
    """JSON에서 읽은 dict를 검사해 HardwareFile로 만든다. 키가 빠지거나 모르는 키가 있으면 ValueError."""
    if not isinstance(data, dict):
        raise ValueError('하드웨어 JSON의 맨 위는 객체여야 한다')
    for key in HARDWARE_JSON_KEYS:
        if key not in data:
            raise ValueError(f'하드웨어 JSON에 {key}가 없다. 모든 키가 필수다')
    for key in data:
        if key not in HARDWARE_JSON_KEYS:
            raise ValueError(f'하드웨어 JSON의 모르는 키 {key}')
    for key in HARDWARE_JSON_KEYS:
        value = data[key]
        if value == 'N' and key not in N_ALLOWED_KEYS:
            raise ValueError(f'{key}에는 "N"을 쓸 수 없다. "N"은 {", ".join(N_ALLOWED_KEYS)}에만 쓴다')
    _check_int_at_least('acc_width_bits', data['acc_width_bits'], 2)
    values = {}
    for key in HARDWARE_JSON_KEYS:
        if key != 'acc_width_bits':
            values[key] = data[key]
    return HardwareFile(values=values, acc_width_bits=data['acc_width_bits'])


def load_hardware_file(path):
    """하드웨어 JSON 파일을 읽는다."""
    with open(path, encoding='utf-8') as handle:
        data = json.load(handle)
    return hardware_file_from_dict(data)


def _resolve_n(value, pe_count):
    """값이 "N"이면 PE 수로 바꾼다."""
    if value == 'N':
        return pe_count
    return value


def hardware_for_pe_count(hardware_file, pe_count):
    """HardwareFile과 PE 수 하나로 HardwareParams를 만들고 검사한다."""
    values = hardware_file.values
    hw = HardwareParams(
        pe_count=pe_count,
        mul_stages=values['mul_stages'],
        requant_units=_resolve_n(values['requant_units'], pe_count),
        requant_stages=values['requant_stages'],
        mem_read_latency=values['mem_read_latency'],
        act_read_bytes=_resolve_n(values['act_read_bytes'], pe_count),
        weight_read_bytes=_resolve_n(values['weight_read_bytes'], pe_count),
        out_write_bytes=_resolve_n(values['out_write_bytes'], pe_count),
        clock_mhz=values['clock_mhz'],
        descriptor_read_cycles=values['descriptor_read_cycles'],
        layer_switch_cycles=values['layer_switch_cycles'],
        gap_mode=values['gap_mode'],
    )
    check_hardware(hw)
    return hw

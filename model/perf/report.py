"""예측 결과를 마크다운 표와 CSV로 만든다.

표마다 (머리글 목록, 행 목록)을 만드는 함수와, 그것을 마크다운·CSV 글로 바꾸는 함수가 있다.
수는 정해진 자리 수로 적어 같은 입력이면 같은 글이 나온다.
"""
from dataclasses import dataclass
import csv
import io

from cycle_model import MODEL_VERSION
from dataflow import DATAFLOW_LABELS, DATAFLOWS_IN_ORDER, port_needs, verdict_text
from hardware import GAP_DIAGONAL_FC, GAP_MODE_LABELS
from roofline import AGGREGATE_NOTE, BANDWIDTH_NOTE
from shapes import describe_shape


KIND_LABELS = {'conv1d': 'CONV1D', 'fc': 'FC', 'gap': 'GAP'}

# 측정을 적을 빈 열 (예측 → RTL 측정 → 보드 측정 → 차이 설명)
MEASUREMENT_HEADERS = ['RTL 측정', '보드 측정', '차이 %', '원인 한 줄']


@dataclass(frozen=True)
class RunResult:
    """모델 하나, N 하나의 예측 묶음.

    gap_modes : (층 번호, GAP 방식, LayerPrediction) tuple의 목록. GAP 층마다 세 방식을 모두 계산한 것
    """
    model: object
    hw: object
    acc_width_bits: int
    inference: object
    latency: object
    roofline: tuple
    dataflow: object
    gap_modes: tuple


# ---------------------------------------------------------------------------
# 글 형식
# ---------------------------------------------------------------------------

def markdown_table(headers, rows):
    """머리글과 행으로 마크다운 표를 만든다."""
    lines = ['| ' + ' | '.join(headers) + ' |']
    lines.append('|' + '---|' * len(headers))
    for row in rows:
        lines.append('| ' + ' | '.join(row) + ' |')
    return '\n'.join(lines) + '\n'


def csv_text(headers, rows):
    """머리글과 행으로 CSV 글을 만든다. 줄 끝은 \\n이다."""
    buffer = io.StringIO()
    writer = csv.writer(buffer, lineterminator='\n')
    writer.writerow(headers)
    for row in rows:
        writer.writerow(row)
    return buffer.getvalue()


def percent_text(ratio):
    """0 ~ 1 비율을 '88.9 %' 꼴로."""
    return f'{ratio * 100:.1f} %'


def mega_text(value):
    """값을 10^6 단위 소수 셋째 자리로."""
    return f'{value / 1e6:.3f}'


def kind_text(layer):
    """층 종류 이름. GAP은 처리 방식을 붙인다."""
    text = KIND_LABELS[layer.spec.kind]
    if layer.gap_mode:
        text += ' ' + GAP_MODE_LABELS[layer.gap_mode]
    return text


def bandwidth_text(layer, hw):
    """대역폭 제한 칸 : '없음' 또는 모자란 포트와 늘어난 사이클."""
    check = layer.bandwidth
    if not check.limited():
        return '없음'
    parts = []
    if check.act_limited:
        parts.append(f'활성화 {check.act_need} > {hw.act_read_bytes} B/클럭')
    if check.weight_limited:
        parts.append(f'가중치 {check.weight_need} > {hw.weight_read_bytes} B/클럭')
    if check.out_limited:
        parts.append(f'출력 {check.out_need} > {hw.out_write_bytes} B/클럭')
    return ', '.join(parts) + f' : +{check.extra_cycles} 사이클'


# ---------------------------------------------------------------------------
# 층별 예측
# ---------------------------------------------------------------------------

LAYER_MD_HEADERS = [
    '예측 판', '모델', 'N', '층', '종류', '크기', '누산 항 수', '유효 MAC', 'GAP 누산',
    '계산 사이클', '고정 비용', '거품', '전체 사이클', 'η', '대역폭 제한',
] + MEASUREMENT_HEADERS

LAYER_CSV_HEADERS = [
    '예측 판', '모델', 'N', '층', '종류', 'GAP 방식', '크기', '누산 항 수', '유효 MAC', 'GAP 누산',
    '계산 사이클', '포트 제한 계산 사이클', '거품', '고정 비용',
    '디스크립터', '읽기 지연', 'PE 지연', '마지막 배출', '재양자화', '층 전환',
    '전체 사이클', '포트 제한 없는 전체 사이클', 'η',
    '활성화 읽기 B', '가중치 읽기 B', '출력 쓰기 B',
    '필요 활성화 B/클럭', '필요 가중치 B/클럭', '필요 출력 B/클럭', '대역폭 제한', '대역폭 추가 사이클',
] + MEASUREMENT_HEADERS

FIXED_MD_HEADERS = ['모델', 'N', '층', '디스크립터', '읽기 지연', 'PE 지연', '마지막 배출', '재양자화', '층 전환', '합']


def layer_md_rows(results):
    """층별 예측 마크다운 표의 행."""
    rows = []
    for result in results:
        for layer in result.inference.layers:
            rows.append([
                MODEL_VERSION, result.model.name, str(result.hw.pe_count), str(layer.index),
                kind_text(layer), describe_shape(layer.spec), str(layer.hardware_terms),
                str(layer.mac), str(layer.gap_accumulations),
                str(layer.compute_cycles), str(layer.fixed.total()), str(layer.bubble_cycles),
                str(layer.total_cycles), percent_text(layer.utilization), bandwidth_text(layer, result.hw),
                '', '', '', '',
            ])
    return rows


def layer_csv_rows(results):
    """층별 예측 CSV의 행 (고정 비용 항목과 버퍼 접근까지)."""
    rows = []
    for result in results:
        for layer in result.inference.layers:
            fixed = layer.fixed
            check = layer.bandwidth
            rows.append([
                MODEL_VERSION, result.model.name, str(result.hw.pe_count), str(layer.index),
                KIND_LABELS[layer.spec.kind], layer.gap_mode, describe_shape(layer.spec), str(layer.hardware_terms),
                str(layer.mac), str(layer.gap_accumulations),
                str(layer.compute_cycles), str(layer.limited_compute_cycles), str(layer.bubble_cycles), str(fixed.total()),
                str(fixed.descriptor), str(fixed.mem_read), str(fixed.mac_pipeline),
                str(fixed.last_drain), str(fixed.requant), str(fixed.layer_switch),
                str(layer.total_cycles), str(layer.unlimited_total_cycles), f'{layer.utilization:.4f}',
                str(layer.act_read_bytes), str(layer.weight_read_bytes), str(layer.out_write_bytes),
                str(check.act_need), str(check.weight_need), str(check.out_need),
                '예' if check.limited() else '아니오', str(check.extra_cycles),
                '', '', '', '',
            ])
    return rows


def fixed_md_rows(results):
    """고정 비용 항목 마크다운 표의 행."""
    rows = []
    for result in results:
        for layer in result.inference.layers:
            fixed = layer.fixed
            rows.append([
                result.model.name, str(result.hw.pe_count), str(layer.index),
                str(fixed.descriptor), str(fixed.mem_read), str(fixed.mac_pipeline),
                str(fixed.last_drain), str(fixed.requant), str(fixed.layer_switch), str(fixed.total()),
            ])
    return rows


def layers_markdown(results):
    """layers.md 전체 글."""
    lines = [
        f'# 층별 예측 (성능 모델 {MODEL_VERSION})',
        '',
        '- 입력 파일과 명령은 generator.txt에 있다. 식과 가정은 model/perf/README.md 2절이다.',
        '- 계산 사이클 = CA1 식 ⌈out_ch ÷ N⌉ × out_len × 누산 항 수 (포트 제한 없음). GAP은 고른 처리 방식의 식이다.',
        '- 누산 항 수는 출력 하나에 PE가 더하는 항 수다. GAP (a)는 C × in_len이라 K_max 검사(EX2)와 비교한다.',
        '- 전체 사이클 = 계산(포트 제한 반영) + 재양자화 배출 거품 + 고정 비용. η = (유효 MAC + GAP 누산) ÷ (N × 전체 사이클).',
        '- 측정 열은 비어 있다. RTL 측정 뒤 차이가 5 %를 넘는 층마다 원인을 한 줄 적는다. 모델을 고쳐도 이 판의 예측은 지우지 않고 다음 판과 나란히 둔다.',
        '',
        '## 층별 예측',
        '',
        markdown_table(LAYER_MD_HEADERS, layer_md_rows(results)),
        '## 고정 비용 항목',
        '',
        markdown_table(FIXED_MD_HEADERS, fixed_md_rows(results)),
    ]
    return '\n'.join(lines)


# ---------------------------------------------------------------------------
# 추론 합계
# ---------------------------------------------------------------------------

SUMMARY_HEADERS = [
    '예측 판', '모델', 'N', 'f_clk MHz', '전체 사이클', 'T_c µs', '유효 MAC', 'GAP 누산', 'η',
    'fs Hz', 'N_s', '홉', 'W ms', 'H ms', 'T_c ≤ H', 'L ms', 'L_max ms', 'RTL 측정 사이클', '보드 측정 사이클',
]


def summary_rows(results):
    """추론 합계 표의 행."""
    rows = []
    for result in results:
        inference = result.inference
        latency = result.latency
        inputs = result.model.latency
        rows.append([
            MODEL_VERSION, result.model.name, str(result.hw.pe_count), f'{result.hw.clock_mhz:g}',
            str(inference.total_cycles), f'{inference.t_c_us:.3f}',
            str(inference.total_mac), str(inference.total_gap_accumulations), percent_text(inference.utilization),
            f'{inputs.sample_rate_hz:g}', str(inputs.window_samples), str(inputs.hop_samples),
            f'{latency.window_s * 1e3:.3f}', f'{latency.hop_s * 1e3:.3f}', '예' if latency.meets_hop() else '아니오',
            f'{latency.latency_s * 1e3:.3f}', f'{latency.latency_max_s * 1e3:.3f}', '', '',
        ])
    return rows


def summary_markdown(results):
    """summary.md 전체 글."""
    lines = [
        f'# 추론 합계 (성능 모델 {MODEL_VERSION})',
        '',
        '- 전체 사이클은 층 사이클의 합이고 T_c = 전체 사이클 ÷ f_clk다. 트리거에서 첫 층 시작까지의 지연은 넣지 않았다.',
        '- L = f·W + (k − 1)·H + H/2 + T_c, L_max = f·W + k·H + T_c (요구사항 5.1절). REQ-03은 L_max로 확인한다.',
        '- 실시간 조건은 T_c ≤ H다.',
        '',
        markdown_table(SUMMARY_HEADERS, summary_rows(results)),
    ]
    return '\n'.join(lines)


# ---------------------------------------------------------------------------
# roofline
# ---------------------------------------------------------------------------

ROOFLINE_HEADERS = [
    '모델', 'N', '층', '종류', '유효 연산', '읽은 바이트', '연산 강도 (연산/B)',
    '도달 (백만 연산/s)', '연산 천장 (백만 연산/s)', '대역폭 천장 (백만 B/s)', '능선 강도 (연산/B)',
    '닿을 수 있는 값 (백만 연산/s)', '영역',
]


def roofline_rows(results):
    """roofline 표의 행."""
    rows = []
    for result in results:
        for point in result.roofline:
            rows.append([
                result.model.name, str(result.hw.pe_count), str(point.layer_index), KIND_LABELS[point.kind],
                str(point.useful_ops), str(point.read_bytes), f'{point.intensity:.4f}',
                mega_text(point.achieved_ops_per_s), mega_text(point.compute_ceiling),
                mega_text(point.bandwidth_ceiling), f'{point.ridge_intensity:.4f}',
                mega_text(point.attainable_ops_per_s), point.limit,
            ])
    return rows


def roofline_markdown(results):
    """roofline.md 전체 글."""
    lines = [
        f'# roofline 자료 (성능 모델 {MODEL_VERSION})',
        '',
        '- ' + BANDWIDTH_NOTE,
        '- ' + AGGREGATE_NOTE,
        '- 가로축은 연산 강도(유효 연산 ÷ 버퍼에서 읽은 바이트), 세로축은 연산/s다. 유효 연산은 MAC과 GAP 누산이다.',
        '- 연산 천장은 N × f_clk, 능선 강도는 연산 천장 ÷ 대역폭 천장이다. 영역은 강도가 능선 이상이면 연산, 작으면 대역폭이다. 그림은 roofline.csv로 그린다.',
        '',
        markdown_table(ROOFLINE_HEADERS, roofline_rows(results)),
    ]
    return '\n'.join(lines)


# ---------------------------------------------------------------------------
# 데이터 흐름 비교
# ---------------------------------------------------------------------------

DATAFLOW_CSV_HEADERS = [
    '모델', 'N', '층', '종류', '방식', '활성화 읽기', '가중치 읽기', '부분합 쓰기', '부분합 읽기', '출력 쓰기',
    '접근 합', '바이트 합', '계산 사이클',
]

DATAFLOW_TOTAL_HEADERS = ['방식', '접근 합', '바이트 합', '계산 사이클', '출력 고정 대비 접근 감소', '판정']

PORT_HEADERS = ['방식', '활성화 뱅크', '활성화 B/클럭', '가중치 뱅크', '가중치 B/클럭', '부분합 뱅크', '부분합 비트/클럭 (읽기·쓰기 각각)', '비고']


def psum_bytes(acc_width_bits):
    """부분합 하나의 바이트 = ⌈A ÷ 8⌉ [판단]."""
    return -(-acc_width_bits // 8)


def dataflow_csv_rows(results):
    """데이터 흐름 비교 CSV의 행 : 층마다 세 방식, 그리고 방식마다 합."""
    rows = []
    for result in results:
        comparison = result.dataflow
        width = psum_bytes(result.acc_width_bits)
        for layer_counts in comparison.layers:
            for position in range(len(DATAFLOWS_IN_ORDER)):
                counts = layer_counts.counts[position]
                rows.append(_dataflow_count_row(result, str(layer_counts.layer_index), KIND_LABELS[layer_counts.kind],
                                                DATAFLOWS_IN_ORDER[position], counts, width))
        for position in range(len(DATAFLOWS_IN_ORDER)):
            counts = comparison.totals[position]
            rows.append(_dataflow_count_row(result, '합', '', DATAFLOWS_IN_ORDER[position], counts, width))
    return rows


def _dataflow_count_row(result, layer_text, kind, dataflow, counts, width):
    """데이터 흐름 CSV 한 행."""
    return [
        result.model.name, str(result.hw.pe_count), layer_text, kind, DATAFLOW_LABELS[dataflow],
        str(counts.act_reads), str(counts.weight_reads), str(counts.psum_writes), str(counts.psum_reads),
        str(counts.out_writes), str(counts.total()), str(counts.total_bytes(width)), str(counts.compute_cycles),
    ]


def dataflow_total_rows(result):
    """모델 하나, N 하나의 방식별 합과 판정 행."""
    comparison = result.dataflow
    width = psum_bytes(result.acc_width_bits)
    baseline = comparison.totals[0]
    rows = [[
        DATAFLOW_LABELS[DATAFLOWS_IN_ORDER[0]], str(baseline.total()), str(baseline.total_bytes(width)),
        str(baseline.compute_cycles), '기준', '시작 구조 (CA1)',
    ]]
    for verdict_index in range(len(comparison.verdicts)):
        verdict = comparison.verdicts[verdict_index]
        counts = comparison.totals[verdict_index + 1]
        rows.append([
            DATAFLOW_LABELS[verdict.dataflow], str(counts.total()), str(counts.total_bytes(width)),
            str(counts.compute_cycles), f'{verdict.reduction_percent:.1f} %',
            verdict_text(verdict, comparison.threshold_percent),
        ])
    return rows


def port_rows(result):
    """모델 하나, N 하나의 방식별 뱅크·폭 행."""
    rows = []
    for dataflow in DATAFLOWS_IN_ORDER:
        needs = port_needs(dataflow, result.hw.pe_count, result.acc_width_bits)
        rows.append([
            DATAFLOW_LABELS[dataflow], str(needs.act_banks), str(needs.act_bytes_per_clk),
            str(needs.weight_banks), str(needs.weight_bytes_per_clk),
            str(needs.psum_banks), str(needs.psum_bits_per_clk), needs.note,
        ])
    return rows


def dataflow_markdown(results):
    """dataflow.md 전체 글."""
    lines = [
        f'# 데이터 흐름 비교 (성능 모델 {MODEL_VERSION}, 분석만)',
        '',
        '- RTL은 출력 고정 하나만 만든다(CA1). 다른 두 방식은 같은 층 목록과 N에서 셈만 한다.',
        '- 접근은 원소 단위다. 활성화·가중치·출력은 INT8 하나, 부분합은 누산기 폭 A비트 하나가 접근 한 번이다. 바이트 합은 부분합을 ⌈A ÷ 8⌉ B로 센다.',
        '- 계산 사이클은 고정 비용과 거품을 뺀 값이다. GAP은 세 방식 모두 출력 고정의 셈(고른 GAP 방식)이다.',
        '- 판정 기준은 CA1의 다시 열 조건 "버퍼 접근 횟수 20 % 이상 차이"이고 이번 실행의 기준값은 아래 표에 있다. '
        '기준에 닿아도 까닭을 모델 특성(채널 수, 입력 길이, 커널)으로 설명할 수 있어야 다시 연다.',
        '',
    ]
    for result in results:
        lines.append(f'## {result.model.name}, N = {result.hw.pe_count} (기준 {result.dataflow.threshold_percent:g} %)')
        lines.append('')
        lines.append(markdown_table(DATAFLOW_TOTAL_HEADERS, dataflow_total_rows(result)))
        lines.append(markdown_table(PORT_HEADERS, port_rows(result)))
    lines.append('## 층별 셈')
    lines.append('')
    lines.append(markdown_table(DATAFLOW_CSV_HEADERS, dataflow_csv_rows(results)))
    return '\n'.join(lines)


# ---------------------------------------------------------------------------
# GAP 처리 방식 비교
# ---------------------------------------------------------------------------

GAP_HEADERS = [
    '모델', 'N', '층', '방식', '고른 방식', '계산 사이클', '전체 사이클', '출력 하나의 누산 슬롯',
    '활성화 읽기 B', '가중치 읽기 B', '대각 가중치 저장 B', '필요 활성화 B/클럭', '대역폭 제한',
]


def gap_rows(results):
    """GAP 층마다 세 방식의 행."""
    rows = []
    for result in results:
        for layer_index, mode, layer in result.gap_modes:
            stored = 0
            if mode == GAP_DIAGONAL_FC:
                stored = layer.weight_read_bytes
            rows.append([
                result.model.name, str(result.hw.pe_count), str(layer_index), GAP_MODE_LABELS[mode],
                '*' if mode == result.hw.gap_mode else '',
                str(layer.compute_cycles), str(layer.total_cycles), str(layer.hardware_terms),
                str(layer.act_read_bytes), str(layer.weight_read_bytes), str(stored),
                str(layer.bandwidth.act_need), bandwidth_text(layer, result.hw),
            ])
    return rows


def gap_markdown(results):
    """gap_modes.md 전체 글."""
    lines = [
        f'# GAP 처리 방식 비교 (성능 모델 {MODEL_VERSION}, CA14)',
        '',
        '- (a) 대각 가중치 FC : ⌈C ÷ N⌉ × C × in_len. 방송 구조 그대로이고 컴파일러가 대각 가중치(C × C × in_len B)를 적재한다. 출력 하나의 누산 슬롯이 C × in_len이라 K_max 검사(EX2)에 걸릴 수 있다.',
        '- (b) 채널씩 PE 하나 : C × in_len. 가중치는 상수 1이라 읽지 않는다.',
        '- (c) N채널 너비 활성화 : ⌈C ÷ N⌉ × in_len. 활성화 포트가 N B/클럭이어야 한다.',
        '- "고른 방식" 칸의 *가 하드웨어 JSON의 gap_mode이고, 다른 표는 그 방식으로 계산했다.',
        '',
        markdown_table(GAP_HEADERS, gap_rows(results)),
    ]
    return '\n'.join(lines)

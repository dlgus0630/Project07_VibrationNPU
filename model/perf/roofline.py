"""roofline 자료 : 층마다 연산 강도와 도달 연산률, 천장 두 개.

    연산 강도     = 유효 연산 ÷ 버퍼에서 읽은 바이트 (활성화 + 가중치)
    도달 연산률   = 유효 연산 ÷ (층 전체 사이클 ÷ f_clk) = η × N × f_clk
    연산 천장     = N × f_clk
    대역폭 천장   = (활성화 읽기 포트 + 가중치 읽기 포트) 바이트/클럭 × f_clk
    닿을 수 있는 값 = min(연산 천장, 연산 강도 × 대역폭 천장)
    능선 강도     = 연산 천장 ÷ 대역폭 천장. 강도가 이보다 작으면 대역폭 쪽 영역이다

유효 연산은 CONV1D·FC의 MAC과 GAP의 누산이다.
대역폭은 온칩 버퍼 대역폭이다. 그림은 만들지 않고 표로 낸다(report.py).
대역폭 천장은 두 읽기 포트를 합친 값이라, 포트마다 따로 본 판정(cycle_model.BandwidthCheck)과 다를 수 있다.
"""
from dataclasses import dataclass


BANDWIDTH_NOTE = ('대역폭은 온칩 버퍼 대역폭이다. 가중치는 실행 전에 온칩에 적재하고(CA6) PS와 DDR은 판정 경로에 없다(REQ-10). '
                  '대역폭 천장은 (활성화 읽기 포트 + 가중치 읽기 포트) 바이트/클럭 × f_clk다.')

AGGREGATE_NOTE = ('대역폭 천장은 두 포트를 합친 값이다. 포트마다 따로 본 제한은 층별 예측 표의 "대역폭 제한" 칸이고, 두 판정은 다를 수 있다. '
                  '예 : 출력 채널 묶음의 PE가 다 차지 않으면 가중치 포트가 남는데도 강도가 낮아져 대역폭 쪽 영역에 찍힌다. '
                  '출력 고정은 MAC마다 가중치 1 B를 읽으므로 강도가 1보다 작다.')

LIMIT_COMPUTE = '연산'
LIMIT_BANDWIDTH = '대역폭'


@dataclass(frozen=True)
class RooflinePoint:
    """층 하나의 roofline 점. 연산률 단위는 연산/s, 대역폭 단위는 바이트/s.

    limit : 강도가 능선 강도 이상이면 '연산', 작으면 '대역폭' (roofline에서 점이 놓이는 영역)
    """
    layer_index: int
    kind: str
    useful_ops: int
    read_bytes: int
    intensity: float
    achieved_ops_per_s: float
    compute_ceiling: float
    bandwidth_ceiling: float
    ridge_intensity: float
    attainable_ops_per_s: float
    limit: str


def roofline_point(layer, hw):
    """층 예측 하나에서 roofline 점을 만든다."""
    clock_hz = hw.clock_mhz * 1e6
    useful = layer.useful_ops()
    read_bytes = layer.act_read_bytes + layer.weight_read_bytes
    intensity = useful / read_bytes
    compute_ceiling = hw.pe_count * clock_hz
    bandwidth_ceiling = (hw.act_read_bytes + hw.weight_read_bytes) * clock_hz
    bandwidth_bound = intensity * bandwidth_ceiling
    if compute_ceiling <= bandwidth_bound:
        attainable = compute_ceiling
        limit = LIMIT_COMPUTE
    else:
        attainable = bandwidth_bound
        limit = LIMIT_BANDWIDTH
    return RooflinePoint(
        layer_index=layer.index,
        kind=layer.spec.kind,
        useful_ops=useful,
        read_bytes=read_bytes,
        intensity=intensity,
        achieved_ops_per_s=useful * clock_hz / layer.total_cycles,
        compute_ceiling=compute_ceiling,
        bandwidth_ceiling=bandwidth_ceiling,
        ridge_intensity=compute_ceiling / bandwidth_ceiling,
        attainable_ops_per_s=attainable,
        limit=limit,
    )


def roofline_points(inference):
    """추론 예측의 층마다 roofline 점을 만든다."""
    points = []
    for layer in inference.layers:
        points.append(roofline_point(layer, inference.hw))
    return points

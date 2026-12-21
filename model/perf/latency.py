"""지연 L (docs/requirements.md 5.1절의 식).

    평균 위상 : L     ≈ f·W + (k − 1)·H + H/2 + T_c
    최악 위상 : L_max ≈ f·W + k·H + T_c

    W = N_s ÷ fs (창 길이), H = 홉 ÷ fs (판정 주기)
    f : 고장 신호가 창의 몇 분의 1을 채워야 판정이 바뀌는가
    k : 차단까지 필요한 연속 이상 판정 횟수
    T_c : 창 끝에서 판정까지의 연산 지연

식의 입력은 모두 인자로 받는다. 기본값이 없다. 값은 1-1에서 정한다.
"""
from dataclasses import dataclass


def window_seconds(window_samples, sample_rate_hz):
    """창 길이 W = N_s ÷ fs (초)."""
    return window_samples / sample_rate_hz


def hop_seconds(hop_samples, sample_rate_hz):
    """판정 주기 H = 홉 ÷ fs (초)."""
    return hop_samples / sample_rate_hz


def latency_mean_seconds(*, fault_fraction, window_s, decisions_to_trip, hop_s, compute_s):
    """평균 위상 지연 L = f·W + (k − 1)·H + H/2 + T_c (초)."""
    return fault_fraction * window_s + (decisions_to_trip - 1) * hop_s + hop_s / 2 + compute_s


def latency_max_seconds(*, fault_fraction, window_s, decisions_to_trip, hop_s, compute_s):
    """최악 위상 지연 L_max = f·W + k·H + T_c (초). REQ-03은 이 값으로 확인한다(결정 안건 2)."""
    return fault_fraction * window_s + decisions_to_trip * hop_s + compute_s


@dataclass(frozen=True)
class LatencyInputs:
    """지연 식의 입력. 모두 필수다.

    sample_rate_hz    : fs
    window_samples    : N_s (모델 입력 길이)
    hop_samples       : 홉
    fault_fraction    : f
    decisions_to_trip : k
    """
    sample_rate_hz: float
    window_samples: int
    hop_samples: int
    fault_fraction: float
    decisions_to_trip: int


def check_latency_inputs(inputs):
    """지연 입력이 범위 안인지 본다. 맞지 않으면 ValueError."""
    if isinstance(inputs.sample_rate_hz, bool) or not isinstance(inputs.sample_rate_hz, (int, float)) or inputs.sample_rate_hz <= 0:
        raise ValueError(f'sample_rate_hz {inputs.sample_rate_hz!r} : 0보다 큰 수여야 한다')
    if isinstance(inputs.window_samples, bool) or not isinstance(inputs.window_samples, int) or inputs.window_samples < 1:
        raise ValueError(f'window_samples {inputs.window_samples!r} : 1 이상의 정수여야 한다')
    if isinstance(inputs.hop_samples, bool) or not isinstance(inputs.hop_samples, int) or inputs.hop_samples < 1:
        raise ValueError(f'hop_samples {inputs.hop_samples!r} : 1 이상의 정수여야 한다')
    if isinstance(inputs.fault_fraction, bool) or not isinstance(inputs.fault_fraction, (int, float)):
        raise ValueError(f'fault_fraction {inputs.fault_fraction!r} : 수여야 한다')
    if inputs.fault_fraction < 0 or inputs.fault_fraction > 1:
        raise ValueError(f'fault_fraction {inputs.fault_fraction} : 0 ~ 1이어야 한다')
    if isinstance(inputs.decisions_to_trip, bool) or not isinstance(inputs.decisions_to_trip, int) or inputs.decisions_to_trip < 1:
        raise ValueError(f'decisions_to_trip {inputs.decisions_to_trip!r} : 1 이상의 정수여야 한다')


@dataclass(frozen=True)
class LatencyResult:
    """지연 계산 결과 (초)."""
    window_s: float
    hop_s: float
    compute_s: float
    latency_s: float
    latency_max_s: float

    def meets_hop(self):
        """실시간 조건 T_c ≤ H (요구사항 5.1절 H 행)."""
        return self.compute_s <= self.hop_s


def latency_for(inputs, t_c_us):
    """지연 입력과 T_c(µs)로 W, H, L, L_max를 계산한다."""
    check_latency_inputs(inputs)
    window_s = window_seconds(inputs.window_samples, inputs.sample_rate_hz)
    hop_s = hop_seconds(inputs.hop_samples, inputs.sample_rate_hz)
    compute_s = t_c_us / 1e6
    return LatencyResult(
        window_s=window_s,
        hop_s=hop_s,
        compute_s=compute_s,
        latency_s=latency_mean_seconds(
            fault_fraction=inputs.fault_fraction, window_s=window_s,
            decisions_to_trip=inputs.decisions_to_trip, hop_s=hop_s, compute_s=compute_s,
        ),
        latency_max_s=latency_max_seconds(
            fault_fraction=inputs.fault_fraction, window_s=window_s,
            decisions_to_trip=inputs.decisions_to_trip, hop_s=hop_s, compute_s=compute_s,
        ),
    )

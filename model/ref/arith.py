"""기준 모델의 정수 산술 정의 : 되돌아감, 반올림, ReLU, 포화, 재양자화.

결정 번호는 docs/architecture.md 2절 결정 표의 번호다.
    CA8  재양자화 : 출력 채널마다 bias, 정수 배율 M, 오른쪽 시프트 s. ReLU는 포화 전에 적용
    CA9  넘침 : 누산기는 A비트 되돌아감, 재양자화 출력은 INT8 포화
    CA10 반올림 : 2^(s−1)을 더하고 산술 오른쪽 시프트

하드웨어 parameter(A, bias 폭, W_M, s 최댓값, K_max)는 HwParams로 받는다. 기본값을 두지 않는다.
모든 계산은 Python 정수(폭 제한 없음)로 하고, 폭은 이 파일의 함수가 명시적으로 자른다.
"""
from dataclasses import dataclass


INT8_MIN = -128
INT8_MAX = 127


class ParameterRangeError(ValueError):
    """bias, M, s가 하드웨어 표 폭이나 범위 밖이다. 컴파일러가 거부할 값이다 (CA9 bias 폭, CA8 W_M)."""


# ---------------------------------------------------------------------------
# 하드웨어 parameter
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class HwParams:
    """하드웨어 parameter. 값은 1-1 계산과 2단계 비트 폭 스윕에서 정하므로 기본값이 없다.

    acc_width  : 누산기 폭 A (부호 포함). 누산은 이 폭으로 되돌아간다 (CA9)
    bias_width : bias 표 폭 (부호 포함). CA9의 조건 "bias 폭 ≤ A"를 지켜야 한다
    mult_width : 배율 M의 폭 W_M (부호 없음, M = 0 ~ 2^W_M − 1)
    shift_max  : 시프트 s의 최댓값 (s = 0 ~ shift_max)
    k_max      : 누산 항 수의 최댓값 K_max. 층의 항 수가 이를 넘으면 거부한다 (EX2)
    """
    acc_width: int
    bias_width: int
    mult_width: int
    shift_max: int
    k_max: int


def check_hw_params(hw):
    """parameter끼리 맞지 않으면 ValueError를 낸다."""
    if hw.acc_width < 2:
        raise ValueError(f'acc_width {hw.acc_width} : 2 이상이어야 한다')
    if hw.bias_width < 1:
        raise ValueError(f'bias_width {hw.bias_width} : 1 이상이어야 한다')
    if hw.bias_width > hw.acc_width:
        raise ValueError(f'bias_width {hw.bias_width} > acc_width {hw.acc_width} : CA9는 bias 폭 ≤ A다')
    if hw.mult_width < 1:
        raise ValueError(f'mult_width {hw.mult_width} : 1 이상이어야 한다')
    if hw.shift_max < 0:
        raise ValueError(f'shift_max {hw.shift_max} : 0 이상이어야 한다')
    if hw.k_max < 1:
        raise ValueError(f'k_max {hw.k_max} : 1 이상이어야 한다')


def min_acc_width(k_max):
    """K_max 항을 넘침 없이 더하는 누산기 폭의 최솟값 A_min (CA9의 식).

    조건 : 2^(A−1) − 1 ≥ K_max × 2^14 (INT8 × INT8 곱의 크기 최댓값은 2^14).
    A_min = ⌊log2 K_max⌋ + 16 이고, ⌊log2 K⌋ = K.bit_length() − 1 이다.
    """
    if k_max < 1:
        raise ValueError(f'k_max {k_max} : 1 이상이어야 한다')
    return k_max.bit_length() + 15


# ---------------------------------------------------------------------------
# 폭 검사
# ---------------------------------------------------------------------------

def fits_signed(value, width):
    """value가 width비트 2의 보수 범위(−2^(width−1) ~ 2^(width−1) − 1) 안이면 True."""
    low = -(1 << (width - 1))
    high = (1 << (width - 1)) - 1
    return low <= value <= high


def fits_unsigned(value, width):
    """value가 width비트 부호 없는 범위(0 ~ 2^width − 1) 안이면 True."""
    return 0 <= value <= (1 << width) - 1


# ---------------------------------------------------------------------------
# 되돌아감 (CA9, 0-2 M4)
# ---------------------------------------------------------------------------

def wrap_signed(value, width):
    """value의 아래 width비트를 2의 보수로 읽은 값. 누산기 넘침은 이렇게 되돌아간다 (CA9).

    2의 보수 덧셈은 2^width로 나눈 나머지 계산이라, 항마다 되돌아가게 더한 값과
    정확히 더한 뒤 한 번 되돌린 값이 같다. 층 계산은 뒤의 방법을 쓴다.
    """
    modulus = 1 << width
    half = 1 << (width - 1)
    return ((value + half) % modulus) - half


# ---------------------------------------------------------------------------
# 반올림 (CA10)
# ---------------------------------------------------------------------------

def round_shift(value, shift):
    """round(value ÷ 2^shift) : 2^(shift−1)을 더하고 산술 오른쪽 시프트 (CA10).

    - 딱 반인 값은 +∞ 쪽으로 간다 : 2.5 → 3, −2.5 → −2.
    - shift = 0 이면 더할 값이 0이고 시프트도 없다. value를 그대로 돌려준다.
    - Python의 >> 는 음수에서 내림(−∞ 쪽)이라 산술 오른쪽 시프트와 같다.
    """
    if shift < 0:
        raise ValueError(f'shift {shift} : 0 이상이어야 한다')
    if shift == 0:
        return value
    round_constant = 1 << (shift - 1)
    return (value + round_constant) >> shift


# ---------------------------------------------------------------------------
# ReLU와 포화 (CA8, CA9)
# ---------------------------------------------------------------------------

def relu(value):
    """음수면 0, 아니면 그대로. 재양자화에서 포화 전에 넓은 폭의 값에 적용한다 (CA8)."""
    if value < 0:
        return 0
    return value


def saturate_int8(value):
    """INT8 범위(−128 ~ 127)로 포화한다. 재양자화 출력의 넘침 처리다 (CA9)."""
    if value > INT8_MAX:
        return INT8_MAX
    if value < INT8_MIN:
        return INT8_MIN
    return value


# ---------------------------------------------------------------------------
# 재양자화 (CA8)
# ---------------------------------------------------------------------------

def check_requant_entry(bias, multiplier, shift, hw):
    """출력 채널 하나의 재양자화 표 값(bias, M, s)이 하드웨어 범위 안인지 본다.

    범위 밖이면 ParameterRangeError. 표에 담을 수 없는 값이라 컴파일러가 거부한다.
    """
    if not fits_signed(bias, hw.bias_width):
        raise ParameterRangeError(f'bias {bias} : {hw.bias_width}비트 부호 있는 범위 밖')
    if not fits_unsigned(multiplier, hw.mult_width):
        raise ParameterRangeError(f'M {multiplier} : {hw.mult_width}비트 부호 없는 범위 밖')
    if shift < 0 or shift > hw.shift_max:
        raise ParameterRangeError(f's {shift} : 0 ~ {hw.shift_max} 밖')


def requantize(acc, bias, multiplier, shift, use_relu, hw):
    """누산기 값 하나를 INT8 출력 하나로 바꾼다 (CA8, CA9, CA10).

        y = sat8(relu(round((acc + bias) × M ÷ 2^s)))      relu는 use_relu일 때만

    - acc : A비트로 되돌아간 누산기 값 (CA9).
    - acc + bias : bias 폭 ≤ A이므로 A + 1비트 안이다. 여기서는 되돌아가지 않는다 (CA9).
    - × M, 반올림 : 정확한 정수 계산이다. 반올림은 round_shift (CA10).
    - ReLU는 넓은 폭의 반올림 결과에 적용하고 그 뒤에 INT8로 포화한다 (CA8).
      아래 8비트만 남긴 값의 부호로 ReLU를 하면 결과가 달라진다.
    """
    if not fits_signed(acc, hw.acc_width):
        raise ValueError(f'acc {acc} : {hw.acc_width}비트 누산기 범위 밖')
    check_requant_entry(bias, multiplier, shift, hw)
    biased = acc + bias
    scaled = biased * multiplier
    rounded = round_shift(scaled, shift)
    if use_relu:
        rounded = relu(rounded)
    return saturate_int8(rounded)

"""실수 모델과 오차 보고 : 같은 층 설명을 반올림·포화·되돌아감 없이 실수로 계산한다.

실수 모델이 하는 일 :
    - 가중치, bias, M, s는 정수 모델과 같은 값을 쓴다.
    - 재양자화를 (acc + bias) × M ÷ 2^s 의 실수 값으로 하고, ReLU만 적용한다 (반올림, INT8 포화 없음).
    - 누산은 되돌아가지 않는다. 다음 층에는 실수 값을 그대로 넘긴다.

그래서 두 모델의 차이는 정수 경로의 반올림(CA10), 포화(CA9), 되돌아감(CA9)이 만든 오차다.
가중치를 INT8로 바꿀 때의 오차는 들어 있지 않다. 그것은 학습 쪽 실수 가중치가 있어야 잰다.
오차의 단위는 각 층 출력의 INT8 한 칸(LSB)이다.

정수 모델(layers.py)과 계산 방법을 일부러 다르게 썼다 : 여기서는 0을 실제로 붙인 배열에서 창을 잘라 numpy로 곱해 더한다.
"""
from dataclasses import dataclass

import numpy as np

from layers import (
    Conv1dLayer,
    FcLayer,
    GapLayer,
    argmax_first,
    check_input,
    check_model,
    class_scores,
    conv_output_length,
    run_model_int,
)


# ---------------------------------------------------------------------------
# 층 계산 (실수)
# ---------------------------------------------------------------------------

def scale_float(total, multiplier, shift, use_relu):
    """재양자화의 실수판 : total × M ÷ 2^s, use_relu면 음수를 0으로. 반올림과 포화는 하지 않는다."""
    value = total * multiplier / (2.0 ** shift)
    if use_relu and value < 0.0:
        value = 0.0
    return value


def conv1d_float(layer, values):
    """CONV1D 실수 계산. values는 [in_ch][in_len] 실수 배열이다."""
    in_len = values.shape[1]
    out_len = conv_output_length(in_len, layer.kernel, layer.stride, layer.pad)
    padded = np.zeros((layer.in_ch, in_len + 2 * layer.pad), dtype=np.float64)
    padded[:, layer.pad:layer.pad + in_len] = values
    weights = np.array(layer.weights, dtype=np.float64)
    outputs = np.zeros((layer.out_ch, out_len), dtype=np.float64)
    for out_t in range(out_len):
        window_start = out_t * layer.stride
        window = padded[:, window_start:window_start + layer.kernel]
        for out_c in range(layer.out_ch):
            total = float(np.sum(window * weights[out_c])) + layer.bias[out_c]
            outputs[out_c, out_t] = scale_float(total, layer.multiplier[out_c], layer.shift[out_c], layer.relu)
    return outputs


def gap_float(layer, values):
    """GAP 실수 계산. 채널마다 길이 축 합에 bias를 더하고 배율을 곱한다."""
    outputs = np.zeros((layer.channels, 1), dtype=np.float64)
    for channel in range(layer.channels):
        total = float(np.sum(values[channel])) + layer.bias[channel]
        outputs[channel, 0] = scale_float(total, layer.multiplier[channel], layer.shift[channel], layer.relu)
    return outputs


def fc_float(layer, values):
    """FC 실수 계산. 입력 [in_ch][in_len] 전체와 가중치 [out_c]를 곱해 더한다."""
    weights = np.array(layer.weights, dtype=np.float64)
    outputs = np.zeros((layer.out_ch, 1), dtype=np.float64)
    for out_c in range(layer.out_ch):
        total = float(np.sum(values * weights[out_c])) + layer.bias[out_c]
        outputs[out_c, 0] = scale_float(total, layer.multiplier[out_c], layer.shift[out_c], layer.relu)
    return outputs


def run_layer_float(layer, values):
    """층 종류에 맞는 실수 계산 함수를 부른다."""
    if isinstance(layer, Conv1dLayer):
        return conv1d_float(layer, values)
    if isinstance(layer, GapLayer):
        return gap_float(layer, values)
    if isinstance(layer, FcLayer):
        return fc_float(layer, values)
    raise ValueError(f'지원하지 않는 층 종류 {type(layer).__name__}')


def run_model_float(layers, tensor, hw):
    """모델 전체를 실수로 계산하고 층마다의 출력 배열 목록을 돌려준다. 검사는 정수 모델과 같다."""
    in_ch = len(tensor)
    in_len = len(tensor[0]) if in_ch > 0 else 0
    check_model(layers, in_ch, in_len, hw)
    check_input(tensor, in_ch, in_len)
    outputs = []
    current = np.array(tensor, dtype=np.float64)
    for layer in layers:
        current = run_layer_float(layer, current)
        outputs.append(current)
    return outputs


# ---------------------------------------------------------------------------
# 오차 보고
# ---------------------------------------------------------------------------

@dataclass
class LayerError:
    """층 하나의 오차 (정수 출력 − 실수 출력, 단위 INT8 한 칸).

    count         : 출력 개수
    max_abs       : |오차| 최댓값
    mean          : 오차 평균 (치우침)
    rms           : 오차 제곱 평균의 제곱근
    upto_half     : |오차| ≤ 0.5 인 개수 (반올림 하나로 생기는 크기)
    upto_one      : 0.5 < |오차| ≤ 1
    upto_two      : 1 < |오차| ≤ 2
    upto_four     : 2 < |오차| ≤ 4
    above_four    : |오차| > 4
    outside_int8  : 실수 값이 정수 경로에서 포화될 크기(≥ 127.5 또는 < −128.5)인 개수
    """
    layer_index: int
    count: int
    max_abs: float
    mean: float
    rms: float
    upto_half: int
    upto_one: int
    upto_two: int
    upto_four: int
    above_four: int
    outside_int8: int


@dataclass
class ErrorReport:
    """모델 하나의 오차 보고 : 층마다의 LayerError와 두 모델의 argmax."""
    layers: list
    int_argmax: int
    float_argmax: int


def compare_layer(layer_index, int_tensor, float_values):
    """한 층의 정수 출력과 실수 출력을 비교해 LayerError를 만든다."""
    int_values = np.array(int_tensor, dtype=np.float64)
    errors = (int_values - float_values).ravel()
    abs_errors = np.abs(errors)
    float_flat = float_values.ravel()
    upto_half = int(np.count_nonzero(abs_errors <= 0.5))
    upto_one = int(np.count_nonzero((abs_errors > 0.5) & (abs_errors <= 1.0)))
    upto_two = int(np.count_nonzero((abs_errors > 1.0) & (abs_errors <= 2.0)))
    upto_four = int(np.count_nonzero((abs_errors > 2.0) & (abs_errors <= 4.0)))
    above_four = int(np.count_nonzero(abs_errors > 4.0))
    outside_int8 = int(np.count_nonzero((float_flat >= 127.5) | (float_flat < -128.5)))
    return LayerError(
        layer_index=layer_index,
        count=int(errors.size),
        max_abs=float(np.max(abs_errors)),
        mean=float(np.mean(errors)),
        rms=float(np.sqrt(np.mean(errors * errors))),
        upto_half=upto_half,
        upto_one=upto_one,
        upto_two=upto_two,
        upto_four=upto_four,
        above_four=above_four,
        outside_int8=outside_int8,
    )


def error_report(layers, tensor, hw):
    """정수 모델과 실수 모델을 같은 입력으로 돌려 층마다의 오차와 argmax를 돌려준다.

    argmax는 마지막 층 출력 길이가 1일 때만 정한다 (layers.class_scores).
    두 모델 모두 같은 점수가 여럿이면 작은 번호를 고른다.
    """
    int_outputs = run_model_int(layers, tensor, hw)
    float_outputs = run_model_float(layers, tensor, hw)
    layer_errors = []
    for index in range(len(layers)):
        layer_errors.append(compare_layer(index, int_outputs[index], float_outputs[index]))
    int_scores = class_scores(int_outputs[-1])
    float_scores = []
    for channel in range(float_outputs[-1].shape[0]):
        float_scores.append(float(float_outputs[-1][channel, 0]))
    return ErrorReport(
        layers=layer_errors,
        int_argmax=argmax_first(int_scores),
        float_argmax=argmax_first(float_scores),
    )


def format_error_report(report):
    """ErrorReport를 사람이 읽는 표(문자열)로 만든다."""
    lines = []
    lines.append('오차 = 정수 출력 − 실수 출력 (단위 : 층 출력의 INT8 한 칸)')
    lines.append('층 | 개수 | 최대 |오차| | 평균 | RMS | ≤0.5 | ≤1 | ≤2 | ≤4 | >4 | 포화 크기')
    for item in report.layers:
        lines.append(
            f'{item.layer_index} | {item.count} | {item.max_abs:.4f} | {item.mean:+.4f} | {item.rms:.4f} | '
            f'{item.upto_half} | {item.upto_one} | {item.upto_two} | {item.upto_four} | {item.above_four} | '
            f'{item.outside_int8}'
        )
    lines.append(f'argmax : 정수 {report.int_argmax}, 실수 {report.float_argmax}')
    return '\n'.join(lines) + '\n'

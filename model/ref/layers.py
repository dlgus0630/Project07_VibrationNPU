"""기준 모델의 층 설명과 정수 계산 : 1D 합성곱(CONV1D), 전역 평균 풀링(GAP), 완전 연결(FC).

텐서 표기 : tensor[c][t]. c는 채널, t는 길이 축의 위치다. 값은 Python 정수다.
층 설명은 디스크립터 인코딩과 떨어진 Python 객체다. 디스크립터 필드와 폭은 1-2의 사양 파일이 정한다.

층 계산은 두 단계다.
    1. 누산 : 항을 정확히 더한 뒤 A비트로 되돌린다 (CA9, arith.wrap_signed)
    2. 재양자화 : 출력 채널마다 bias, M, s로 INT8을 만든다 (CA8, CA10, arith.requantize)

docs/architecture.md에 결정 번호가 아직 없는 규칙 (README.md "층 규칙" 절) :
    - 출력 길이 = ⌊(in_len + 2 × pad − kernel) ÷ stride⌋ + 1, 패딩은 양쪽에 pad개씩 0
    - pad ≤ kernel − 1
    - GAP = 길이 축 합(누산) + 재양자화. 1 ÷ 길이는 M과 s에 넣는다
    - FC의 가중치는 [out_ch][in_ch][in_len]. 입력 길이가 1이 아니면 그 길이 전체가 한 창이다
    - argmax가 같은 점수에서 겹치면 작은 번호
"""
from dataclasses import dataclass

from arith import (
    INT8_MAX,
    INT8_MIN,
    ParameterRangeError,
    check_hw_params,
    check_requant_entry,
    requantize,
    wrap_signed,
)


# ERR_INFO 원인 번호 (docs/architecture.md 3.1절). 기준 모델은 0 ~ 2를 쓴다.
# 3(버퍼 범위)과 4(마지막 층 표시)는 디스크립터와 버퍼 배치가 정해지는 1-2 뒤의 검사다.
CAUSE_SIZE_ZERO = 0
CAUSE_OVER_MAX = 1
CAUSE_UNSUPPORTED_TYPE = 2


class ModelRejected(ValueError):
    """범위 밖 모델 (EX1 ~ EX3). 하드웨어는 RUN·START를 받아들이지 않고, 컴파일러도 거부한다."""

    def __init__(self, layer_index, cause, message):
        super().__init__(f'층 {layer_index}, 원인 {cause} : {message}')
        self.layer_index = layer_index
        self.cause = cause


# ---------------------------------------------------------------------------
# 층 설명
# ---------------------------------------------------------------------------

@dataclass
class Conv1dLayer:
    """1D 합성곱. weights[out_c][in_c][tap]. bias·multiplier·shift는 출력 채널마다 하나 (CA8)."""
    in_ch: int
    out_ch: int
    kernel: int
    stride: int
    pad: int
    weights: list
    bias: list
    multiplier: list
    shift: list
    relu: bool


@dataclass
class GapLayer:
    """전역 평균 풀링. 채널마다 길이 축을 더하고 재양자화한다. 출력 길이는 1이다."""
    channels: int
    bias: list
    multiplier: list
    shift: list
    relu: bool


@dataclass
class FcLayer:
    """완전 연결. weights[out_c][in_c][t]. 입력 [in_ch][in_len] 전체가 출력 하나의 창이다. 출력 길이는 1이다."""
    in_ch: int
    in_len: int
    out_ch: int
    weights: list
    bias: list
    multiplier: list
    shift: list
    relu: bool


@dataclass
class LayerShape:
    """층 하나의 입출력 크기와 누산 항 수. check_model이 층마다 하나씩 만든다."""
    in_ch: int
    in_len: int
    out_ch: int
    out_len: int
    terms: int


# ---------------------------------------------------------------------------
# 크기 규칙
# ---------------------------------------------------------------------------

def conv_output_length(in_len, kernel, stride, pad):
    """합성곱 출력 길이 = ⌊(in_len + 2 × pad − kernel) ÷ stride⌋ + 1.

    입력 양쪽에 0을 pad개씩 붙인 길이에서 kernel 창을 stride씩 옮긴 횟수다 (PyTorch Conv1d와 같다).
    마지막 창 뒤에 남는 입력(나눗셈의 나머지)은 쓰지 않는다.
    하드웨어에는 나눗셈기를 두지 않으므로 컴파일러가 이 값을 계산해 디스크립터에 넣는다.
    """
    padded_len = in_len + 2 * pad
    if padded_len < kernel:
        return 0
    return (padded_len - kernel) // stride + 1


def _check_int8_list(values, what):
    """값이 모두 INT8 범위 안인지 본다."""
    for value in values:
        if value < INT8_MIN or value > INT8_MAX:
            raise ParameterRangeError(f'{what} 값 {value} : INT8 범위 밖')


def _check_requant_table(layer, out_ch, hw):
    """bias, M, s 목록의 길이가 출력 채널 수와 같고 값이 범위 안인지 본다."""
    if len(layer.bias) != out_ch or len(layer.multiplier) != out_ch or len(layer.shift) != out_ch:
        raise ValueError(f'재양자화 표 길이가 출력 채널 수 {out_ch}와 다르다')
    for channel in range(out_ch):
        check_requant_entry(layer.bias[channel], layer.multiplier[channel], layer.shift[channel], hw)


def _check_weights(weights, out_ch, in_ch, length, what):
    """가중치가 [out_ch][in_ch][length] 모양이고 INT8인지 본다."""
    if len(weights) != out_ch:
        raise ValueError(f'{what} 가중치 출력 채널 수 {len(weights)} ≠ {out_ch}')
    for out_c in range(out_ch):
        if len(weights[out_c]) != in_ch:
            raise ValueError(f'{what} 가중치 [{out_c}]의 입력 채널 수 {len(weights[out_c])} ≠ {in_ch}')
        for in_c in range(in_ch):
            if len(weights[out_c][in_c]) != length:
                raise ValueError(f'{what} 가중치 [{out_c}][{in_c}]의 길이 {len(weights[out_c][in_c])} ≠ {length}')
            _check_int8_list(weights[out_c][in_c], what + ' 가중치')


# ---------------------------------------------------------------------------
# 범위 검사 (EX1 ~ EX3)
# ---------------------------------------------------------------------------

def check_conv_layer(index, layer, in_ch, in_len, hw):
    """CONV1D 층 하나를 검사하고 LayerShape를 돌려준다."""
    if layer.in_ch <= 0 or layer.out_ch <= 0 or layer.kernel <= 0 or layer.stride <= 0 or in_len <= 0:
        raise ModelRejected(index, CAUSE_SIZE_ZERO, '채널, 길이, 커널, stride 가운데 0이 있다')
    if layer.in_ch != in_ch:
        raise ValueError(f'층 {index} : in_ch {layer.in_ch}가 앞 층 출력 채널 {in_ch}와 다르다')
    if layer.pad < 0 or layer.pad > layer.kernel - 1:
        raise ModelRejected(index, CAUSE_OVER_MAX, f'pad {layer.pad} : 0 ~ kernel − 1 밖')
    out_len = conv_output_length(in_len, layer.kernel, layer.stride, layer.pad)
    if out_len <= 0:
        raise ModelRejected(index, CAUSE_SIZE_ZERO, f'출력 길이 0 (in_len {in_len} + 2 × pad < kernel {layer.kernel})')
    terms = layer.in_ch * layer.kernel
    if terms > hw.k_max:
        raise ModelRejected(index, CAUSE_OVER_MAX, f'누산 항 수 in_ch × kernel = {terms} > K_max {hw.k_max}')
    _check_weights(layer.weights, layer.out_ch, layer.in_ch, layer.kernel, f'층 {index}')
    _check_requant_table(layer, layer.out_ch, hw)
    return LayerShape(in_ch=in_ch, in_len=in_len, out_ch=layer.out_ch, out_len=out_len, terms=terms)


def check_gap_layer(index, layer, in_ch, in_len, hw):
    """GAP 층 하나를 검사하고 LayerShape를 돌려준다. 항 수는 입력 길이다."""
    if layer.channels <= 0 or in_len <= 0:
        raise ModelRejected(index, CAUSE_SIZE_ZERO, '채널이나 길이가 0이다')
    if layer.channels != in_ch:
        raise ValueError(f'층 {index} : GAP 채널 {layer.channels}가 앞 층 출력 채널 {in_ch}와 다르다')
    terms = in_len
    if terms > hw.k_max:
        raise ModelRejected(index, CAUSE_OVER_MAX, f'누산 항 수 in_len = {terms} > K_max {hw.k_max}')
    _check_requant_table(layer, layer.channels, hw)
    return LayerShape(in_ch=in_ch, in_len=in_len, out_ch=layer.channels, out_len=1, terms=terms)


def check_fc_layer(index, layer, in_ch, in_len, hw):
    """FC 층 하나를 검사하고 LayerShape를 돌려준다. 항 수는 in_ch × in_len이다."""
    if layer.in_ch <= 0 or layer.in_len <= 0 or layer.out_ch <= 0:
        raise ModelRejected(index, CAUSE_SIZE_ZERO, '채널이나 길이가 0이다')
    if layer.in_ch != in_ch or layer.in_len != in_len:
        raise ValueError(f'층 {index} : FC 입력 [{layer.in_ch}][{layer.in_len}]이 앞 층 출력 [{in_ch}][{in_len}]과 다르다')
    terms = layer.in_ch * layer.in_len
    if terms > hw.k_max:
        raise ModelRejected(index, CAUSE_OVER_MAX, f'누산 항 수 in_ch × in_len = {terms} > K_max {hw.k_max}')
    _check_weights(layer.weights, layer.out_ch, layer.in_ch, layer.in_len, f'층 {index}')
    _check_requant_table(layer, layer.out_ch, hw)
    return LayerShape(in_ch=in_ch, in_len=in_len, out_ch=layer.out_ch, out_len=1, terms=terms)


def check_model(layers, in_ch, in_len, hw):
    """모델 전체를 앞 층부터 검사하고 층마다 LayerShape를 담은 목록을 돌려준다.

    범위 밖이면 ModelRejected(EX1 ~ EX3), 표 값이 범위 밖이면 ParameterRangeError,
    층끼리 크기가 맞지 않으면 ValueError를 낸다.
    """
    check_hw_params(hw)
    if len(layers) == 0:
        raise ModelRejected(0, CAUSE_SIZE_ZERO, '층 수가 0이다')
    if in_ch <= 0 or in_len <= 0:
        raise ModelRejected(0, CAUSE_SIZE_ZERO, '입력 채널이나 길이가 0이다')
    shapes = []
    current_ch = in_ch
    current_len = in_len
    for index in range(len(layers)):
        layer = layers[index]
        if isinstance(layer, Conv1dLayer):
            shape = check_conv_layer(index, layer, current_ch, current_len, hw)
        elif isinstance(layer, GapLayer):
            shape = check_gap_layer(index, layer, current_ch, current_len, hw)
        elif isinstance(layer, FcLayer):
            shape = check_fc_layer(index, layer, current_ch, current_len, hw)
        else:
            raise ModelRejected(index, CAUSE_UNSUPPORTED_TYPE, f'지원하지 않는 층 종류 {type(layer).__name__}')
        shapes.append(shape)
        current_ch = shape.out_ch
        current_len = shape.out_len
    return shapes


def check_input(tensor, in_ch, in_len):
    """입력 텐서가 [in_ch][in_len] 모양이고 INT8인지 본다."""
    if len(tensor) != in_ch:
        raise ValueError(f'입력 채널 수 {len(tensor)} ≠ {in_ch}')
    for channel in range(in_ch):
        if len(tensor[channel]) != in_len:
            raise ValueError(f'입력 채널 {channel}의 길이 {len(tensor[channel])} ≠ {in_len}')
        _check_int8_list(tensor[channel], '입력')


# ---------------------------------------------------------------------------
# 누산 (CA9 : A비트 되돌아감)
# ---------------------------------------------------------------------------

def conv1d_accumulators(layer, tensor, hw):
    """CONV1D의 누산기 값 [out_ch][out_len]. 재양자화 전이다.

    출력 위치 out_t의 창은 입력 위치 out_t × stride − pad 부터 kernel개다.
    입력 밖(패딩) 위치의 값은 0이라 그 곱도 0이다. 그래서 더하지 않고 건너뛴다.
    """
    in_len = len(tensor[0])
    out_len = conv_output_length(in_len, layer.kernel, layer.stride, layer.pad)
    accumulators = []
    for out_c in range(layer.out_ch):
        channel_values = []
        for out_t in range(out_len):
            window_start = out_t * layer.stride - layer.pad
            exact_sum = 0
            for in_c in range(layer.in_ch):
                for tap in range(layer.kernel):
                    in_t = window_start + tap
                    if in_t < 0 or in_t >= in_len:
                        continue
                    exact_sum += tensor[in_c][in_t] * layer.weights[out_c][in_c][tap]
            channel_values.append(wrap_signed(exact_sum, hw.acc_width))
        accumulators.append(channel_values)
    return accumulators


def gap_accumulators(layer, tensor, hw):
    """GAP의 누산기 값 [channels][1]. 채널마다 길이 축 전체를 더한다."""
    in_len = len(tensor[0])
    accumulators = []
    for channel in range(layer.channels):
        exact_sum = 0
        for in_t in range(in_len):
            exact_sum += tensor[channel][in_t]
        accumulators.append([wrap_signed(exact_sum, hw.acc_width)])
    return accumulators


def fc_accumulators(layer, tensor, hw):
    """FC의 누산기 값 [out_ch][1]. 입력 [in_ch][in_len] 전체와 가중치의 곱을 더한다."""
    accumulators = []
    for out_c in range(layer.out_ch):
        exact_sum = 0
        for in_c in range(layer.in_ch):
            for in_t in range(layer.in_len):
                exact_sum += tensor[in_c][in_t] * layer.weights[out_c][in_c][in_t]
        accumulators.append([wrap_signed(exact_sum, hw.acc_width)])
    return accumulators


def layer_accumulators(layer, tensor, hw):
    """층 종류에 맞는 누산 함수를 부른다."""
    if isinstance(layer, Conv1dLayer):
        return conv1d_accumulators(layer, tensor, hw)
    if isinstance(layer, GapLayer):
        return gap_accumulators(layer, tensor, hw)
    if isinstance(layer, FcLayer):
        return fc_accumulators(layer, tensor, hw)
    raise ValueError(f'지원하지 않는 층 종류 {type(layer).__name__}')


# ---------------------------------------------------------------------------
# 재양자화와 실행
# ---------------------------------------------------------------------------

def requantize_tensor(layer, accumulators, hw):
    """누산기 텐서 [out_ch][out_len]를 출력 채널마다의 bias, M, s로 INT8 텐서로 바꾼다 (CA8)."""
    outputs = []
    for out_c in range(len(accumulators)):
        bias = layer.bias[out_c]
        multiplier = layer.multiplier[out_c]
        shift = layer.shift[out_c]
        channel_values = []
        for out_t in range(len(accumulators[out_c])):
            acc = accumulators[out_c][out_t]
            channel_values.append(requantize(acc, bias, multiplier, shift, layer.relu, hw))
        outputs.append(channel_values)
    return outputs


def run_layer_int(layer, tensor, hw):
    """층 하나를 정수로 계산한다 : 누산 → 재양자화."""
    accumulators = layer_accumulators(layer, tensor, hw)
    return requantize_tensor(layer, accumulators, hw)


def run_model_int(layers, tensor, hw):
    """모델 전체를 정수로 계산하고 층마다의 출력 텐서 목록을 돌려준다.

    먼저 check_model과 check_input으로 검사한다. 마지막 원소가 모델 출력이다.
    """
    in_ch = len(tensor)
    in_len = len(tensor[0]) if in_ch > 0 else 0
    check_model(layers, in_ch, in_len, hw)
    check_input(tensor, in_ch, in_len)
    outputs = []
    current = tensor
    for layer in layers:
        current = run_layer_int(layer, current, hw)
        outputs.append(current)
    return outputs


# ---------------------------------------------------------------------------
# 결과
# ---------------------------------------------------------------------------

def class_scores(model_output):
    """모델 출력 [classes][1]에서 클래스 점수 목록을 꺼낸다. 출력 길이가 1이 아니면 ValueError."""
    scores = []
    for channel in range(len(model_output)):
        if len(model_output[channel]) != 1:
            raise ValueError(f'마지막 층 출력 길이가 {len(model_output[channel])}이다. 클래스 점수는 길이 1일 때만 정한다')
        scores.append(model_output[channel][0])
    return scores


def argmax_first(scores):
    """가장 큰 점수의 번호. 같은 최댓값이 여럿이면 가장 작은 번호를 고른다."""
    best_index = 0
    for index in range(1, len(scores)):
        if scores[index] > scores[best_index]:
            best_index = index
    return best_index

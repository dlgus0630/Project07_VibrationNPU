#!/usr/bin/env python3
"""결정적 시험 벡터 생성 : 무작위 모델과 경계 사례를 만들고 hex 벡터 파일과 기대 결과 파일을 쓴다.

실행 (저장소 루트에서. 모든 인수가 필수이고 기본값이 없다) :
    python3 -B model/ref/gen_vectors.py --out build/ref_vectors/<이름> --seed <시드>
        --acc-width <A> --bias-width <bias 폭> --mult-width <W_M> --shift-max <s 최댓값> --k-max <K_max>
        --pe-count <N> --in-ch <입력 채널> --in-len <입력 길이>
        --conv-layers-min <합성곱 층 수 최소> --conv-layers-max <최대> --ch-max <채널 최댓값>
        --kernel-max <커널 최댓값> --strides <쉼표로 나눈 stride 목록> --classes <클래스 수>
        --random-models <무작위 모델 수>

같은 인수와 시드면 같은 파일이 나온다. --out 폴더가 이미 있고 비어 있지 않으면 쓰지 않고 멈춘다.
파일 형식은 README.md "벡터 형식" 절이다. 생성물은 build/ 아래에 두고 커밋하지 않는다.

난수 : 사례마다 random.Random("<시드>:<사례 이름>")을 쓰고, 정수는 random()에서만 뽑는다.
Python은 같은 시드에서 random()의 값이 판이 바뀌어도 같다고 보장한다 (randint 등은 보장하지 않는다).
"""
from dataclasses import dataclass
from pathlib import Path
import argparse
import math
import random
import sys

from arith import (
    HwParams,
    check_hw_params,
    fits_signed,
    fits_unsigned,
    wrap_signed,
)
from float_model import error_report, format_error_report
from layers import (
    Conv1dLayer,
    FcLayer,
    GapLayer,
    argmax_first,
    check_model,
    class_scores,
    layer_accumulators,
    run_layer_int,
    run_model_int,
)


# 벡터 파일의 층 종류 번호. 디스크립터의 층 종류 인코딩은 1-2의 사양 파일이 정한다.
TYPE_CODE_CONV1D = 0
TYPE_CODE_FC = 1
TYPE_CODE_GAP = 2

# 무작위 재양자화 배율을 고를 때, 채널의 |acc + bias| 최댓값이 닿을 출력 크기의 범위.
# 127보다 큰 값이 뽑히면 그 채널의 큰 값은 포화한다.
TARGET_PEAK_LOW = 48
TARGET_PEAK_HIGH = 160


@dataclass(frozen=True)
class GenConfig:
    """무작위 모델의 범위와 경계 사례에 쓰는 값. 모두 명령줄 인수에서 온다."""
    in_ch: int
    in_len: int
    conv_layers_min: int
    conv_layers_max: int
    ch_max: int
    kernel_max: int
    strides: tuple
    classes: int
    pe_count: int
    random_models: int


def check_config(cfg, hw):
    """생성 범위가 서로 맞지 않으면 ValueError를 낸다."""
    if cfg.in_ch < 1 or cfg.in_len < 1:
        raise ValueError('in_ch와 in_len은 1 이상이어야 한다')
    if cfg.conv_layers_min < 1 or cfg.conv_layers_max < cfg.conv_layers_min:
        raise ValueError('1 ≤ conv_layers_min ≤ conv_layers_max여야 한다')
    if cfg.ch_max < 1 or cfg.kernel_max < 1 or cfg.classes < 1 or cfg.pe_count < 1:
        raise ValueError('ch_max, kernel_max, classes, pe_count는 1 이상이어야 한다')
    if cfg.random_models < 0:
        raise ValueError('random_models는 0 이상이어야 한다')
    if len(cfg.strides) == 0:
        raise ValueError('strides가 비었다')
    for stride in cfg.strides:
        if stride < 1:
            raise ValueError(f'stride {stride} : 1 이상이어야 한다')
    if cfg.in_ch > hw.k_max or cfg.ch_max > hw.k_max:
        raise ValueError('in_ch와 ch_max는 K_max 이하여야 한다 (커널 1인 층의 항 수)')
    if cfg.in_len > hw.k_max:
        raise ValueError('in_len은 K_max 이하여야 한다 (GAP의 항 수)')
    if cfg.classes > cfg.ch_max:
        raise ValueError('classes는 ch_max 이하여야 한다')


# ---------------------------------------------------------------------------
# 난수
# ---------------------------------------------------------------------------

def case_rng(seed, case_name):
    """사례 하나의 난수 생성기. 사례 순서가 바뀌어도 같은 이름이면 같은 값이 나온다."""
    return random.Random(f'{seed}:{case_name}')


def draw_int(rng, low, high):
    """low ~ high(양 끝 포함)의 정수 하나. rng.random()만 쓴다."""
    span = high - low + 1
    index = int(rng.random() * span)
    if index >= span:
        index = span - 1
    return low + index


def draw_choice(rng, values):
    """values 가운데 하나를 고른다."""
    return values[draw_int(rng, 0, len(values) - 1)]


def random_input(rng, in_ch, in_len):
    """[in_ch][in_len] 무작위 INT8 입력."""
    tensor = []
    for channel in range(in_ch):
        channel_values = []
        for position in range(in_len):
            channel_values.append(draw_int(rng, -128, 127))
        tensor.append(channel_values)
    return tensor


def constant_input(in_ch, in_len, value):
    """모든 값이 value인 입력."""
    tensor = []
    for channel in range(in_ch):
        channel_values = []
        for position in range(in_len):
            channel_values.append(value)
        tensor.append(channel_values)
    return tensor


def alternating_input(in_ch, in_len):
    """(위치 + 채널)이 짝수면 −128, 홀수면 127인 입력."""
    tensor = []
    for channel in range(in_ch):
        channel_values = []
        for position in range(in_len):
            if (position + channel) % 2 == 0:
                channel_values.append(-128)
            else:
                channel_values.append(127)
        tensor.append(channel_values)
    return tensor


def random_weights(rng, out_ch, in_ch, length):
    """[out_ch][in_ch][length] 무작위 INT8 가중치."""
    weights = []
    for out_c in range(out_ch):
        per_input = []
        for in_c in range(in_ch):
            taps = []
            for tap in range(length):
                taps.append(draw_int(rng, -128, 127))
            per_input.append(taps)
        weights.append(per_input)
    return weights


def constant_weights(out_ch, in_ch, length, value):
    """[out_ch][in_ch][length] 모든 값이 value인 가중치."""
    weights = []
    for out_c in range(out_ch):
        per_input = []
        for in_c in range(in_ch):
            taps = []
            for tap in range(length):
                taps.append(value)
            per_input.append(taps)
        weights.append(per_input)
    return weights


# ---------------------------------------------------------------------------
# 재양자화 값 고르기 (생성기 전용. 컴파일러의 양자화 규칙은 1-2 뒤에 정한다)
# ---------------------------------------------------------------------------

def choose_multiplier_shift(real_scale, hw):
    """실수 배율 real_scale에 가까운 M ÷ 2^s를 고른다.

    M이 W_M비트에 들어가는 가장 큰 s를 쓴다 (정밀도가 가장 높다).
    s = shift_max에서도 M이 0으로 반올림되면 M = 1, s = shift_max로 둔다.
    s = 0에서도 M이 W_M비트를 넘으면 ValueError.
    """
    if real_scale <= 0.0:
        raise ValueError(f'배율 {real_scale} : 0보다 커야 한다')
    mult_limit = (1 << hw.mult_width) - 1
    for shift in range(hw.shift_max, -1, -1):
        multiplier = math.floor(real_scale * (1 << shift) + 0.5)
        if multiplier <= mult_limit:
            if multiplier == 0:
                return 1, hw.shift_max
            return multiplier, shift
    raise ValueError(f'배율 {real_scale} : s = 0에서도 M이 {hw.mult_width}비트를 넘는다')


def clamp_bias(value, hw):
    """bias를 bias 폭의 범위 안으로 자른다."""
    low = -(1 << (hw.bias_width - 1))
    high = (1 << (hw.bias_width - 1)) - 1
    if value < low:
        return low
    if value > high:
        return high
    return value


def calibrate_requant(rng, layer, out_ch, tensor, hw):
    """입력 tensor에서 나온 누산기 값을 보고 출력 채널마다 bias, M, s를 정해 layer에 넣는다.

    채널마다 :
        peak   = |acc| 최댓값
        bias   = −peak/4 ~ peak/4 사이 무작위 (bias 폭으로 자름)
        target = TARGET_PEAK_LOW ~ TARGET_PEAK_HIGH 사이 무작위
        M ÷ 2^s ≈ target ÷ max|acc + bias|
    """
    accumulators = layer_accumulators(layer, tensor, hw)
    layer.bias = []
    layer.multiplier = []
    layer.shift = []
    for out_c in range(out_ch):
        peak = 0
        for acc in accumulators[out_c]:
            if abs(acc) > peak:
                peak = abs(acc)
        bias = clamp_bias(draw_int(rng, -(peak // 4), peak // 4), hw)
        biased_peak = 0
        for acc in accumulators[out_c]:
            if abs(acc + bias) > biased_peak:
                biased_peak = abs(acc + bias)
        if biased_peak == 0:
            biased_peak = 1
        target = draw_int(rng, TARGET_PEAK_LOW, TARGET_PEAK_HIGH)
        multiplier, shift = choose_multiplier_shift(target / biased_peak, hw)
        layer.bias.append(bias)
        layer.multiplier.append(multiplier)
        layer.shift.append(shift)


def set_fixed_requant(layer, out_ch, bias_list, real_scale_list, hw):
    """출력 채널마다 bias와 실수 배율을 받아 layer에 넣는다."""
    layer.bias = []
    layer.multiplier = []
    layer.shift = []
    for out_c in range(out_ch):
        multiplier, shift = choose_multiplier_shift(real_scale_list[out_c], hw)
        layer.bias.append(bias_list[out_c])
        layer.multiplier.append(multiplier)
        layer.shift.append(shift)


# ---------------------------------------------------------------------------
# 무작위 층과 모델
# ---------------------------------------------------------------------------

def build_conv_layer(rng, cfg, hw, in_ch, in_len, out_ch, kernel, stride, pad, relu):
    """무작위 가중치의 CONV1D 층을 만든다. 재양자화 표는 비어 있다 (calibrate_requant가 채운다)."""
    return Conv1dLayer(
        in_ch=in_ch,
        out_ch=out_ch,
        kernel=kernel,
        stride=stride,
        pad=pad,
        weights=random_weights(rng, out_ch, in_ch, kernel),
        bias=[],
        multiplier=[],
        shift=[],
        relu=relu,
    )


def random_conv_layer(rng, cfg, hw, in_ch, in_len, out_ch):
    """크기도 무작위인 CONV1D 층. out_ch가 None이면 1 ~ ch_max에서 뽑는다.

    kernel ≤ min(kernel_max, ⌊K_max ÷ in_ch⌋), pad는 출력 길이가 1 이상이 되는 값부터 kernel − 1까지.
    """
    if out_ch is None:
        out_ch = draw_int(rng, 1, cfg.ch_max)
    kernel_limit = min(cfg.kernel_max, hw.k_max // in_ch)
    kernel = draw_int(rng, 1, kernel_limit)
    pad_min = 0
    if kernel > in_len:
        pad_min = (kernel - in_len + 1) // 2
    pad = draw_int(rng, pad_min, kernel - 1)
    stride = draw_choice(rng, cfg.strides)
    relu = draw_int(rng, 0, 3) != 0
    return build_conv_layer(rng, cfg, hw, in_ch, in_len, out_ch, kernel, stride, pad, relu)


def append_head(rng, cfg, hw, layers, current):
    """합성곱 층 뒤에 머리를 붙인다 : 네 번에 세 번은 GAP → FC, 한 번은 FC 바로 (항 수가 K_max 안일 때).

    current는 마지막 층의 정수 출력이다. 붙인 층마다 재양자화 표를 정한다.
    """
    channels = len(current)
    length = len(current[0])
    fc_only = draw_int(rng, 0, 3) == 0 and channels * length <= hw.k_max
    if not fc_only:
        if length > hw.k_max:
            raise ValueError(f'GAP 입력 길이 {length} > K_max {hw.k_max} : --in-len을 줄인다')
        gap = GapLayer(channels=channels, bias=[], multiplier=[], shift=[], relu=False)
        calibrate_requant(rng, gap, channels, current, hw)
        current = run_layer_int(gap, current, hw)
        layers.append(gap)
        length = 1
    fc = FcLayer(
        in_ch=channels,
        in_len=length,
        out_ch=cfg.classes,
        weights=random_weights(rng, cfg.classes, channels, length),
        bias=[],
        multiplier=[],
        shift=[],
        relu=False,
    )
    calibrate_requant(rng, fc, cfg.classes, current, hw)
    layers.append(fc)


def random_model(rng, cfg, hw):
    """무작위 모델 하나와 그 입력 : 합성곱 conv_layers_min ~ max층 → 머리(append_head)."""
    tensor = random_input(rng, cfg.in_ch, cfg.in_len)
    layers = []
    current = tensor
    conv_count = draw_int(rng, cfg.conv_layers_min, cfg.conv_layers_max)
    for index in range(conv_count):
        layer = random_conv_layer(rng, cfg, hw, len(current), len(current[0]), None)
        calibrate_requant(rng, layer, layer.out_ch, current, hw)
        current = run_layer_int(layer, current, hw)
        layers.append(layer)
    append_head(rng, cfg, hw, layers, current)
    return layers, tensor


# ---------------------------------------------------------------------------
# 경계 사례
# ---------------------------------------------------------------------------

def edge_bias_saturation(rng, cfg, hw):
    """포화가 일어나는 bias : 커널 1 합성곱의 짝수 채널 bias를 최댓값, 홀수 채널을 최솟값으로 둔다.

    배율은 1(M ÷ 2^s = 1), ReLU 없음. bias 폭이 |acc| + 128보다 넉넉하면 짝수 채널은 127, 홀수 채널은 −128로 포화한다.
    """
    tensor = random_input(rng, cfg.in_ch, cfg.in_len)
    out_ch = min(cfg.ch_max, 4)
    layer = build_conv_layer(rng, cfg, hw, cfg.in_ch, cfg.in_len, out_ch, 1, 1, 0, False)
    bias_list = []
    scale_list = []
    for out_c in range(out_ch):
        if out_c % 2 == 0:
            bias_list.append((1 << (hw.bias_width - 1)) - 1)
        else:
            bias_list.append(-(1 << (hw.bias_width - 1)))
        scale_list.append(1.0)
    set_fixed_requant(layer, out_ch, bias_list, scale_list, hw)
    layers = [layer]
    current = run_layer_int(layer, tensor, hw)
    append_head(rng, cfg, hw, layers, current)
    notes = [
        '포화가 일어나는 bias : 층 0은 커널 1, 짝수 채널 bias = bias 최댓값, 홀수 채널 bias = bias 최솟값, 배율 1, ReLU 없음',
        f'층 0 출력의 127 개수 {count_value(current, 127)}, −128 개수 {count_value(current, -128)}',
    ]
    return layers, tensor, notes


def edge_acc_extreme(rng, cfg, hw):
    """누산 항 수가 큰 경계 모델 (TC-E9 꼴) : 모든 입력과 가중치가 −128인 누산.

    층 0 : in_ch → ch_max, 커널 1, 가중치 127, 배율 1. 입력이 모두 −128이라 출력이 모두 −128로 포화한다.
    층 1 : ch_max → 2, 커널 tap_count = min(kernel_max, ⌊K_max ÷ ch_max⌋), pad 0.
           채널 0 가중치 −128(누산 = +항 수 × 2^14), 채널 1 가중치 127(누산 = −항 수 × 16,256).
           배율은 되돌아감이 없을 때 출력이 ±100이 되게 정확한 합에서 정한다.
    입력 길이 = tap_count라 층 1의 출력 길이는 1이다.
    """
    wide_ch = cfg.ch_max
    tap_count = min(cfg.kernel_max, hw.k_max // wide_ch)
    tensor = constant_input(cfg.in_ch, tap_count, -128)

    first = Conv1dLayer(
        in_ch=cfg.in_ch, out_ch=wide_ch, kernel=1, stride=1, pad=0,
        weights=constant_weights(wide_ch, cfg.in_ch, 1, 127),
        bias=[], multiplier=[], shift=[], relu=False,
    )
    first_bias = []
    first_scale = []
    for out_c in range(wide_ch):
        first_bias.append(0)
        first_scale.append(1.0)
    set_fixed_requant(first, wide_ch, first_bias, first_scale, hw)

    second_out = min(2, cfg.ch_max)
    second_weights = []
    second_weights.append(constant_weights(1, wide_ch, tap_count, -128)[0])
    if second_out == 2:
        second_weights.append(constant_weights(1, wide_ch, tap_count, 127)[0])
    terms = wide_ch * tap_count
    exact_positive = terms * 16384
    exact_negative = terms * -16256
    second_bias = []
    second_scale = []
    second_bias.append(0)
    second_scale.append(100.0 / exact_positive)
    if second_out == 2:
        second_bias.append(0)
        second_scale.append(100.0 / abs(exact_negative))
    second = Conv1dLayer(
        in_ch=wide_ch, out_ch=second_out, kernel=tap_count, stride=1, pad=0,
        weights=second_weights, bias=[], multiplier=[], shift=[], relu=False,
    )
    set_fixed_requant(second, second_out, second_bias, second_scale, hw)

    layers = [first, second]
    current = run_layer_int(first, tensor, hw)
    current = run_layer_int(second, current, hw)
    append_head(rng, cfg, hw, layers, current)

    wrapped_positive = wrap_signed(exact_positive, hw.acc_width) != exact_positive
    notes = [
        f'누산 항 수 경계 : 층 1의 항 수 = ch_max × tap_count = {wide_ch} × {tap_count} = {terms} (K_max {hw.k_max})',
        f'층 1 채널 0의 정확한 합 {exact_positive}, A = {hw.acc_width}비트 되돌아감 {"있음" if wrapped_positive else "없음"}',
    ]
    if second_out == 2:
        wrapped_negative = wrap_signed(exact_negative, hw.acc_width) != exact_negative
        notes.append(f'층 1 채널 1의 정확한 합 {exact_negative}, 되돌아감 {"있음" if wrapped_negative else "없음"}')
    return layers, tensor, notes


def length_edge_cases(cfg, hw):
    """패딩이 걸리는 길이 경계의 (이름, stride, kernel, pad, in_len) 목록.

    stride마다 :
        min   : in_len = 1, pad = kernel − 1. 모든 창이 입력 하나와 패딩 kernel − 1개를 덮는다
        exact : pad = ⌊(kernel − 1) ÷ 2⌋, (in_len + 2 × pad − kernel)이 stride로 나누어떨어지는 in_len
        drop  : exact의 in_len + stride − 1. 출력 길이는 exact와 같고, 패딩을 붙인 열의 끝 stride − 1자리를 쓰지 않는다
                (패딩이 있으면 그 자리가 오른쪽 패딩일 수 있다. stride > 1만)
    """
    kernel = min(cfg.kernel_max, hw.k_max // cfg.in_ch)
    cases = []
    for stride in cfg.strides:
        cases.append((f'edge_len_s{stride}_min', stride, kernel, kernel - 1, 1))
        pad = (kernel - 1) // 2
        remainder = (cfg.in_len + 2 * pad - kernel) % stride
        exact_len = cfg.in_len - remainder
        if exact_len < 1 or exact_len + 2 * pad < kernel:
            exact_len += stride
        cases.append((f'edge_len_s{stride}_exact', stride, kernel, pad, exact_len))
        if stride > 1:
            cases.append((f'edge_len_s{stride}_drop', stride, kernel, pad, exact_len + stride - 1))
    return cases


def edge_length(rng, cfg, hw, stride, kernel, pad, in_len):
    """길이 경계 사례 하나 : 주어진 기하의 합성곱 한 층 → 머리."""
    tensor = random_input(rng, cfg.in_ch, in_len)
    out_ch = draw_int(rng, 1, cfg.ch_max)
    relu = draw_int(rng, 0, 1) == 1
    layer = build_conv_layer(rng, cfg, hw, cfg.in_ch, in_len, out_ch, kernel, stride, pad, relu)
    calibrate_requant(rng, layer, out_ch, tensor, hw)
    layers = [layer]
    current = run_layer_int(layer, tensor, hw)
    append_head(rng, cfg, hw, layers, current)
    notes = [f'길이 경계 : in_len {in_len}, kernel {kernel}, stride {stride}, pad {pad}, 출력 길이 {len(current[0])}']
    return layers, tensor, notes


def channels_not_divisible(pe_count, ch_max):
    """PE 수 N이 나누지 못하는 채널 수를 N − 1, N + 1, 2N − 1, 2N + 1 순서로 최대 세 개 고른다."""
    candidates = [pe_count - 1, pe_count + 1, 2 * pe_count - 1, 2 * pe_count + 1]
    chosen = []
    for count in candidates:
        if count < 1 or count > ch_max:
            continue
        if count % pe_count == 0:
            continue
        if count in chosen:
            continue
        chosen.append(count)
    return chosen[:3]


def edge_pe_remainder(rng, cfg, hw):
    """출력 채널 수를 N이 나누지 못하는 합성곱 층들 → 머리. 그런 채널 수가 없으면 None (N = 1 등)."""
    channel_counts = channels_not_divisible(cfg.pe_count, cfg.ch_max)
    if len(channel_counts) == 0:
        return None
    tensor = random_input(rng, cfg.in_ch, cfg.in_len)
    layers = []
    current = tensor
    for out_ch in channel_counts:
        layer = random_conv_layer(rng, cfg, hw, len(current), len(current[0]), out_ch)
        calibrate_requant(rng, layer, out_ch, current, hw)
        current = run_layer_int(layer, current, hw)
        layers.append(layer)
    append_head(rng, cfg, hw, layers, current)
    notes = [f'PE 수 {cfg.pe_count}가 나누지 못하는 출력 채널 수 : {channel_counts}']
    return layers, tensor, notes


def count_value(tensor, value):
    """텐서 안에서 value와 같은 원소 수."""
    count = 0
    for channel_values in tensor:
        for item in channel_values:
            if item == value:
                count += 1
    return count


# ---------------------------------------------------------------------------
# 파일 쓰기
# ---------------------------------------------------------------------------

def hex_digits(width):
    """width비트를 담는 16진 자리 수."""
    return (width + 3) // 4


def signed_hex(value, width):
    """부호 있는 값을 width비트 2의 보수 16진 문자열로. 범위 밖이면 ValueError."""
    if not fits_signed(value, width):
        raise ValueError(f'{value} : {width}비트 부호 있는 범위 밖')
    return format(value & ((1 << width) - 1), f'0{hex_digits(width)}x')


def unsigned_hex(value, width):
    """부호 없는 값을 width비트 16진 문자열로. 범위 밖이면 ValueError."""
    if not fits_unsigned(value, width):
        raise ValueError(f'{value} : {width}비트 부호 없는 범위 밖')
    return format(value, f'0{hex_digits(width)}x')


def shift_width(hw):
    """shift.hex의 비트 폭 : shift_max를 담는 최소 폭 (최소 1)."""
    return max(1, hw.shift_max.bit_length())


def write_lines(path, lines):
    """줄 목록을 파일 하나로 쓴다 (줄 끝 LF)."""
    with open(path, 'w', encoding='ascii', newline='\n') as handle:
        for line in lines:
            handle.write(line + '\n')


def tensor_hex_lines(tensor, comment):
    """텐서 [c][t]를 위치 우선 순서(t 바깥, c 안쪽)로 INT8 16진 줄 목록으로."""
    lines = [f'// {comment}']
    length = len(tensor[0])
    for position in range(length):
        for channel in range(len(tensor)):
            lines.append(signed_hex(tensor[channel][position], 8))
    return lines


def layer_fields(layer, shape):
    """layers.hex의 층 하나 필드 : (종류, kernel 칸, stride 칸, pad 칸)."""
    if isinstance(layer, Conv1dLayer):
        return TYPE_CODE_CONV1D, layer.kernel, layer.stride, layer.pad
    if isinstance(layer, FcLayer):
        return TYPE_CODE_FC, shape.in_len, 1, 0
    return TYPE_CODE_GAP, shape.in_len, 1, 0


def weight_lines(layer):
    """가중치를 out_c → in_c → tap 순서로 INT8 16진 줄 목록으로. GAP은 빈 목록."""
    lines = []
    if isinstance(layer, GapLayer):
        return lines
    for out_c in range(len(layer.weights)):
        for in_c in range(len(layer.weights[out_c])):
            for tap in range(len(layer.weights[out_c][in_c])):
                lines.append(signed_hex(layer.weights[out_c][in_c][tap], 8))
    return lines


def write_case(out_dir, case_name, seed, layers, tensor, hw, notes):
    """사례 하나의 폴더와 파일을 쓴다. 기대 결과는 기준 모델(run_model_int)이 낸다."""
    case_dir = out_dir / case_name
    case_dir.mkdir(parents=True)
    in_ch = len(tensor)
    in_len = len(tensor[0])
    shapes = check_model(layers, in_ch, in_len, hw)
    outputs = run_model_int(layers, tensor, hw)
    scores = class_scores(outputs[-1])
    argmax = argmax_first(scores)

    write_lines(case_dir / 'hw_params.hex', [
        '// acc_width, bias_width, mult_width, shift_max, k_max (32-bit each)',
        unsigned_hex(hw.acc_width, 32) + ' // acc_width',
        unsigned_hex(hw.bias_width, 32) + ' // bias_width',
        unsigned_hex(hw.mult_width, 32) + ' // mult_width',
        unsigned_hex(hw.shift_max, 32) + ' // shift_max',
        unsigned_hex(hw.k_max, 32) + ' // k_max',
    ])

    layer_lines = ['// layer count, then 11 words per layer (32-bit each)']
    layer_lines.append(unsigned_hex(len(layers), 32) + ' // layer count')
    weight_file_lines = ['// INT8 weights : layer, out_ch, in_ch, tap (FC : position)']
    bias_file_lines = [f'// bias ({hw.bias_width}-bit two\'s complement) : layer, out_ch']
    mult_file_lines = [f'// M ({hw.mult_width}-bit unsigned) : layer, out_ch']
    shift_file_lines = [f'// s ({shift_width(hw)}-bit unsigned) : layer, out_ch']
    weight_offset = 0
    requant_offset = 0
    for index in range(len(layers)):
        layer = layers[index]
        shape = shapes[index]
        type_code, kernel_field, stride_field, pad_field = layer_fields(layer, shape)
        relu_field = 1 if layer.relu else 0
        layer_lines.append(unsigned_hex(type_code, 32) + f' // layer {index} type')
        layer_lines.append(unsigned_hex(shape.in_ch, 32) + f' // layer {index} in_ch')
        layer_lines.append(unsigned_hex(shape.out_ch, 32) + f' // layer {index} out_ch')
        layer_lines.append(unsigned_hex(shape.in_len, 32) + f' // layer {index} in_len')
        layer_lines.append(unsigned_hex(shape.out_len, 32) + f' // layer {index} out_len')
        layer_lines.append(unsigned_hex(kernel_field, 32) + f' // layer {index} kernel')
        layer_lines.append(unsigned_hex(stride_field, 32) + f' // layer {index} stride')
        layer_lines.append(unsigned_hex(pad_field, 32) + f' // layer {index} pad')
        layer_lines.append(unsigned_hex(relu_field, 32) + f' // layer {index} relu')
        layer_lines.append(unsigned_hex(weight_offset, 32) + f' // layer {index} weight offset')
        layer_lines.append(unsigned_hex(requant_offset, 32) + f' // layer {index} requant offset')
        this_weights = weight_lines(layer)
        weight_file_lines.extend(this_weights)
        weight_offset += len(this_weights)
        for out_c in range(shape.out_ch):
            bias_file_lines.append(signed_hex(layer.bias[out_c], hw.bias_width))
            mult_file_lines.append(unsigned_hex(layer.multiplier[out_c], hw.mult_width))
            shift_file_lines.append(unsigned_hex(layer.shift[out_c], shift_width(hw)))
        requant_offset += shape.out_ch

    write_lines(case_dir / 'layers.hex', layer_lines)
    write_lines(case_dir / 'weights.hex', weight_file_lines)
    write_lines(case_dir / 'bias.hex', bias_file_lines)
    write_lines(case_dir / 'mult.hex', mult_file_lines)
    write_lines(case_dir / 'shift.hex', shift_file_lines)
    write_lines(case_dir / 'input.hex', tensor_hex_lines(tensor, f'input INT8 [{in_len}][{in_ch}] : position, channel'))
    for index in range(len(outputs)):
        shape = shapes[index]
        comment = f'layer {index} output INT8 [{shape.out_len}][{shape.out_ch}] : position, channel'
        write_lines(case_dir / f'layer{index}_out.hex', tensor_hex_lines(outputs[index], comment))
    score_lines = ['// class scores INT8 : class']
    for score in scores:
        score_lines.append(signed_hex(score, 8))
    write_lines(case_dir / 'scores.hex', score_lines)
    write_lines(case_dir / 'argmax.hex', ['// argmax (lowest index on tie)', unsigned_hex(argmax, 32)])

    summary = [
        f'사례 : {case_name}',
        f'시드 : {seed}',
        f'하드웨어 parameter : A {hw.acc_width}, bias 폭 {hw.bias_width}, W_M {hw.mult_width}, '
        f's 최댓값 {hw.shift_max}, K_max {hw.k_max}',
        f'입력 : in_ch {in_ch}, in_len {in_len}',
    ]
    for index in range(len(layers)):
        layer = layers[index]
        shape = shapes[index]
        type_name = type(layer).__name__
        line = (f'층 {index} : {type_name} in_ch {shape.in_ch} out_ch {shape.out_ch} in_len {shape.in_len} '
                f'out_len {shape.out_len} 항 수 {shape.terms} relu {1 if layer.relu else 0}')
        if isinstance(layer, Conv1dLayer):
            line += f' kernel {layer.kernel} stride {layer.stride} pad {layer.pad}'
        summary.append(line)
    summary.append(f'점수 : {scores}')
    summary.append(f'argmax : {argmax}')
    for note in notes:
        summary.append(note)
    with open(case_dir / 'case.txt', 'w', encoding='utf-8', newline='\n') as handle:
        handle.write('\n'.join(summary) + '\n')
    with open(case_dir / 'float_error.txt', 'w', encoding='utf-8', newline='\n') as handle:
        handle.write(format_error_report(error_report(layers, tensor, hw)))


# ---------------------------------------------------------------------------
# 전체 생성
# ---------------------------------------------------------------------------

def generate_all(out_dir, seed, cfg, hw):
    """경계 사례와 무작위 모델을 모두 쓰고 사례 이름 목록을 돌려준다. cases.txt도 쓴다."""
    check_hw_params(hw)
    check_config(cfg, hw)
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    names = []
    skipped = []

    base_layers, base_tensor = random_model(case_rng(seed, 'edge_base'), cfg, hw)
    write_case(out_dir, 'edge_input_min', seed, base_layers,
               constant_input(cfg.in_ch, cfg.in_len, -128), hw, ['입력이 모두 −128'])
    names.append('edge_input_min')
    write_case(out_dir, 'edge_input_max', seed, base_layers,
               constant_input(cfg.in_ch, cfg.in_len, 127), hw, ['입력이 모두 127'])
    names.append('edge_input_max')
    write_case(out_dir, 'edge_input_alternating', seed, base_layers,
               alternating_input(cfg.in_ch, cfg.in_len), hw, ['입력 교대 : (위치 + 채널) 짝수면 −128, 홀수면 127'])
    names.append('edge_input_alternating')

    layers, tensor, notes = edge_bias_saturation(case_rng(seed, 'edge_bias_saturation'), cfg, hw)
    write_case(out_dir, 'edge_bias_saturation', seed, layers, tensor, hw, notes)
    names.append('edge_bias_saturation')

    layers, tensor, notes = edge_acc_extreme(case_rng(seed, 'edge_acc_extreme'), cfg, hw)
    write_case(out_dir, 'edge_acc_extreme', seed, layers, tensor, hw, notes)
    names.append('edge_acc_extreme')

    for name, stride, kernel, pad, in_len in length_edge_cases(cfg, hw):
        layers, tensor, notes = edge_length(case_rng(seed, name), cfg, hw, stride, kernel, pad, in_len)
        write_case(out_dir, name, seed, layers, tensor, hw, notes)
        names.append(name)

    remainder = edge_pe_remainder(case_rng(seed, 'edge_pe_remainder'), cfg, hw)
    if remainder is None:
        skipped.append(f'edge_pe_remainder : PE 수 {cfg.pe_count}가 나누지 못하는 채널 수가 1 ~ {cfg.ch_max}에 없다')
    else:
        layers, tensor, notes = remainder
        write_case(out_dir, 'edge_pe_remainder', seed, layers, tensor, hw, notes)
        names.append('edge_pe_remainder')

    for index in range(cfg.random_models):
        name = f'random_{index:03d}'
        layers, tensor = random_model(case_rng(seed, name), cfg, hw)
        write_case(out_dir, name, seed, layers, tensor, hw, ['무작위 모델'])
        names.append(name)

    write_lines(out_dir / 'cases.txt', names)
    with open(out_dir / 'skipped.txt', 'w', encoding='utf-8', newline='\n') as handle:
        for line in skipped:
            handle.write(line + '\n')
    return names


def parse_strides(text):
    """'1,2,4' 꼴을 정수 tuple로. 같은 값은 한 번만 남긴다."""
    strides = []
    for piece in text.split(','):
        value = int(piece.strip())
        if value not in strides:
            strides.append(value)
    return tuple(strides)


def main():
    parser = argparse.ArgumentParser(description='기준 모델 시험 벡터 생성 (모든 인수 필수)')
    parser.add_argument('--out', required=True, help='출력 폴더 (없거나 비어 있어야 한다)')
    parser.add_argument('--seed', required=True, type=int)
    parser.add_argument('--acc-width', required=True, type=int, help='누산기 폭 A')
    parser.add_argument('--bias-width', required=True, type=int, help='bias 폭 (≤ A)')
    parser.add_argument('--mult-width', required=True, type=int, help='배율 M의 폭 W_M')
    parser.add_argument('--shift-max', required=True, type=int, help='시프트 s의 최댓값')
    parser.add_argument('--k-max', required=True, type=int, help='누산 항 수 최댓값 K_max')
    parser.add_argument('--pe-count', required=True, type=int, help='PE 수 N (나누지 못하는 채널 수 사례에 쓴다)')
    parser.add_argument('--in-ch', required=True, type=int)
    parser.add_argument('--in-len', required=True, type=int)
    parser.add_argument('--conv-layers-min', required=True, type=int)
    parser.add_argument('--conv-layers-max', required=True, type=int)
    parser.add_argument('--ch-max', required=True, type=int)
    parser.add_argument('--kernel-max', required=True, type=int)
    parser.add_argument('--strides', required=True, help='쉼표로 나눈 stride 목록')
    parser.add_argument('--classes', required=True, type=int)
    parser.add_argument('--random-models', required=True, type=int)
    args = parser.parse_args()

    out_dir = Path(args.out)
    if out_dir.exists() and any(out_dir.iterdir()):
        print(f'멈춤 : {out_dir}가 비어 있지 않다. 다른 폴더를 주거나 비운 뒤 다시 부른다', file=sys.stderr)
        return 2
    hw = HwParams(
        acc_width=args.acc_width,
        bias_width=args.bias_width,
        mult_width=args.mult_width,
        shift_max=args.shift_max,
        k_max=args.k_max,
    )
    # 인수 검사와 생성에서 나는 ValueError는 역추적 대신 까닭 한 줄과 종료 코드 2로 끝낸다.
    # 생성 도중 멈추면(예 : W_M이 작아 s = 0에서도 배율을 담지 못함) 그때까지 쓴 사례가 폴더에 남는다.
    try:
        cfg = GenConfig(
            in_ch=args.in_ch,
            in_len=args.in_len,
            conv_layers_min=args.conv_layers_min,
            conv_layers_max=args.conv_layers_max,
            ch_max=args.ch_max,
            kernel_max=args.kernel_max,
            strides=parse_strides(args.strides),
            classes=args.classes,
            pe_count=args.pe_count,
            random_models=args.random_models,
        )
        names = generate_all(out_dir, args.seed, cfg, hw)
    except ValueError as error:
        print(f'멈춤 : {error}', file=sys.stderr)
        if out_dir.exists() and any(out_dir.iterdir()):
            print(f'{out_dir}에 일부 사례만 남았다. 폴더를 지운 뒤 인수를 고쳐 다시 부른다', file=sys.stderr)
        return 2
    with open(out_dir / 'generator.txt', 'w', encoding='utf-8', newline='\n') as handle:
        handle.write('python3 -B model/ref/gen_vectors.py ' + ' '.join(sys.argv[1:]) + '\n')
    print(f'사례 {len(names)}개를 {out_dir}에 썼다')
    skipped_text = (out_dir / 'skipped.txt').read_text(encoding='utf-8')
    if skipped_text:
        print('건너뛴 사례 :')
        print(skipped_text, end='')
    return 0


if __name__ == '__main__':
    sys.exit(main())

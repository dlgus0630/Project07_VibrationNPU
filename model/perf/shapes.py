"""성능 모델이 쓰는 층 크기 : 층 종류, 입출력 크기, 커널·stride·패딩, 누산 항 수.

성능 모델은 가중치 값이 필요 없으므로 층마다 크기만 담은 LayerSpec을 쓴다.
LayerSpec은 두 곳에서 만든다.
    - 기준 모델(model/ref)의 층 객체(Conv1dLayer, GapLayer, FcLayer) : specs_from_ref_layers
    - 모델 JSON 파일의 층 목록 : model_json.py

출력 길이 규칙(CA13)은 기준 모델의 conv_output_length를 그대로 불러 쓴다.
누산 항 수는 기준 모델 check_model의 LayerShape.terms와 같은 정의다.
    CONV1D in_ch × kernel, FC in_ch × in_len (CA15), GAP in_len (CA14)
"""
from dataclasses import dataclass
from pathlib import Path
import sys


# 기준 모델 폴더를 모듈 경로에 넣는다. model/ref는 읽기만 한다.
REF_DIR = Path(__file__).resolve().parent.parent / 'ref'
if str(REF_DIR) not in sys.path:
    sys.path.append(str(REF_DIR))

from layers import Conv1dLayer, FcLayer, GapLayer, conv_output_length  # noqa: E402


KIND_CONV1D = 'conv1d'
KIND_FC = 'fc'
KIND_GAP = 'gap'


@dataclass(frozen=True)
class LayerSpec:
    """층 하나의 크기.

    kind    : 'conv1d', 'fc', 'gap'
    kernel  : CONV1D는 커널, FC와 GAP은 in_len (창이 입력 길이 전체다)
    stride  : CONV1D는 stride, FC와 GAP은 1
    pad     : CONV1D는 pad, FC와 GAP은 0
    terms   : 출력 하나의 누산 항 수
    """
    kind: str
    in_ch: int
    in_len: int
    out_ch: int
    out_len: int
    kernel: int
    stride: int
    pad: int
    terms: int


def conv1d_spec(in_ch, in_len, out_ch, kernel, stride, pad):
    """CONV1D 층의 LayerSpec. 출력 길이는 CA13 식(기준 모델 conv_output_length)이다."""
    if in_ch <= 0 or in_len <= 0 or out_ch <= 0 or kernel <= 0 or stride <= 0:
        raise ValueError(f'CONV1D 크기에 0 이하가 있다 : in_ch {in_ch}, in_len {in_len}, out_ch {out_ch}, kernel {kernel}, stride {stride}')
    if pad < 0 or pad > kernel - 1:
        raise ValueError(f'CONV1D pad {pad} : 0 ~ kernel − 1 밖 (CA13)')
    out_len = conv_output_length(in_len, kernel, stride, pad)
    if out_len <= 0:
        raise ValueError(f'CONV1D 출력 길이 0 : in_len {in_len} + 2 × pad {pad} < kernel {kernel}')
    return LayerSpec(
        kind=KIND_CONV1D, in_ch=in_ch, in_len=in_len, out_ch=out_ch, out_len=out_len,
        kernel=kernel, stride=stride, pad=pad, terms=in_ch * kernel,
    )


def fc_spec(in_ch, in_len, out_ch):
    """FC 층의 LayerSpec. 입력 [in_ch][in_len] 전체가 출력 하나의 창이고 출력 길이는 1이다 (CA15)."""
    if in_ch <= 0 or in_len <= 0 or out_ch <= 0:
        raise ValueError(f'FC 크기에 0 이하가 있다 : in_ch {in_ch}, in_len {in_len}, out_ch {out_ch}')
    return LayerSpec(
        kind=KIND_FC, in_ch=in_ch, in_len=in_len, out_ch=out_ch, out_len=1,
        kernel=in_len, stride=1, pad=0, terms=in_ch * in_len,
    )


def gap_spec(channels, in_len):
    """GAP 층의 LayerSpec. 채널마다 길이 축을 더하므로 누산 항 수는 in_len이고 출력 길이는 1이다 (CA14)."""
    if channels <= 0 or in_len <= 0:
        raise ValueError(f'GAP 크기에 0 이하가 있다 : channels {channels}, in_len {in_len}')
    return LayerSpec(
        kind=KIND_GAP, in_ch=channels, in_len=in_len, out_ch=channels, out_len=1,
        kernel=in_len, stride=1, pad=0, terms=in_len,
    )


def specs_from_ref_layers(layers, in_ch, in_len):
    """기준 모델의 층 객체 목록을 앞 층부터 따라가며 LayerSpec 목록으로 바꾼다.

    가중치와 재양자화 표는 보지 않는다(그 검사는 기준 모델 check_model이 한다).
    앞 층 출력과 다음 층 입력의 크기가 다르면 ValueError를 낸다.
    """
    specs = []
    current_ch = in_ch
    current_len = in_len
    for index in range(len(layers)):
        layer = layers[index]
        if isinstance(layer, Conv1dLayer):
            if layer.in_ch != current_ch:
                raise ValueError(f'층 {index} : CONV1D in_ch {layer.in_ch} ≠ 앞 층 출력 채널 {current_ch}')
            spec = conv1d_spec(current_ch, current_len, layer.out_ch, layer.kernel, layer.stride, layer.pad)
        elif isinstance(layer, GapLayer):
            if layer.channels != current_ch:
                raise ValueError(f'층 {index} : GAP 채널 {layer.channels} ≠ 앞 층 출력 채널 {current_ch}')
            spec = gap_spec(current_ch, current_len)
        elif isinstance(layer, FcLayer):
            if layer.in_ch != current_ch or layer.in_len != current_len:
                raise ValueError(f'층 {index} : FC 입력 [{layer.in_ch}][{layer.in_len}] ≠ 앞 층 출력 [{current_ch}][{current_len}]')
            spec = fc_spec(current_ch, current_len, layer.out_ch)
        else:
            raise ValueError(f'층 {index} : 지원하지 않는 층 종류 {type(layer).__name__}')
        specs.append(spec)
        current_ch = spec.out_ch
        current_len = spec.out_len
    return specs


def valid_window_positions(spec):
    """입력 채널 하나에서 (출력 위치, 탭) 쌍 가운데 읽는 위치가 입력 안인 쌍의 수.

    패딩 위치(입력 밖)는 버퍼를 읽지 않고 0을 고르므로(CA13) 활성화 읽기에서 뺀다.
    CONV1D는 출력 위치 t의 창이 입력 위치 t × stride − pad부터 kernel개다.
    FC와 GAP은 창이 입력 전체라 in_len이다.
    """
    if spec.kind != KIND_CONV1D:
        return spec.in_len
    count = 0
    for out_t in range(spec.out_len):
        window_start = out_t * spec.stride - spec.pad
        for tap in range(spec.kernel):
            in_t = window_start + tap
            if 0 <= in_t < spec.in_len:
                count += 1
    return count


def describe_shape(spec):
    """표에 넣을 크기 설명. 예 : '3×64 → 8×64, k5 s1 p2'."""
    text = f'{spec.in_ch}×{spec.in_len} → {spec.out_ch}×{spec.out_len}'
    if spec.kind == KIND_CONV1D:
        text += f', k{spec.kernel} s{spec.stride} p{spec.pad}'
    return text

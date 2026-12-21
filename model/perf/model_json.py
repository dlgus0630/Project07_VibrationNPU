"""모델 JSON 파일 읽기 : 모델 이름, 입력 크기, 지연 식 입력, 층 목록 → LayerSpec 목록.

형식은 README.md 3절이다. 모든 키가 필수이고 모르는 키가 있으면 거부한다.
층의 입력 크기는 앞 층 출력에서 따라간다(기준 모델 check_model과 같은 방법).
"""
from dataclasses import dataclass
import json
import re

from latency import LatencyInputs, check_latency_inputs
from shapes import conv1d_spec, fc_spec, gap_spec


MODEL_KEYS = ('name', 'input', 'latency', 'layers')
INPUT_KEYS = ('channels', 'length')
LATENCY_KEYS = ('sample_rate_hz', 'hop_samples', 'fault_fraction', 'decisions_to_trip')
CONV1D_KEYS = ('type', 'out_ch', 'kernel', 'stride', 'pad')
FC_KEYS = ('type', 'out_ch')
GAP_KEYS = ('type',)

# 모델 이름은 표와 CSV에 그대로 들어가므로 영문자, 숫자, _ . - 만 쓴다.
NAME_PATTERN = re.compile(r'^[A-Za-z0-9_.\-]+$')


@dataclass(frozen=True)
class ModelDescription:
    """모델 JSON 하나의 내용. window_samples(N_s)는 입력 길이다."""
    name: str
    in_ch: int
    in_len: int
    specs: tuple
    latency: LatencyInputs


def _check_keys(data, keys, where):
    """dict에 keys가 모두 있고 다른 키가 없는지 본다."""
    if not isinstance(data, dict):
        raise ValueError(f'{where} : 객체여야 한다')
    for key in keys:
        if key not in data:
            raise ValueError(f'{where} : {key}가 없다. 모든 키가 필수다')
    for key in data:
        if key not in keys:
            raise ValueError(f'{where} : 모르는 키 {key}')


def _int_value(data, key, where):
    """정수 값을 꺼낸다. bool과 실수는 거부한다."""
    value = data[key]
    if isinstance(value, bool) or not isinstance(value, int):
        raise ValueError(f'{where} {key} {value!r} : 정수여야 한다')
    return value


def _layer_spec_from_dict(index, layer, current_ch, current_len):
    """층 dict 하나를 앞 층 출력 크기에 이어 LayerSpec으로 만든다."""
    where = f'층 {index}'
    if not isinstance(layer, dict) or 'type' not in layer:
        raise ValueError(f'{where} : type이 있는 객체여야 한다')
    kind = layer['type']
    if kind == 'conv1d':
        _check_keys(layer, CONV1D_KEYS, where)
        return conv1d_spec(
            current_ch, current_len,
            _int_value(layer, 'out_ch', where),
            _int_value(layer, 'kernel', where),
            _int_value(layer, 'stride', where),
            _int_value(layer, 'pad', where),
        )
    if kind == 'fc':
        _check_keys(layer, FC_KEYS, where)
        return fc_spec(current_ch, current_len, _int_value(layer, 'out_ch', where))
    if kind == 'gap':
        _check_keys(layer, GAP_KEYS, where)
        return gap_spec(current_ch, current_len)
    raise ValueError(f'{where} : 지원하지 않는 층 종류 {kind!r} (conv1d, fc, gap)')


def model_from_dict(data):
    """JSON에서 읽은 dict를 검사해 ModelDescription으로 만든다."""
    _check_keys(data, MODEL_KEYS, '모델 JSON')
    name = data['name']
    if not isinstance(name, str) or not NAME_PATTERN.match(name):
        raise ValueError(f'모델 이름 {name!r} : 영문자, 숫자, _ . - 만 쓴다')

    _check_keys(data['input'], INPUT_KEYS, 'input')
    in_ch = _int_value(data['input'], 'channels', 'input')
    in_len = _int_value(data['input'], 'length', 'input')
    if in_ch < 1 or in_len < 1:
        raise ValueError(f'input : channels {in_ch}, length {in_len}는 1 이상이어야 한다')

    _check_keys(data['latency'], LATENCY_KEYS, 'latency')
    latency_data = data['latency']
    latency = LatencyInputs(
        sample_rate_hz=latency_data['sample_rate_hz'],
        window_samples=in_len,
        hop_samples=latency_data['hop_samples'],
        fault_fraction=latency_data['fault_fraction'],
        decisions_to_trip=latency_data['decisions_to_trip'],
    )
    check_latency_inputs(latency)

    layers = data['layers']
    if not isinstance(layers, list) or len(layers) == 0:
        raise ValueError('layers : 층이 하나 이상인 목록이어야 한다')
    specs = []
    current_ch = in_ch
    current_len = in_len
    for index in range(len(layers)):
        spec = _layer_spec_from_dict(index, layers[index], current_ch, current_len)
        specs.append(spec)
        current_ch = spec.out_ch
        current_len = spec.out_len
    return ModelDescription(name=name, in_ch=in_ch, in_len=in_len, specs=tuple(specs), latency=latency)


def load_model_file(path):
    """모델 JSON 파일을 읽는다."""
    with open(path, encoding='utf-8') as handle:
        data = json.load(handle)
    return model_from_dict(data)

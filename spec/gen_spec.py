#!/usr/bin/env python3
"""가속기 단일 사양(TOML)을 검사하고 SV 패키지, Python 모듈, C 헤더를 만든다 (1-2).

사용법 (저장소 루트에서) :
    python3 -B spec/gen_spec.py --spec <사양 파일> --out <폴더>      생성물 세 개를 <폴더>에 쓴다
    python3 -B spec/gen_spec.py --spec <사양 파일> --check <폴더>    <폴더>의 생성물이 사양에서 다시 만든 것과 같은지 본다

생성물 (모두 "do not edit" 머리와 사양 파일의 SHA-256을 담는다) :
    accel_spec_pkg.sv   SV 패키지 : localparam, typedef, 디스크립터·재양자화 표 packed struct, 번호, 레지스터 주소와 비트
    accel_spec.py       Python 모듈 : 같은 상수, 디스크립터·재양자화 표 항목 인코딩과 디코딩
    accel_spec.h        C 헤더 : 같은 상수, 주소, 비트 마스크, 디스크립터·재양자화 표 항목 구조체와 inline 인코딩·디코딩

종료 코드 :
    0  생성했다. --check는 생성물이 같다
    1  사양 오류 (TOML 문법, 형식, 규칙 위반). 아무것도 쓰지 않는다
    2  사용법 오류 (인자, 사양 파일이 없음)
    3  값 없음. "[미정] …" 표시가 남은 항목을 모두 적고 아무것도 쓰지 않는다
    4  --check : 생성물이 없거나 다시 만든 것과 다르다

형식은 spec/README.md에 있다. Python 3.12 표준 라이브러리만 쓴다(tomllib).
결정 번호(CA, EX, REQ)는 docs/architecture.md와 docs/requirements.md의 번호다.
"""
from dataclasses import dataclass
from pathlib import Path
import argparse
import hashlib
import keyword
import re
import sys
import tomllib


FORMAT_VERSION = 1          # 이 생성기가 읽는 사양 형식 판 (사양의 format_version)
PENDING_MARK = '[미정]'      # 값 없음 표시의 머리. "[미정] 1-1"처럼 정할 단계를 뒤에 적는다
WORD_BITS = 32              # 디스크립터, 재양자화 표 항목, 레지스터의 워드 폭 (AXI-Lite 데이터 폭, CA4)
UINT32_MAX = (1 << 32) - 1

SV_FILE = 'accel_spec_pkg.sv'
PY_FILE = 'accel_spec.py'
C_FILE = 'accel_spec.h'
OUTPUT_FILES = (SV_FILE, PY_FILE, C_FILE)
SV_PACKAGE = 'accel_spec_pkg'
C_PREFIX = 'ACCEL_'
C_GUARD = 'ACCEL_SPEC_H'

EXIT_OK = 0
EXIT_SPEC_ERROR = 1
EXIT_USAGE = 2
EXIT_PENDING = 3
EXIT_CHECK_DIFF = 4


# ---------------------------------------------------------------------------
# 사양 형식 : 값 항목 (키, 뜻, 근거, 최솟값)
# ---------------------------------------------------------------------------
# 값 항목은 정수이거나 값 없음 표시다. 생성물의 상수 이름은 키를 대문자로 바꾼 것이다(heartbeat은 HB_ 머리).

RANGE_ITEMS = (
    ('layers_max', '층 수 최댓값', 'REQ-05', 1),
    ('input_channels_max', '모델 입력 채널 최댓값', 'REQ-05', 1),
    ('layer_channels_max', '층 채널 최댓값', 'REQ-05', 1),
    ('input_length_max', '입력 길이 최댓값 (모든 층의 길이도 이 안)', 'REQ-05', 1),
    ('kernel_max', 'CONV1D 커널 최댓값', 'REQ-05, CA13', 1),
    ('stride_set', 'stride 집합 (오름차순 정수 목록)', 'REQ-05, CA13', 1),
    ('k_max', '누산 항 수 최댓값 K_max', 'REQ-05, CA9', 1),
    ('output_tensor_max', '층 출력 텐서 최댓값 (바이트)', 'REQ-05, CA3', 1),
    ('weights_max', '가중치 최댓값 (바이트)', 'REQ-05, CA6', 1),
    ('macs_max', '추론당 MAC 최댓값', 'REQ-05', 1),
)

HARDWARE_ITEMS = (
    ('pe_count', 'PE 수 N', 'CA2', 1),
    ('acc_width', '누산기 폭 A', 'CA9', 2),
    ('bias_width', 'bias 폭', 'CA17', 1),
    ('mult_width', '배율 폭 W_M', 'CA8, CA17', 1),
    ('shift_max', '시프트 s 최댓값', 'CA10, CA17', 0),
    ('mul_stages', '곱셈 파이프라인 단수', '0-2 M2', 1),
    ('requant_units', '재양자화기 수 R', 'CA8, CA18', 1),
    ('clk_sys_hz', 'clk_sys 주파수 (Hz)', 'REQ-07, 구조 1.3절', 1),
    ('clk_c_hz', 'clk_c 주파수 (Hz)', 'REQ-07, 구조 1.3절', 1),
)

BUFFER_ITEMS = (
    ('input_ring_depth', '입력 링 깊이 (채널마다 샘플)', 'CA3, 구조 1.2절', 1),
    ('activation_depth', '활성화 버퍼 하나의 바이트', 'CA3', 1),
    ('weight_depth', '가중치 버퍼 바이트', 'CA3, CA6', 1),
    ('requant_depth', '재양자화 표 항목 수', 'CA8', 1),
    ('result_depth', '결과 버퍼 바이트', '구조 1.2절', 1),
)

HEARTBEAT_ITEMS = (
    ('period_us', 'heartbeat 주기 (µs)', 'CA11', 1),
    ('timeout_us', 'heartbeat 감시 시간 초과 (µs)', 'CA11, EX14', 1),
    ('timeout_min_periods', '시간 초과 ≥ 이 값 × 주기 (검사 규칙)', 'CA11', 1),
)

# hardware의 폭 parameter : 필드 폭 규칙 param이 가리킬 수 있는 것
WIDTH_PARAMS = ('acc_width', 'bias_width', 'mult_width')

# derived : 생성기가 다른 값에서 계산하는 값. 필드 폭 규칙이 가리킬 수 있다
DERIVED_ITEMS = (
    ('pad_max', 'pad 최댓값 = kernel_max − 1', 'CA13'),
    ('stride_max', 'stride_set의 최댓값', 'CA13'),
)

# 산술·층 규칙 (키, 승인된 규칙 이름, 결정 번호, 뜻). 다른 이름은 받지 않는다.
RULE_ITEMS = (
    ('rounding', 'add_half_shift', 'CA10', 's ≥ 1이면 (v + 2^(s−1))을 산술 오른쪽 시프트, s = 0이면 v 그대로'),
    ('saturation', 'int8', 'CA9', '재양자화 출력을 INT8(−128 ~ 127)로 포화'),
    ('relu_position', 'before_saturation', 'CA8', 'ReLU는 반올림한 넓은 값에 적용하고 그 뒤에 포화'),
    ('accumulator', 'wrap', 'CA9', '누산기는 A비트 2의 보수로 되돌아감'),
    ('requant_scope', 'per_output_channel', 'CA8', '출력 채널마다 bias, M, s'),
    ('multiplier_sign', 'unsigned', 'CA17', 'M은 W_M비트 부호 없는 정수'),
    ('padding', 'symmetric_zero', 'CA13', '양쪽에 0을 pad개, 0 ≤ pad ≤ kernel − 1'),
    ('fc_weight_order', 'out_in_position', 'CA15', 'FC 가중치 [out][c][t]'),
    ('gap_mode', 'single_pe', 'CA19', 'GAP은 채널씩 PE 하나, 가중치 자리에 상수 1'),
    ('argmax_tie', 'lowest_index', 'CA16', '같은 최댓값이면 가장 작은 번호'),
)

# 번호 표 (키, 상수 머리, SV 형 이름, 있어야 하는 이름)
CODE_TABLES = (
    ('layer_kind', 'KIND', 'layer_kind_t', ('CONV1D', 'FC', 'GAP')),
    ('buffer', 'BUF', 'buf_code_t', ('INPUT_RING', 'ACT_A', 'ACT_B', 'RESULT')),
    ('activation', 'ACT', 'act_code_t', ('NONE', 'RELU')),
    ('err_cause', 'CAUSE', 'err_cause_t', ('SIZE_ZERO', 'OVER_MAX', 'UNSUPPORTED_KIND', 'BUFFER_RANGE', 'NO_LAST')),
)

WIDTH_RULES = ('count', 'index', 'code', 'flag', 'param')
REGISTER_ACCESS = ('ro', 'rw', 'w1c', 'wo')
FIELD_ACCESS = ('ro', 'rw', 'w1c', 'pulse')
WINDOW_ACCESS = ('ro', 'wo')
WINDOW_SIZE_RULES = ('descriptor_table', 'perf_counters', 'result_bytes', 'requant_table', 'weight_bytes')

TOP_KEYS = ('format_version', 'range', 'hardware', 'buffer', 'heartbeat', 'rules', 'codes',
            'descriptor', 'requant', 'perf', 'regmap')

# 필드 이름으로 쓰지 않는 낱말 (SV, C). Python 예약어는 keyword 모듈로 본다.
RESERVED_WORDS = (
    'always', 'assign', 'begin', 'bit', 'break', 'byte', 'case', 'char', 'const', 'continue', 'default',
    'do', 'double', 'else', 'end', 'enum', 'extern', 'float', 'for', 'function', 'goto', 'if', 'inline',
    'input', 'int', 'logic', 'long', 'module', 'output', 'package', 'packed', 'reg', 'register', 'return',
    'short', 'signed', 'sizeof', 'static', 'struct', 'switch', 'type', 'typedef', 'union', 'unsigned',
    'void', 'volatile', 'while', 'wire',
)


# ---------------------------------------------------------------------------
# 폭 규칙
# ---------------------------------------------------------------------------

def count_width(max_value):
    """개수 필드 폭 : 0 ~ max_value를 담는 ⌈log2(max_value + 1)⌉비트. 최소 1."""
    return max(1, max_value.bit_length())


def index_width(depth):
    """주소·번호 필드 폭 : 0 ~ depth − 1을 담는 ⌈log2(depth)⌉비트. 최소 1."""
    return max(1, (depth - 1).bit_length())


def code_width(max_code):
    """번호 필드 폭 : 가장 큰 번호를 담는 ⌈log2(max_code + 1)⌉비트. 최소 1."""
    return max(1, max_code.bit_length())


def min_acc_width(k_max):
    """CA9의 A_min = ⌊log2 K_max⌋ + 16 (2^(A−1) − 1 ≥ K_max × 2^14). model/ref arith.min_acc_width와 같은 식."""
    return k_max.bit_length() + 15


def next_power_of_two(value):
    """value 이상인 가장 작은 2의 거듭제곱 (value ≥ 1)."""
    return 1 << (value - 1).bit_length()


def align_up(value, alignment):
    """value를 alignment(2의 거듭제곱)의 배수로 올린다."""
    return (value + alignment - 1) // alignment * alignment


def is_power_of_two(value):
    """value가 1 이상의 2의 거듭제곱이면 True."""
    return value >= 1 and (value & (value - 1)) == 0


def is_pending(value):
    """값 없음 표시("[미정] …" 문자열)이면 True."""
    return isinstance(value, str) and value.startswith(PENDING_MARK)


def is_plain_int(value):
    """bool이 아닌 Python 정수이면 True (TOML의 true·false를 정수로 받지 않는다)."""
    return isinstance(value, int) and not isinstance(value, bool)


# ---------------------------------------------------------------------------
# 읽은 사양의 모양
# ---------------------------------------------------------------------------

@dataclass
class FieldSpec:
    """디스크립터나 재양자화 표 항목의 필드 하나 (사양에 적은 그대로)."""
    name: str
    word: int
    width_rule: str
    width_of: list
    signed: bool
    doc: str
    basis: str


@dataclass
class FieldLayout:
    """배치를 마친 필드 하나. width_text는 폭을 낸 식이다(생성물 주석)."""
    name: str
    word: int
    lsb: int
    width: int
    signed: bool
    width_rule: str
    width_of: list
    width_text: str
    code_table: str
    doc: str
    basis: str


@dataclass
class RecordLayout:
    """워드에 배치한 필드 묶음 (디스크립터 하나, 재양자화 표 항목 하나)."""
    fields: list
    words: int
    stride_words: int
    reserved_masks: list


@dataclass
class RegFieldSpec:
    """레지스터 안의 필드 하나 (사양에 적은 그대로)."""
    name: str
    lsb: int
    width_rule: str
    width_of: list
    access: str
    doc: str


@dataclass
class RegField:
    """폭을 계산한 레지스터 필드 하나."""
    name: str
    lsb: int
    width: int
    width_rule: str
    width_text: str
    access: str
    doc: str


@dataclass
class RegisterSpec:
    """레지스터 하나 (사양에 적은 그대로)."""
    name: str
    offset: int
    access: str
    doc: str
    basis: str
    fields: list


@dataclass
class Register:
    """필드 폭을 계산한 레지스터 하나."""
    name: str
    offset: int
    access: str
    doc: str
    basis: str
    fields: list


@dataclass
class WindowSpec:
    """주소 창 하나 (사양에 적은 그대로). base는 정수나 "auto"."""
    name: str
    base: object
    access: str
    size_rule: str
    doc: str
    basis: str


@dataclass
class Window:
    """주소를 정한 창 하나. size는 2의 거듭제곱 바이트, used는 사양 값에서 나온 바이트."""
    name: str
    base: int
    size: int
    used: int
    access: str
    size_rule: str
    doc: str
    basis: str


@dataclass
class CodeTable:
    """번호 표 하나 (층 종류, 버퍼, 활성 함수, ERR_INFO 원인)."""
    key: str
    prefix: str
    sv_type: str
    entries: list      # (이름, 번호, 뜻)
    width: int


@dataclass
class PendingItem:
    """값 없음 표시가 남은 항목 하나."""
    path: str
    meaning: str
    mark: str


@dataclass
class ParsedSpec:
    """형식 검사를 마친 사양. 값 없음 항목은 None이다."""
    range_values: dict
    hardware: dict
    buffer: dict
    heartbeat: dict
    rules: dict
    codes: list
    descriptor: list
    requant: list
    perf: list
    data_width: int
    block_bytes: int
    registers: list
    windows: list


@dataclass
class Spec:
    """규칙 검사를 마치고 모든 수를 계산한 사양. 생성물은 이것만 보고 만든다."""
    file_name: str
    digest: str
    hw_id: int
    range_values: dict
    hardware: dict
    buffer: dict
    heartbeat: dict
    derived: dict
    rules: dict
    codes: list
    descriptor: RecordLayout
    requant: RecordLayout
    perf: list
    perf_stride_words: int
    data_width: int
    block_bytes: int
    addr_width: int
    registers: list
    windows: list


class SpecProblems:
    """사양을 읽으며 찾은 오류와 값 없음 항목을 모은다."""

    def __init__(self):
        self.errors = []
        self.pending = []

    def error(self, message):
        """형식이나 규칙 오류 하나를 더한다."""
        self.errors.append(message)

    def missing(self, path, meaning, mark):
        """값 없음 항목 하나를 더한다."""
        self.pending.append(PendingItem(path=path, meaning=meaning, mark=mark))


# ---------------------------------------------------------------------------
# 형식 검사 : 표와 키
# ---------------------------------------------------------------------------

def check_keys(problems, table, where, required, optional):
    """table에 required 키가 모두 있고 그 밖에는 optional 키만 있는지 본다."""
    for key in required:
        if key not in table:
            problems.error(f'{where} : 키 {key}가 없다')
    for key in table:
        if key not in required and key not in optional:
            problems.error(f'{where} : 알 수 없는 키 {key}')


def get_table(problems, parent, key, where):
    """parent[key]가 표(dict)이면 돌려주고, 없거나 표가 아니면 오류를 적고 빈 표를 돌려준다."""
    value = parent.get(key)
    if not isinstance(value, dict):
        problems.error(f'{where} : [{key}] 표가 없다')
        return {}
    return value


def get_text(problems, table, key, where):
    """table[key]가 한 줄 문자열이면 돌려주고, 아니면 오류를 적고 빈 문자열을 돌려준다."""
    value = table.get(key)
    if not isinstance(value, str):
        problems.error(f'{where}.{key} : 문자열이어야 한다')
        return ''
    if '\n' in value or '*/' in value:
        problems.error(f'{where}.{key} : 줄바꿈과 */는 쓰지 않는다')
        return ''
    return value


def get_int(problems, table, key, where, minimum):
    """table[key]가 minimum 이상의 정수이면 돌려주고, 아니면 오류를 적고 None을 돌려준다."""
    value = table.get(key)
    if not is_plain_int(value):
        problems.error(f'{where}.{key} : 정수여야 한다 ({value!r})')
        return None
    if value < minimum:
        problems.error(f'{where}.{key} : {value} — {minimum} 이상이어야 한다')
        return None
    if value > UINT32_MAX:
        problems.error(f'{where}.{key} : {value} — 32비트 부호 없는 정수 범위 밖')
        return None
    return value


def get_name(problems, table, key, where, pattern, kind):
    """table[key]가 pattern에 맞는 이름이면 돌려준다. kind는 오류 문구의 이름 종류."""
    value = get_text(problems, table, key, where)
    if value and not re.fullmatch(pattern, value):
        problems.error(f'{where}.{key} : {kind} 이름 {value!r}이 규칙({pattern})에 맞지 않는다')
        return ''
    return value


def read_value_items(problems, data, section, items):
    """값 항목 표([range], [hardware], [buffer], [heartbeat])를 읽는다. 값 없음 항목은 None으로 둔다."""
    table = get_table(problems, data, section, '사양')
    keys = []
    for key, _, _, _ in items:
        keys.append(key)
    check_keys(problems, table, f'[{section}]', keys, ())
    values = {}
    for key, meaning, basis, minimum in items:
        if key not in table:
            values[key] = None
            continue
        raw = table[key]
        if is_pending(raw):
            problems.missing(f'{section}.{key}', f'{meaning} ({basis})', raw)
            values[key] = None
        elif key == 'stride_set':
            values[key] = read_stride_set(problems, raw, f'[{section}].{key}')
        else:
            values[key] = get_int(problems, table, key, f'[{section}]', minimum)
    return values


def read_stride_set(problems, raw, where):
    """stride 집합 : 1 이상 정수의 오름차순 목록, 같은 값 없음 (CA13)."""
    if not isinstance(raw, list) or len(raw) == 0:
        problems.error(f'{where} : 1 이상 정수의 목록이어야 한다 ({raw!r})')
        return None
    previous = 0
    for value in raw:
        if not is_plain_int(value) or value < 1:
            problems.error(f'{where} : 1 이상 정수여야 한다 ({value!r})')
            return None
        if value <= previous:
            problems.error(f'{where} : 같은 값 없이 오름차순이어야 한다 ({raw!r})')
            return None
        previous = value
    return tuple(raw)


def read_rules(problems, data):
    """[rules]를 읽는다. 키마다 승인된 규칙 이름과 결정 번호가 맞아야 한다."""
    table = get_table(problems, data, 'rules', '사양')
    keys = []
    for key, _, _, _ in RULE_ITEMS:
        keys.append(key)
    check_keys(problems, table, '[rules]', keys, ())
    rules = {}
    for key, approved, decision, meaning in RULE_ITEMS:
        entry = table.get(key)
        if not isinstance(entry, dict):
            continue
        check_keys(problems, entry, f'[rules].{key}', ('rule', 'decision'), ())
        rule = entry.get('rule')
        given_decision = entry.get('decision')
        if rule != approved:
            problems.error(f'[rules].{key} : 규칙 {rule!r}은 받지 않는다. 승인된 규칙은 {approved!r} ({decision}). '
                           '바꾸려면 결정을 다시 열고 기준 모델, 생성기, RTL을 함께 고친다')
            continue
        if given_decision != decision:
            problems.error(f'[rules].{key} : 규칙 {rule}의 결정 번호는 {decision}이다 ({given_decision!r}로 적음)')
            continue
        rules[key] = (rule, decision, meaning)
    return rules


def read_codes(problems, data):
    """[codes.*] 번호 표를 읽는다. 표마다 정해진 이름이 모두 있고 번호가 겹치지 않아야 한다."""
    table = get_table(problems, data, 'codes', '사양')
    keys = []
    for key, _, _, _ in CODE_TABLES:
        keys.append(key)
    check_keys(problems, table, '[codes]', keys, ())
    tables = []
    for key, prefix, sv_type, names in CODE_TABLES:
        where = f'[codes.{key}]'
        code_table = table.get(key)
        if not isinstance(code_table, dict):
            continue
        check_keys(problems, code_table, where, names, ())
        entries = []
        used_codes = {}
        for name in names:
            entry = code_table.get(name)
            if not isinstance(entry, dict):
                continue
            check_keys(problems, entry, f'{where}.{name}', ('code', 'doc'), ())
            code = get_int(problems, entry, 'code', f'{where}.{name}', 0)
            doc = get_text(problems, entry, 'doc', f'{where}.{name}')
            if code is None:
                continue
            if code in used_codes:
                problems.error(f'{where} : {name}과 {used_codes[code]}의 번호가 {code}로 같다')
                continue
            used_codes[code] = name
            entries.append((name, code, doc))
        max_code = 0
        for _, code, _ in entries:
            max_code = max(max_code, code)
        tables.append(CodeTable(key=key, prefix=prefix, sv_type=sv_type, entries=entries,
                                width=code_width(max_code)))
    return tables


# ---------------------------------------------------------------------------
# 형식 검사 : 폭 규칙의 참조
# ---------------------------------------------------------------------------

def numeric_reference_keys():
    """count·index 규칙이 가리킬 수 있는 "구역.키" 목록 (stride_set은 목록이라 빼고 derived.stride_max를 쓴다)."""
    names = []
    for key, _, _, _ in RANGE_ITEMS:
        if key != 'stride_set':
            names.append('range.' + key)
    for key, _, _, _ in HARDWARE_ITEMS:
        names.append('hardware.' + key)
    for key, _, _, _ in BUFFER_ITEMS:
        names.append('buffer.' + key)
    for key, _, _ in DERIVED_ITEMS:
        names.append('derived.' + key)
    return names


def check_width_reference(problems, where, width_rule, width_of):
    """width_rule과 width_of가 맞는지 본다 (README 2절)."""
    if width_rule not in WIDTH_RULES:
        problems.error(f'{where}.width_rule : {width_rule!r} — {", ".join(WIDTH_RULES)} 가운데 하나')
        return
    if width_rule == 'flag':
        if len(width_of) != 0:
            problems.error(f'{where} : flag 규칙에는 width_of를 적지 않는다')
        return
    if len(width_of) == 0:
        problems.error(f'{where} : {width_rule} 규칙에는 width_of가 있어야 한다')
        return
    if width_rule == 'code':
        if len(width_of) != 1 or not width_of[0].startswith('codes.'):
            problems.error(f'{where} : code 규칙의 width_of는 "codes.<표>" 하나다')
            return
        table_key = width_of[0][len('codes.'):]
        known = False
        for key, _, _, _ in CODE_TABLES:
            if key == table_key:
                known = True
        if not known:
            problems.error(f'{where} : 번호 표 {width_of[0]}이 없다')
        return
    if width_rule == 'param':
        known_params = []
        for key in WIDTH_PARAMS:
            known_params.append('hardware.' + key)
        if len(width_of) != 1 or width_of[0] not in known_params:
            problems.error(f'{where} : param 규칙의 width_of는 {", ".join(known_params)} 가운데 하나다')
        return
    known_numbers = numeric_reference_keys()
    for reference in width_of:
        if reference not in known_numbers:
            problems.error(f'{where} : {width_rule} 규칙이 가리킬 수 없는 항목 {reference!r}')


def read_width_of(problems, table, where):
    """width_of 목록을 읽는다. 없으면 빈 목록 (flag 규칙)."""
    if 'width_of' not in table:
        return []
    raw = table['width_of']
    if not isinstance(raw, list):
        problems.error(f'{where}.width_of : 문자열 목록이어야 한다')
        return []
    references = []
    for reference in raw:
        if not isinstance(reference, str):
            problems.error(f'{where}.width_of : 문자열 목록이어야 한다')
            return []
        references.append(reference)
    return references


# ---------------------------------------------------------------------------
# 형식 검사 : 디스크립터와 재양자화 표 필드
# ---------------------------------------------------------------------------

def check_field_name(problems, where, name):
    """필드 이름이 소문자 식별자이고 SV·C·Python 예약어가 아닌지 본다."""
    if not name:
        return
    if not re.fullmatch(r'[a-z][a-z0-9_]*', name):
        problems.error(f'{where} : 필드 이름 {name!r}은 소문자 식별자여야 한다')
    elif keyword.iskeyword(name) or name in RESERVED_WORDS:
        problems.error(f'{where} : 필드 이름 {name!r}은 예약어다')


def read_record_fields(problems, data, section):
    """[[descriptor.fields]]나 [[requant.fields]]를 읽는다. word는 0부터 빈 번호 없이 늘어나야 한다."""
    table = get_table(problems, data, section, '사양')
    check_keys(problems, table, f'[{section}]', ('fields',), ())
    raw_fields = table.get('fields')
    if not isinstance(raw_fields, list) or len(raw_fields) == 0:
        problems.error(f'[{section}] : [[{section}.fields]]가 하나 이상 있어야 한다')
        return []
    fields = []
    names = []
    last_word = -1
    for number in range(len(raw_fields)):
        raw = raw_fields[number]
        where = f'[[{section}.fields]] {number}'
        if not isinstance(raw, dict):
            problems.error(f'{where} : 표여야 한다')
            continue
        check_keys(problems, raw, where, ('name', 'word', 'width_rule', 'doc', 'basis'), ('width_of', 'signed'))
        name = get_text(problems, raw, 'name', where)
        check_field_name(problems, where, name)
        if name in names:
            problems.error(f'{where} : 필드 이름 {name}이 두 번 나온다')
        names.append(name)
        word = get_int(problems, raw, 'word', where, 0)
        if word is not None:
            if word < last_word or word > last_word + 1:
                problems.error(f'{where} : word {word} — word는 적은 순서대로 0부터 빈 번호 없이 늘어나야 한다')
            last_word = max(last_word, word)
        width_rule = get_text(problems, raw, 'width_rule', where)
        width_of = read_width_of(problems, raw, where)
        check_width_reference(problems, where, width_rule, width_of)
        signed = raw.get('signed', False)
        if not isinstance(signed, bool):
            problems.error(f'{where}.signed : true 또는 false')
            signed = False
        if signed and width_rule != 'param':
            problems.error(f'{where} : signed 필드는 param 규칙만 쓴다')
        doc = get_text(problems, raw, 'doc', where)
        basis = get_text(problems, raw, 'basis', where)
        fields.append(FieldSpec(name=name, word=word, width_rule=width_rule, width_of=width_of,
                                signed=signed, doc=doc, basis=basis))
    return fields


def read_perf(problems, data):
    """[[perf.per_layer]] : 층마다 둘 32비트 카운터 이름과 뜻."""
    table = get_table(problems, data, 'perf', '사양')
    check_keys(problems, table, '[perf]', ('per_layer',), ())
    raw_items = table.get('per_layer')
    if not isinstance(raw_items, list) or len(raw_items) == 0:
        problems.error('[perf] : [[perf.per_layer]]가 하나 이상 있어야 한다')
        return []
    counters = []
    names = []
    for number in range(len(raw_items)):
        raw = raw_items[number]
        where = f'[[perf.per_layer]] {number}'
        if not isinstance(raw, dict):
            problems.error(f'{where} : 표여야 한다')
            continue
        check_keys(problems, raw, where, ('name', 'doc'), ())
        name = get_name(problems, raw, 'name', where, r'[A-Z][A-Z0-9_]*', '카운터')
        if name in names:
            problems.error(f'{where} : 카운터 이름 {name}이 두 번 나온다')
        names.append(name)
        doc = get_text(problems, raw, 'doc', where)
        counters.append((name, doc))
    return counters


# ---------------------------------------------------------------------------
# 형식 검사 : 레지스터 맵
# ---------------------------------------------------------------------------

def read_register_fields(problems, raw_register, where):
    """레지스터 하나의 [[...fields]]를 읽는다. 없으면 빈 목록 (32비트 값 하나인 레지스터)."""
    if 'fields' not in raw_register:
        return []
    raw_fields = raw_register['fields']
    if not isinstance(raw_fields, list):
        problems.error(f'{where}.fields : 표 목록이어야 한다')
        return []
    fields = []
    names = []
    for number in range(len(raw_fields)):
        raw = raw_fields[number]
        field_where = f'{where} 필드 {number}'
        if not isinstance(raw, dict):
            problems.error(f'{field_where} : 표여야 한다')
            continue
        check_keys(problems, raw, field_where, ('name', 'lsb', 'width_rule', 'access', 'doc'), ('width_of',))
        name = get_name(problems, raw, 'name', field_where, r'[A-Z][A-Z0-9_]*', '필드')
        if name in names:
            problems.error(f'{field_where} : 필드 이름 {name}이 두 번 나온다')
        names.append(name)
        lsb = get_int(problems, raw, 'lsb', field_where, 0)
        width_rule = get_text(problems, raw, 'width_rule', field_where)
        width_of = read_width_of(problems, raw, field_where)
        check_width_reference(problems, field_where, width_rule, width_of)
        access = get_text(problems, raw, 'access', field_where)
        if access not in FIELD_ACCESS:
            problems.error(f'{field_where}.access : {access!r} — {", ".join(FIELD_ACCESS)} 가운데 하나')
        doc = get_text(problems, raw, 'doc', field_where)
        fields.append(RegFieldSpec(name=name, lsb=lsb, width_rule=width_rule, width_of=width_of,
                                   access=access, doc=doc))
    return fields


def check_field_access(problems, where, register_access, field_access):
    """레지스터 access와 필드 access가 맞는지 본다 : ro → ro, w1c → w1c, rw → rw·pulse, wo → pulse."""
    if register_access == 'ro' and field_access != 'ro':
        problems.error(f'{where} : 읽기 전용 레지스터의 필드는 ro다 ({field_access})')
    if register_access == 'w1c' and field_access != 'w1c':
        problems.error(f'{where} : w1c 레지스터의 필드는 w1c다 ({field_access})')
    if register_access == 'rw' and field_access not in ('rw', 'pulse'):
        problems.error(f'{where} : rw 레지스터의 필드는 rw나 pulse다 ({field_access})')
    if register_access == 'wo' and field_access != 'pulse':
        problems.error(f'{where} : 쓰기 전용 레지스터의 필드는 pulse다 ({field_access})')


def read_registers(problems, regmap):
    """[[regmap.registers]]를 읽는다. 이름은 대문자 식별자이고 HW_ID 레지스터가 있어야 한다."""
    raw_registers = regmap.get('registers')
    if not isinstance(raw_registers, list) or len(raw_registers) == 0:
        problems.error('[regmap] : [[regmap.registers]]가 하나 이상 있어야 한다')
        return []
    registers = []
    names = []
    for number in range(len(raw_registers)):
        raw = raw_registers[number]
        where = f'[[regmap.registers]] {number}'
        if not isinstance(raw, dict):
            problems.error(f'{where} : 표여야 한다')
            continue
        check_keys(problems, raw, where, ('name', 'offset', 'access', 'doc', 'basis'), ('fields',))
        name = get_name(problems, raw, 'name', where, r'[A-Z][A-Z0-9_]*', '레지스터')
        if name:
            where = f'레지스터 {name}'
        if name in names:
            problems.error(f'{where} : 이름이 두 번 나온다')
        names.append(name)
        offset = get_int(problems, raw, 'offset', where, 0)
        access = get_text(problems, raw, 'access', where)
        if access not in REGISTER_ACCESS:
            problems.error(f'{where}.access : {access!r} — {", ".join(REGISTER_ACCESS)} 가운데 하나')
        doc = get_text(problems, raw, 'doc', where)
        basis = get_text(problems, raw, 'basis', where)
        fields = read_register_fields(problems, raw, where)
        for field in fields:
            check_field_access(problems, f'{where}.{field.name}', access, field.access)
        registers.append(RegisterSpec(name=name, offset=offset, access=access, doc=doc, basis=basis, fields=fields))
    check_hw_id_register(problems, registers)
    return registers


def check_hw_id_register(problems, registers):
    """HW_ID 레지스터 : 있어야 하고, 읽기 전용이며 필드가 없다 (값은 생성기가 넣는다)."""
    for register in registers:
        if register.name == 'HW_ID':
            if register.access != 'ro':
                problems.error('레지스터 HW_ID : 읽기 전용(ro)이어야 한다')
            if len(register.fields) != 0:
                problems.error('레지스터 HW_ID : 필드를 두지 않는다 (32비트 값 하나)')
            return
    problems.error('[regmap] : 하드웨어 ID 레지스터 HW_ID가 없다')


def read_windows(problems, regmap):
    """[[regmap.windows]]를 읽는다. size_rule마다 창이 하나씩 있어야 한다."""
    raw_windows = regmap.get('windows')
    if not isinstance(raw_windows, list):
        problems.error('[regmap] : [[regmap.windows]]가 없다')
        return []
    windows = []
    names = []
    rules_used = []
    for number in range(len(raw_windows)):
        raw = raw_windows[number]
        where = f'[[regmap.windows]] {number}'
        if not isinstance(raw, dict):
            problems.error(f'{where} : 표여야 한다')
            continue
        check_keys(problems, raw, where, ('name', 'base', 'access', 'size_rule', 'doc', 'basis'), ())
        name = get_name(problems, raw, 'name', where, r'[A-Z][A-Z0-9_]*', '창')
        if name:
            where = f'창 {name}'
        if name in names:
            problems.error(f'{where} : 이름이 두 번 나온다')
        names.append(name)
        base = raw.get('base')
        if base != 'auto':
            base = get_int(problems, raw, 'base', where, 0)
        access = get_text(problems, raw, 'access', where)
        if access not in WINDOW_ACCESS:
            problems.error(f'{where}.access : {access!r} — {", ".join(WINDOW_ACCESS)} 가운데 하나')
        size_rule = get_text(problems, raw, 'size_rule', where)
        if size_rule not in WINDOW_SIZE_RULES:
            problems.error(f'{where}.size_rule : {size_rule!r} — {", ".join(WINDOW_SIZE_RULES)} 가운데 하나')
        elif size_rule in rules_used:
            problems.error(f'{where} : size_rule {size_rule}을 쓰는 창이 둘이다')
        rules_used.append(size_rule)
        doc = get_text(problems, raw, 'doc', where)
        basis = get_text(problems, raw, 'basis', where)
        windows.append(WindowSpec(name=name, base=base, access=access, size_rule=size_rule, doc=doc, basis=basis))
    for size_rule in WINDOW_SIZE_RULES:
        if size_rule not in rules_used:
            problems.error(f'[regmap] : size_rule {size_rule}을 쓰는 창이 없다')
    return windows


def read_regmap(problems, data):
    """[regmap]을 읽는다 : 데이터 폭, 레지스터 구역 크기, 레지스터, 창."""
    regmap = get_table(problems, data, 'regmap', '사양')
    check_keys(problems, regmap, '[regmap]', ('data_width', 'register_block_bytes', 'registers', 'windows'), ())
    data_width = get_int(problems, regmap, 'data_width', '[regmap]', 1)
    if data_width is not None and data_width != WORD_BITS:
        problems.error(f'[regmap].data_width : {data_width} — 생성기는 {WORD_BITS}만 받는다')
    block_bytes = get_int(problems, regmap, 'register_block_bytes', '[regmap]', 4)
    if block_bytes is not None and not is_power_of_two(block_bytes):
        problems.error(f'[regmap].register_block_bytes : {block_bytes:#x} — 2의 거듭제곱이어야 한다')
    registers = read_registers(problems, regmap)
    windows = read_windows(problems, regmap)
    return data_width, block_bytes, registers, windows


def parse_spec(problems, data):
    """TOML에서 읽은 사전 전체를 형식 검사한다. 값 없음 항목은 problems.pending에 모은다."""
    check_keys(problems, data, '사양', TOP_KEYS, ())
    version = data.get('format_version')
    if version != FORMAT_VERSION:
        problems.error(f'format_version : {version!r} — 이 생성기는 형식 판 {FORMAT_VERSION}을 읽는다')
    range_values = read_value_items(problems, data, 'range', RANGE_ITEMS)
    hardware = read_value_items(problems, data, 'hardware', HARDWARE_ITEMS)
    buffer = read_value_items(problems, data, 'buffer', BUFFER_ITEMS)
    heartbeat = read_value_items(problems, data, 'heartbeat', HEARTBEAT_ITEMS)
    rules = read_rules(problems, data)
    codes = read_codes(problems, data)
    descriptor = read_record_fields(problems, data, 'descriptor')
    requant = read_record_fields(problems, data, 'requant')
    perf = read_perf(problems, data)
    data_width, block_bytes, registers, windows = read_regmap(problems, data)
    return ParsedSpec(range_values=range_values, hardware=hardware, buffer=buffer, heartbeat=heartbeat,
                      rules=rules, codes=codes, descriptor=descriptor, requant=requant, perf=perf,
                      data_width=data_width, block_bytes=block_bytes, registers=registers, windows=windows)


# ---------------------------------------------------------------------------
# 계산 : 파생 값, 필드 폭과 배치
# ---------------------------------------------------------------------------

def derived_values(range_values):
    """derived 항목 : pad 최댓값(CA13)과 stride 최댓값."""
    return {
        'pad_max': range_values['kernel_max'] - 1,
        'stride_max': range_values['stride_set'][-1],
    }


def reference_value(spec_parts, reference):
    """"구역.키" 참조의 정수 값."""
    section, key = reference.split('.', 1)
    if section == 'range':
        return spec_parts['range'][key]
    if section == 'hardware':
        return spec_parts['hardware'][key]
    if section == 'buffer':
        return spec_parts['buffer'][key]
    return spec_parts['derived'][key]


def find_code_table(codes, reference):
    """"codes.<표>" 참조의 CodeTable."""
    table_key = reference[len('codes.'):]
    for table in codes:
        if table.key == table_key:
            return table
    raise KeyError(reference)


def resolve_width(spec_parts, codes, width_rule, width_of):
    """폭 규칙으로 폭을 계산한다. (폭, 식 설명, 번호 표 키) 를 돌려준다."""
    if width_rule == 'flag':
        return 1, 'flag : 1', ''
    if width_rule == 'code':
        table = find_code_table(codes, width_of[0])
        max_code = 0
        for _, code, _ in table.entries:
            max_code = max(max_code, code)
        return table.width, f'code : 가장 큰 번호 {max_code} → {table.width}', table.key
    if width_rule == 'param':
        width = reference_value(spec_parts, width_of[0])
        return width, f'param : {width_of[0]} = {width}', ''
    largest = 0
    for reference in width_of:
        largest = max(largest, reference_value(spec_parts, reference))
    if width_rule == 'count':
        width = count_width(largest)
        return width, f'count : ⌈log2({largest} + 1)⌉ = {width}', ''
    width = index_width(largest)
    return width, f'index : ⌈log2({largest})⌉ = {width}', ''


def layout_record(problems, what, field_specs, spec_parts, codes):
    """필드를 32비트 워드에 배치한다. 같은 word의 필드는 적은 순서대로 LSB부터 붙는다.

    필드가 워드 경계를 넘으면 오류를 적는다(필드를 다음 워드로 넘기지 않는다).
    """
    layouts = []
    next_lsb = {}
    for spec in field_specs:
        width, width_text, code_table = resolve_width(spec_parts, codes, spec.width_rule, spec.width_of)
        lsb = next_lsb.get(spec.word, 0)
        if lsb + width > WORD_BITS:
            problems.error(f'{what} 필드 {spec.name} : 워드 {spec.word}의 비트 {lsb} ~ {lsb + width - 1} ({width_text}) — '
                           f'{WORD_BITS}비트 워드 경계를 넘는다. 필드를 다른 word로 옮긴다')
        next_lsb[spec.word] = lsb + width
        layouts.append(FieldLayout(name=spec.name, word=spec.word, lsb=lsb, width=width, signed=spec.signed,
                                   width_rule=spec.width_rule, width_of=spec.width_of, width_text=width_text,
                                   code_table=code_table, doc=spec.doc, basis=spec.basis))
    words = 0
    for layout in layouts:
        words = max(words, layout.word + 1)
    reserved_masks = []
    for word in range(words):
        used = min(next_lsb.get(word, 0), WORD_BITS)
        reserved_masks.append(UINT32_MAX ^ ((1 << used) - 1))
    return RecordLayout(fields=layouts, words=words, stride_words=next_power_of_two(words),
                        reserved_masks=reserved_masks)


def resolve_registers(problems, register_specs, spec_parts, codes, block_bytes):
    """레지스터 필드 폭을 계산하고 주소와 비트 배치를 검사한다."""
    registers = []
    offsets = {}
    for spec in register_specs:
        where = f'레지스터 {spec.name}'
        if spec.offset % 4 != 0:
            problems.error(f'{where} : 주소 {spec.offset:#05x}가 4바이트로 정렬되지 않았다')
        if spec.offset >= block_bytes:
            problems.error(f'{where} : 주소 {spec.offset:#05x}가 레지스터 구역(0 ~ {block_bytes - 1:#05x}) 밖이다')
        if spec.offset in offsets:
            problems.error(f'{where} : 주소 {spec.offset:#05x}를 {offsets[spec.offset]}와 함께 쓴다')
        offsets[spec.offset] = spec.name
        fields = []
        owner_of_bit = {}
        for field_spec in spec.fields:
            width, width_text, _ = resolve_width(spec_parts, codes, field_spec.width_rule, field_spec.width_of)
            if field_spec.lsb + width > WORD_BITS:
                problems.error(f'{where}.{field_spec.name} : 비트 {field_spec.lsb} ~ {field_spec.lsb + width - 1} '
                               f'({width_text}) — {WORD_BITS}비트를 넘는다')
            for bit in range(field_spec.lsb, field_spec.lsb + width):
                if bit in owner_of_bit:
                    problems.error(f'{where}.{field_spec.name} : 비트 {bit}를 {owner_of_bit[bit]}와 함께 쓴다')
                    break
                owner_of_bit[bit] = field_spec.name
            fields.append(RegField(name=field_spec.name, lsb=field_spec.lsb, width=width,
                                   width_rule=field_spec.width_rule, width_text=width_text,
                                   access=field_spec.access, doc=field_spec.doc))
        registers.append(Register(name=spec.name, offset=spec.offset, access=spec.access, doc=spec.doc,
                                  basis=spec.basis, fields=fields))
    return registers


def window_used_bytes(size_rule, spec_parts, descriptor, requant, perf_stride_words):
    """창 size_rule이 사양 값에서 내는 바이트 수."""
    layers_max = spec_parts['range']['layers_max']
    if size_rule == 'descriptor_table':
        return layers_max * descriptor.stride_words * 4
    if size_rule == 'perf_counters':
        return layers_max * perf_stride_words * 4
    if size_rule == 'result_bytes':
        return align_up(spec_parts['buffer']['result_depth'], 4)
    if size_rule == 'requant_table':
        return spec_parts['buffer']['requant_depth'] * requant.stride_words * 4
    return align_up(spec_parts['buffer']['weight_depth'], 4)


def place_windows(problems, window_specs, spec_parts, descriptor, requant, perf_stride_words, block_bytes):
    """창의 크기를 정하고 주소를 놓는다. "auto"는 적은 순서대로 앞 창 끝 다음의, 자기 크기로 정렬된 첫 주소다."""
    windows = []
    cursor = block_bytes
    for spec in window_specs:
        used = window_used_bytes(spec.size_rule, spec_parts, descriptor, requant, perf_stride_words)
        size = next_power_of_two(max(used, 4))
        if spec.base == 'auto':
            base = align_up(cursor, size)
        else:
            base = spec.base
        cursor = base + size
        windows.append(Window(name=spec.name, base=base, size=size, used=used, access=spec.access,
                              size_rule=spec.size_rule, doc=spec.doc, basis=spec.basis))
    return windows


def check_windows(problems, windows, block_bytes):
    """창이 자기 크기로 정렬되고, 레지스터 구역과 서로 겹치지 않는지 본다."""
    for window in windows:
        end = window.base + window.size
        if window.base % window.size != 0:
            problems.error(f'창 {window.name} : 시작 주소 {window.base:#x}가 크기 {window.size:#x}로 정렬되지 않았다')
        if window.base < block_bytes:
            problems.error(f'창 {window.name} : [{window.base:#x}, {end:#x})가 레지스터 구역 [0, {block_bytes:#x})과 겹친다')
    for first_number in range(len(windows)):
        for second_number in range(first_number + 1, len(windows)):
            first = windows[first_number]
            second = windows[second_number]
            first_end = first.base + first.size
            second_end = second.base + second.size
            if first.base < second_end and second.base < first_end:
                problems.error(f'창 {first.name} [{first.base:#x}, {first_end:#x})과 창 {second.name} '
                               f'[{second.base:#x}, {second_end:#x})이 겹친다')


def address_width(block_bytes, windows):
    """AXI-Lite 주소 폭 : 맵 끝(레지스터 구역과 창 가운데 가장 큰 끝 주소)을 담는 비트 수."""
    map_end = block_bytes
    for window in windows:
        map_end = max(map_end, window.base + window.size)
    return (map_end - 1).bit_length()


# ---------------------------------------------------------------------------
# 규칙 검사 (README 3절)
# ---------------------------------------------------------------------------

def check_value_rules(problems, spec_parts):
    """값끼리의 규칙 : CA9 폭, CA10 덧셈기, R, 버퍼 하한, heartbeat."""
    range_values = spec_parts['range']
    hardware = spec_parts['hardware']
    buffer = spec_parts['buffer']
    heartbeat = spec_parts['heartbeat']
    acc_width = hardware['acc_width']

    if hardware['bias_width'] > acc_width:
        problems.error(f'hardware.bias_width {hardware["bias_width"]} > acc_width {acc_width} : '
                       'CA9·CA17은 bias 폭 ≤ A다 ((acc + bias)가 A + 1비트 안)')

    a_min = min_acc_width(range_values['k_max'])
    if acc_width < a_min:
        problems.error(f'hardware.acc_width {acc_width} < A_min {a_min} : CA9의 A_min = ⌊log2 K_max⌋ + 16 '
                       f'(K_max {range_values["k_max"]})이다. 범위 안 모델의 누산이 넘친다')

    if hardware['shift_max'] > acc_width + 1:
        problems.error(f'hardware.shift_max {hardware["shift_max"]} > A + 1 = {acc_width + 1} : '
                       'CA10 덧셈기 폭 A + 1 + W_M은 s ≤ A + 1일 때만 넘치지 않는다 (model/ref/README.md 1절)')

    if hardware['requant_units'] != 1 and hardware['requant_units'] != hardware['pe_count']:
        problems.error(f'hardware.requant_units {hardware["requant_units"]} : 1 또는 N({hardware["pe_count"]})이어야 한다 (CA8)')

    if buffer['input_ring_depth'] < range_values['input_length_max']:
        problems.error(f'buffer.input_ring_depth {buffer["input_ring_depth"]} < input_length_max '
                       f'{range_values["input_length_max"]} : 링은 창 하나 이상을 담아야 한다 (구조 1.2절)')
    if buffer['activation_depth'] < range_values['output_tensor_max']:
        problems.error(f'buffer.activation_depth {buffer["activation_depth"]} < output_tensor_max '
                       f'{range_values["output_tensor_max"]} : 활성화 버퍼 하나가 층 출력 텐서 최댓값을 담아야 한다 (CA3)')
    if buffer['weight_depth'] < range_values['weights_max']:
        problems.error(f'buffer.weight_depth {buffer["weight_depth"]} < weights_max {range_values["weights_max"]} : '
                       '가중치 버퍼가 가중치 최댓값을 담아야 한다 (CA3, CA6)')

    period = heartbeat['period_us']
    timeout = heartbeat['timeout_us']
    factor = heartbeat['timeout_min_periods']
    if timeout < factor * period:
        problems.error(f'heartbeat.timeout_us {timeout} < timeout_min_periods {factor} × period_us {period} = '
                       f'{factor * period} : 감시 시간 초과는 주기의 {factor}배 이상이어야 한다 (CA11)')
    if (timeout * hardware['clk_sys_hz']) % 1_000_000 != 0:
        problems.error(f'heartbeat.timeout_us {timeout} × clk_sys_hz {hardware["clk_sys_hz"]} : '
                       'clk_sys 사이클 수가 정수가 아니다')
    elif timeout * hardware['clk_sys_hz'] // 1_000_000 > UINT32_MAX:
        problems.error('heartbeat.timeout_us : clk_sys 사이클 수가 32비트를 넘는다')


def check_address_width(problems, addr_width):
    """AXI 주소 폭이 32비트 안인지 본다."""
    if addr_width > 32:
        problems.error(f'레지스터 맵 끝 주소가 32비트를 넘는다 (주소 폭 {addr_width})')


def check_emitted_names(problems, spec):
    """생성물의 상수 이름이 겹치지 않는지 본다 (레지스터 이름 + 필드 이름 같은 조합)."""
    seen = {}
    for group in constant_groups(spec):
        for constant in group[1]:
            if constant.name in seen:
                problems.error(f'생성 상수 이름 {constant.name}이 두 번 나온다 ({seen[constant.name]}, {group[0]})')
            seen[constant.name] = group[0]


# ---------------------------------------------------------------------------
# 사양 읽기 전체
# ---------------------------------------------------------------------------

def load_spec(path):
    """사양 파일을 읽어 (Spec 또는 None, SpecProblems)를 돌려준다.

    형식 오류가 있거나 값 없음 항목이 있으면 Spec은 None이다. 규칙 오류가 있어도 None이다.
    """
    problems = SpecProblems()
    raw = Path(path).read_bytes()
    digest = hashlib.sha256(raw).hexdigest()
    try:
        data = tomllib.loads(raw.decode('utf-8'))
    except UnicodeDecodeError as exc:
        problems.error(f'UTF-8이 아니다 : {exc}')
        return None, problems
    except tomllib.TOMLDecodeError as exc:
        problems.error(f'TOML 문법 : {exc}')
        return None, problems

    parsed = parse_spec(problems, data)
    if problems.errors or problems.pending:
        return None, problems

    spec_parts = {
        'range': parsed.range_values,
        'hardware': parsed.hardware,
        'buffer': parsed.buffer,
        'heartbeat': parsed.heartbeat,
        'derived': derived_values(parsed.range_values),
    }
    check_value_rules(problems, spec_parts)
    descriptor = layout_record(problems, '디스크립터', parsed.descriptor, spec_parts, parsed.codes)
    requant = layout_record(problems, '재양자화 표 항목', parsed.requant, spec_parts, parsed.codes)
    perf_stride_words = next_power_of_two(len(parsed.perf))
    registers = resolve_registers(problems, parsed.registers, spec_parts, parsed.codes, parsed.block_bytes)
    windows = place_windows(problems, parsed.windows, spec_parts, descriptor, requant, perf_stride_words,
                            parsed.block_bytes)
    check_windows(problems, windows, parsed.block_bytes)
    addr_width = address_width(parsed.block_bytes, windows)
    check_address_width(problems, addr_width)
    if problems.errors:
        return None, problems

    spec = Spec(file_name=Path(path).name, digest=digest, hw_id=int(digest[:8], 16),
                range_values=parsed.range_values, hardware=parsed.hardware, buffer=parsed.buffer,
                heartbeat=parsed.heartbeat, derived=spec_parts['derived'], rules=parsed.rules, codes=parsed.codes,
                descriptor=descriptor, requant=requant, perf=parsed.perf, perf_stride_words=perf_stride_words,
                data_width=parsed.data_width, block_bytes=parsed.block_bytes, addr_width=addr_width,
                registers=registers, windows=windows)
    check_emitted_names(problems, spec)
    if problems.errors:
        return None, problems
    return spec, problems




# ---------------------------------------------------------------------------
# 생성물 상수 (세 언어가 같은 목록을 같은 순서로 쓴다)
# ---------------------------------------------------------------------------

@dataclass
class Const:
    """생성물 상수 하나.

    kind : uint (부호 없는 정수), sint (부호 있는 정수), addr (AXI 바이트 주소), word (32비트 값),
           flag (1비트 규칙 상수), bits (width비트 비트 묶음), code (번호 표의 번호),
           typedef (SV 형 선언만. name은 형 이름, type_name은 폭 상수 이름. Python과 C는 건너뛴다)
    width     : bits의 비트 수, code의 번호 폭
    type_name : code의 SV 형 이름, typedef의 폭 상수 이름
    """
    name: str
    value: int
    kind: str
    comment: str
    width: int = 0
    type_name: str = ''


def identity_constants(spec):
    """사양 식별 : 형식 판, 하드웨어 ID."""
    return [
        Const('SPEC_FORMAT_VERSION', FORMAT_VERSION, 'uint', '사양 형식 판'),
        Const('HW_ID_VALUE', spec.hw_id, 'word', 'HW_ID 레지스터 값 : 사양 파일 SHA-256의 앞 32비트'),
    ]


def range_constants(spec):
    """REQ-05 범위 최댓값과 거기서 나온 값 (stride 최댓값과 허용 비트, pad 최댓값)."""
    constants = []
    for key, meaning, basis, _ in RANGE_ITEMS:
        if key == 'stride_set':
            continue
        constants.append(Const(key.upper(), spec.range_values[key], 'uint', f'{meaning} ({basis})'))
    stride_mask = 0
    stride_texts = []
    for stride in spec.range_values['stride_set']:
        stride_mask |= 1 << stride
        stride_texts.append(str(stride))
    stride_max = spec.derived['stride_max']
    constants.append(Const('STRIDE_MAX', stride_max, 'uint', 'stride_set의 최댓값 (CA13)'))
    constants.append(Const('STRIDE_ALLOWED', stride_mask, 'bits',
                           f'비트 s가 1이면 stride s를 받는다 : {{{", ".join(stride_texts)}}} (REQ-05)',
                           width=stride_max + 1))
    constants.append(Const('PAD_MAX', spec.derived['pad_max'], 'uint', 'pad 최댓값 = KERNEL_MAX − 1 (CA13)'))
    constants.append(Const('DESC_TABLE_DEPTH', spec.range_values['layers_max'], 'uint',
                           '디스크립터 표 깊이 = LAYERS_MAX'))
    return constants


def hardware_constants(spec):
    """하드웨어 parameter와 거기서 나온 폭."""
    constants = []
    for key, meaning, basis, _ in HARDWARE_ITEMS:
        constants.append(Const(key.upper(), spec.hardware[key], 'uint', f'{meaning} ({basis})'))
    acc_width = spec.hardware['acc_width']
    constants.append(Const('A_MIN', min_acc_width(spec.range_values['k_max']), 'uint',
                           'A_min = ⌊log2 K_MAX⌋ + 16 (CA9). ACC_WIDTH ≥ A_MIN'))
    constants.append(Const('SHIFT_W', count_width(spec.hardware['shift_max']), 'uint',
                           's 폭 = ⌈log2(SHIFT_MAX + 1)⌉'))
    constants.append(Const('RQ_SUM_W', acc_width + 1 + spec.hardware['mult_width'], 'uint',
                           '재양자화 곱과 반올림 덧셈의 폭 A + 1 + W_M (CA10. SHIFT_MAX ≤ A + 1이라 넘치지 않는다)'))
    return constants


def buffer_constants(spec):
    """버퍼 깊이와 주소 폭."""
    constants = []
    for key, meaning, basis, _ in BUFFER_ITEMS:
        constants.append(Const(key.upper(), spec.buffer[key], 'uint', f'{meaning} ({basis})'))
        address_name = key[:-len('_depth')].upper() + '_ADDR_W'
        constants.append(Const(address_name, index_width(spec.buffer[key]), 'uint',
                               f'{key.upper()}의 주소 폭 = ⌈log2(깊이)⌉'))
    constants.append(Const('DESC_ADDR_W', index_width(spec.range_values['layers_max']), 'uint',
                           '디스크립터 표 번호 폭 = ⌈log2(LAYERS_MAX)⌉'))
    return constants


def heartbeat_constants(spec):
    """heartbeat 주기, 감시 시간 초과와 그 clk_sys 사이클 수."""
    period = spec.heartbeat['period_us']
    timeout = spec.heartbeat['timeout_us']
    cycles = timeout * spec.hardware['clk_sys_hz'] // 1_000_000
    return [
        Const('HB_PERIOD_US', period, 'uint', 'PS heartbeat 주기 (µs, CA11)'),
        Const('HB_TIMEOUT_US', timeout, 'uint', 'heartbeat 감시 시간 초과 (µs, CA11, EX14)'),
        Const('HB_TIMEOUT_MIN_PERIODS', spec.heartbeat['timeout_min_periods'], 'uint',
              '검사 규칙 : HB_TIMEOUT_US ≥ 이 값 × HB_PERIOD_US'),
        Const('HB_TIMEOUT_CYCLES', cycles, 'uint',
              '감시 시간 초과의 clk_sys 사이클 수 = HB_TIMEOUT_US × CLK_SYS_HZ ÷ 10^6'),
        Const('HB_CNT_W', count_width(cycles), 'uint', '감시 카운터 폭 = ⌈log2(HB_TIMEOUT_CYCLES + 1)⌉'),
    ]


def rule_constants(spec):
    """산술·층 규칙 : 규칙마다 1비트 상수(RULE_<키>_<규칙>)와 포화 규칙에서 나온 범위."""
    constants = []
    for key, rule, decision, meaning in RULE_ITEMS:
        name = f'RULE_{key.upper()}_{rule.upper()}'
        constants.append(Const(name, 1, 'flag', f'{decision} : {meaning}'))
    constants.append(Const('SAT_MIN', -128, 'sint', '재양자화 출력 최솟값 (rules.saturation int8, CA9)'))
    constants.append(Const('SAT_MAX', 127, 'sint', '재양자화 출력 최댓값 (rules.saturation int8, CA9)'))
    return constants


def code_constants(spec):
    """번호 표마다 폭, SV 형, 번호."""
    constants = []
    for table in spec.codes:
        width_name = f'{table.prefix}_W'
        constants.append(Const(width_name, table.width, 'uint', f'codes.{table.key} 번호 폭'))
        constants.append(Const(table.sv_type, 0, 'typedef', f'codes.{table.key}', type_name=width_name))
        for name, code, doc in table.entries:
            constants.append(Const(f'{table.prefix}_{name}', code, 'code', doc,
                                   width=table.width, type_name=table.sv_type))
    return constants


def record_constants(prefix, layout, what):
    """디스크립터나 재양자화 표 항목의 워드 수와 필드 배치 (WORD, LSB, W, MASK)와 예약 비트."""
    constants = [
        Const(f'{prefix}_WORDS', layout.words, 'uint', f'{what} 하나의 32비트 워드 수'),
        Const(f'{prefix}_STRIDE_WORDS', layout.stride_words, 'uint',
              f'표에서 {what} 사이 간격 (워드, 2의 거듭제곱)'),
    ]
    for field in layout.fields:
        upper = field.name.upper()
        bit_text = f'워드 {field.word} [{field.lsb + field.width - 1}:{field.lsb}]'
        constants.append(Const(f'{prefix}_{upper}_WORD', field.word, 'uint', f'{field.name} : {field.doc}'))
        constants.append(Const(f'{prefix}_{upper}_LSB', field.lsb, 'uint', bit_text))
        constants.append(Const(f'{prefix}_{upper}_W', field.width, 'uint', field.width_text))
        mask = ((1 << field.width) - 1) << field.lsb
        constants.append(Const(f'{prefix}_{upper}_MASK', mask, 'word', '워드 안 마스크'))
    for word in range(layout.words):
        if layout.reserved_masks[word] != 0:
            constants.append(Const(f'{prefix}_W{word}_RSVD_MASK', layout.reserved_masks[word], 'word',
                                   f'워드 {word}의 예약 비트 (0)'))
    return constants


def perf_constants(spec):
    """층별 성능 카운터의 배치."""
    constants = [
        Const('PERF_ENTRY_WORDS', len(spec.perf), 'uint', '층 하나의 카운터 수 (32비트씩)'),
        Const('PERF_STRIDE_WORDS', spec.perf_stride_words, 'uint', 'PERF 창에서 층 사이 간격 (워드, 2의 거듭제곱)'),
    ]
    for word in range(len(spec.perf)):
        name, doc = spec.perf[word]
        constants.append(Const(f'PERF_{name}_WORD', word, 'uint', doc))
    return constants


def regmap_constants(spec):
    """AXI-Lite 폭, 레지스터 주소와 비트, 창의 시작 주소와 크기."""
    constants = [
        Const('AXI_DATA_W', spec.data_width, 'uint', 'AXI-Lite 데이터 폭 (CA4)'),
        Const('AXI_ADDR_W', spec.addr_width, 'uint', 'AXI-Lite 주소 폭 : 맵 끝 주소를 담는 비트 수'),
        Const('axi_addr_t', 0, 'typedef', 'AXI-Lite 바이트 주소', type_name='AXI_ADDR_W'),
        Const('REG_BLOCK_BYTES', spec.block_bytes, 'uint', '레지스터 구역 크기 (바이트)'),
    ]
    for register in spec.registers:
        constants.append(Const(f'REG_{register.name}', register.offset, 'addr', f'{register.access} : {register.doc}'))
        for field in register.fields:
            base_name = f'{register.name}_{field.name}'
            if field.width_rule == 'flag':
                constants.append(Const(f'{base_name}_BIT', field.lsb, 'uint', f'{field.access} : {field.doc}'))
            else:
                constants.append(Const(f'{base_name}_LSB', field.lsb, 'uint', f'{field.access} : {field.doc}'))
                constants.append(Const(f'{base_name}_W', field.width, 'uint', field.width_text))
            mask = ((1 << field.width) - 1) << field.lsb
            constants.append(Const(f'{base_name}_MASK', mask, 'word', ''))
    for window in spec.windows:
        constants.append(Const(f'WIN_{window.name}_BASE', window.base, 'addr', f'{window.access} : {window.doc}'))
        constants.append(Const(f'WIN_{window.name}_SIZE', window.size, 'uint', '창 크기 (바이트, 2의 거듭제곱)'))
        constants.append(Const(f'WIN_{window.name}_USED', window.used, 'uint',
                               f'사양 값에서 나온 바이트 ({window.size_rule})'))
    return constants


def constant_groups(spec):
    """생성물 세 개가 같은 순서로 내는 상수 묶음 목록 [(제목, [Const])]."""
    return [
        ('사양 식별', identity_constants(spec)),
        ('REQ-05 범위 최댓값', range_constants(spec)),
        ('하드웨어 parameter', hardware_constants(spec)),
        ('온칩 버퍼 깊이와 주소 폭 (CA3)', buffer_constants(spec)),
        ('PS heartbeat (CA11, EX14)', heartbeat_constants(spec)),
        ('산술·층 규칙 (이름과 결정 번호. 정의는 model/ref/README.md 1·2절)', rule_constants(spec)),
        ('번호 : 층 종류, 버퍼, 활성 함수, ERR_INFO 원인', code_constants(spec)),
        ('디스크립터 배치 (층 하나. 구조 1.2절)', record_constants('DESC', spec.descriptor, '디스크립터')),
        ('재양자화 표 항목 배치 (출력 채널 하나. CA8, CA17)', record_constants('RQ', spec.requant, '재양자화 표 항목')),
        ('층별 성능 카운터 (REQ-12)', perf_constants(spec)),
        ('레지스터 맵 (AXI-Lite 바이트 주소. 맵 밖 주소는 SLVERR, EX6)', regmap_constants(spec)),
    ]


# ---------------------------------------------------------------------------
# 생성물 공통
# ---------------------------------------------------------------------------

def header_lines(spec):
    """세 생성물이 같은 뜻으로 싣는 머리 줄 ("do not edit", 사양 파일 이름과 SHA-256)."""
    return [
        '생성 파일 : 직접 고치지 말 것 (do not edit). 사양 파일을 고친 뒤 spec/gen_spec.py로 다시 만든다.',
        f'원본 : {spec.file_name} (SHA-256 {spec.digest})',
        f'형식 판 : {FORMAT_VERSION}',
    ]


def aligned_lines(rows, indent):
    """(선언, 주석) 줄들의 주석 위치를 맞춘다. 주석이 빈 줄은 선언만 쓴다."""
    width = 0
    for declaration, _ in rows:
        width = max(width, len(declaration))
    lines = []
    for declaration, comment in rows:
        if comment:
            lines.append(indent + declaration.ljust(width) + '   ' + comment)
        else:
            lines.append(indent + declaration)
    return lines


def fields_in_word(layout, word):
    """배치 layout에서 워드 word에 든 필드 목록 (사양 순서, LSB부터)."""
    found = []
    for field in layout.fields:
        if field.word == word:
            found.append(field)
    return found


def has_signed_field(layout):
    """부호 있는 필드가 하나라도 있으면 True."""
    for field in layout.fields:
        if field.signed:
            return True
    return False


# ---------------------------------------------------------------------------
# SV 패키지
# ---------------------------------------------------------------------------

def sv_declaration(constant, addr_width):
    """상수 하나의 SV 선언 (주석 없이)."""
    name = constant.name
    value = constant.value
    if constant.kind == 'typedef':
        return f'typedef logic [{constant.type_name}-1:0] {name};'
    if constant.kind == 'uint':
        return f'localparam int unsigned {name} = {value};'
    if constant.kind == 'sint':
        return f'localparam int {name} = {value};'
    if constant.kind == 'code':
        return f"localparam {constant.type_name} {name} = {constant.width}'d{value};"
    if constant.kind == 'addr':
        digits = (addr_width + 3) // 4
        return f"localparam axi_addr_t {name} = {addr_width}'h{value:0{digits}X};"
    if constant.kind == 'word':
        return f"localparam logic [31:0] {name} = 32'h{value:08X};"
    if constant.kind == 'flag':
        return f"localparam bit {name} = 1'b{value};"
    return f"localparam logic [{constant.width - 1}:0] {name} = {constant.width}'b{value:0{constant.width}b};"


def sv_section(title):
    """SV 영역 구분선."""
    return [
        '',
        '   //---------------------------------------------------------',
        f'   // {title}',
        '   //---------------------------------------------------------',
    ]


def sv_struct_lines(type_name, prefix, layout, code_types):
    """packed struct 선언. 첫 멤버가 MSB이므로 마지막 워드의 위 비트부터 적는다.

    워드 w는 구조체 비트 [32 × w + 31 : 32 × w]다. 남는 위 비트는 w<n>_rsvd 멤버(0)다.
    """
    rows = []
    for word in reversed(range(layout.words)):
        members = fields_in_word(layout, word)
        used = 0
        for field in members:
            used += field.width
        if used < WORD_BITS:
            rsvd_width = WORD_BITS - used
            rows.append((f'logic [{rsvd_width - 1}:0] w{word}_rsvd;', f'// 워드 {word} [{WORD_BITS - 1}:{used}] 예약 (0)'))
        for field in reversed(members):
            upper = field.name.upper()
            if field.code_table:
                member_type = code_types[field.code_table]
            elif field.signed:
                member_type = f'logic signed [{prefix}_{upper}_W-1:0]'
            else:
                member_type = f'logic [{prefix}_{upper}_W-1:0]'
            bits = f'[{field.lsb + field.width - 1}:{field.lsb}]'
            rows.append((f'{member_type} {field.name};', f'// 워드 {word} {bits} {field.doc}'))
    lines = ['   typedef struct packed {']
    lines += aligned_lines(rows, '      ')
    lines.append(f'   }} {type_name};')
    return lines


def render_sv(spec):
    """SV 패키지 accel_spec_pkg.sv의 내용."""
    lines = [
        '//------------------------------------------------------------',
        f'// {SV_PACKAGE} : 가속기 단일 사양에서 만든 상수, 형, 디스크립터·재양자화 표 구조체',
        '//------------------------------------------------------------',
    ]
    for line in header_lines(spec):
        lines.append('// ' + line)
    lines += [
        '// 쓰는 곳 : 코어 RTL과 TB가 import한다. 같은 값이 accel_spec.py(Python)와 accel_spec.h(C)에 있다.',
        '// 사양 SHA-256 전체 : SPEC_SHA256',
        '//------------------------------------------------------------',
        '`timescale 1ns/1ps',
        '',
        f'package {SV_PACKAGE};',
    ]
    lines += sv_section('사양 파일 SHA-256 (256비트)')
    lines.append(f"   localparam logic [255:0] SPEC_SHA256 = 256'h{spec.digest};")
    for title, constants in constant_groups(spec):
        lines += sv_section(title)
        rows = []
        for constant in constants:
            comment = ''
            if constant.comment:
                comment = '// ' + constant.comment
            rows.append((sv_declaration(constant, spec.addr_width), comment))
        lines += aligned_lines(rows, '   ')
    code_types = {}
    for table in spec.codes:
        code_types[table.key] = table.sv_type
    lines += sv_section('디스크립터 구조체 desc_t : 비트 [32 × w + 31 : 32 × w]가 워드 w')
    lines += sv_struct_lines('desc_t', 'DESC', spec.descriptor, code_types)
    lines += sv_section('재양자화 표 항목 구조체 rq_entry_t : 비트 [32 × w + 31 : 32 × w]가 워드 w')
    lines += sv_struct_lines('rq_entry_t', 'RQ', spec.requant, code_types)
    lines += ['', f'endpackage : {SV_PACKAGE}', '']
    return '\n'.join(lines)


# ---------------------------------------------------------------------------
# Python 모듈
# ---------------------------------------------------------------------------

def python_value(constant, addr_width):
    """상수 하나의 Python 값 글자."""
    if constant.kind == 'addr':
        digits = (addr_width + 3) // 4
        return f'0x{constant.value:0{digits}X}'
    if constant.kind == 'word':
        return f'0x{constant.value:08X}'
    if constant.kind == 'bits':
        return f'0b{constant.value:0{constant.width}b}'
    return str(constant.value)


def python_record_lines(class_name, prefix, layout, what, encode_name, decode_name):
    """Python dataclass 하나와 인코딩·디코딩 함수 (필드마다 한 줄씩 풀어 쓴다)."""
    lines = ['', '', '@dataclass(frozen=True)', f'class {class_name}:',
             f'    """{what} 하나. 필드 순서는 사양에 적은 순서다."""']
    rows = []
    for field in layout.fields:
        rows.append((f'    {field.name}: int', f'# {field.doc}'))
    lines += aligned_lines(rows, '')

    lines += ['', '', f'def {encode_name}(record):',
              f'    """{class_name} 하나를 32비트 워드 {prefix}_WORDS개의 목록으로 바꾼다. 필드 값이 폭 밖이면 ValueError."""',
              f'    words = [0] * {prefix}_WORDS']
    for field in layout.fields:
        upper = field.name.upper()
        if field.signed:
            check = f"_signed_bits('{field.name}', record.{field.name}, {prefix}_{upper}_W)"
        else:
            check = f"_unsigned_bits('{field.name}', record.{field.name}, {prefix}_{upper}_W)"
        lines.append(f'    words[{prefix}_{upper}_WORD] |= {check} << {prefix}_{upper}_LSB')
    lines.append('    return words')

    lines += ['', '', f'def {decode_name}(words):',
              f'    """32비트 워드 {prefix}_WORDS개를 {class_name}로 바꾼다. 워드 수가 다르거나 예약 비트가 0이 아니면 ValueError."""',
              f"    _check_words('{what}', words, {prefix}_WORDS)"]
    for word in range(layout.words):
        if layout.reserved_masks[word] != 0:
            lines.append(f"    _check_reserved('{what} 워드 {word}', words[{word}], {prefix}_W{word}_RSVD_MASK)")
    lines.append(f'    return {class_name}(')
    for field in layout.fields:
        upper = field.name.upper()
        getter = '_get_signed' if field.signed else '_get_unsigned'
        lines.append(f'        {field.name}={getter}(words[{prefix}_{upper}_WORD], {prefix}_{upper}_LSB, {prefix}_{upper}_W),')
    lines.append('    )')
    return lines


PYTHON_HELPERS = '''

def _unsigned_bits(name, value, width):
    """value가 width비트 부호 없는 범위 안이면 그대로 돌려주고, 아니면 ValueError."""
    if isinstance(value, bool) or not isinstance(value, int):
        raise ValueError(f'{name} {value!r} : 정수여야 한다')
    if value < 0 or value > (1 << width) - 1:
        raise ValueError(f'{name} {value} : {width}비트 부호 없는 범위 0 ~ {(1 << width) - 1} 밖')
    return value


def _signed_bits(name, value, width):
    """value가 width비트 부호 있는 범위 안이면 그 폭의 2의 보수 비트를 돌려주고, 아니면 ValueError."""
    if isinstance(value, bool) or not isinstance(value, int):
        raise ValueError(f'{name} {value!r} : 정수여야 한다')
    low = -(1 << (width - 1))
    high = (1 << (width - 1)) - 1
    if value < low or value > high:
        raise ValueError(f'{name} {value} : {width}비트 부호 있는 범위 {low} ~ {high} 밖')
    return value & ((1 << width) - 1)


def _get_unsigned(word, lsb, width):
    """워드의 비트 [lsb + width − 1 : lsb]를 부호 없는 값으로 꺼낸다."""
    return (word >> lsb) & ((1 << width) - 1)


def _get_signed(word, lsb, width):
    """워드의 비트 [lsb + width − 1 : lsb]를 그 폭의 2의 보수로 읽는다."""
    raw = _get_unsigned(word, lsb, width)
    if raw >> (width - 1):
        return raw - (1 << width)
    return raw


def _check_words(what, words, count):
    """워드 목록이 count개이고 모두 32비트 부호 없는 정수인지 본다. 아니면 ValueError."""
    if len(words) != count:
        raise ValueError(f'{what} : 워드 {len(words)}개 — {count}개여야 한다')
    for index in range(count):
        word = words[index]
        if isinstance(word, bool) or not isinstance(word, int) or word < 0 or word > 0xFFFFFFFF:
            raise ValueError(f'{what} 워드 {index} : {word!r}는 32비트 부호 없는 정수가 아니다')


def _check_reserved(what, word, mask):
    """예약 비트(mask)가 모두 0인지 본다. 아니면 ValueError."""
    if word & mask:
        raise ValueError(f'{what} : 예약 비트 {word & mask:#010x}가 0이 아니다')
'''


def render_python(spec):
    """Python 모듈 accel_spec.py의 내용."""
    lines = ['"""가속기 단일 사양에서 만든 상수와 디스크립터·재양자화 표 항목의 인코딩·디코딩.', '']
    lines += header_lines(spec)
    lines += [
        '같은 값이 accel_spec_pkg.sv(SV)와 accel_spec.h(C)에 있다.',
        '"""',
        'from dataclasses import dataclass',
        '',
        '',
        '# 사양 파일 SHA-256',
        f"SPEC_SHA256 = '{spec.digest}'",
    ]
    for title, constants in constant_groups(spec):
        lines += ['', f'# {title}']
        rows = []
        for constant in constants:
            if constant.kind == 'typedef':
                continue
            comment = ''
            if constant.comment:
                comment = '# ' + constant.comment
            rows.append((f'{constant.name} = {python_value(constant, spec.addr_width)}', comment))
        lines += aligned_lines(rows, '')

    lines += ['', '# stride 집합 (REQ-05, CA13)']
    stride_texts = []
    for stride in spec.range_values['stride_set']:
        stride_texts.append(str(stride))
    if len(stride_texts) == 1:
        lines.append(f'STRIDE_SET = ({stride_texts[0]},)')
    else:
        lines.append(f'STRIDE_SET = ({", ".join(stride_texts)})')

    lines += ['', '# 산술·층 규칙 이름과 결정 번호']
    rows = []
    for key, rule, decision, meaning in RULE_ITEMS:
        rows.append((f"RULE_{key.upper()} = '{rule}'", f'# {meaning}'))
        rows.append((f"RULE_{key.upper()}_DECISION = '{decision}'", ''))
    lines += aligned_lines(rows, '')

    lines += ['', '# 레지스터 이름 → access (ro 읽기 전용, rw 읽기·쓰기, w1c 1을 써서 지움, wo 쓰기 전용)',
              'REGISTER_ACCESS = {']
    for register in spec.registers:
        lines.append(f"    '{register.name}': '{register.access}',")
    lines += ['}', '', '# 창 이름 → access', 'WINDOW_ACCESS = {']
    for window in spec.windows:
        lines.append(f"    '{window.name}': '{window.access}',")
    lines.append('}')

    lines += PYTHON_HELPERS.split('\n')
    lines += python_record_lines('Descriptor', 'DESC', spec.descriptor, '디스크립터',
                                 'encode_descriptor', 'decode_descriptor')
    lines += python_record_lines('RequantEntry', 'RQ', spec.requant, '재양자화 표 항목',
                                 'encode_requant_entry', 'decode_requant_entry')
    lines.append('')
    return '\n'.join(lines)


# ---------------------------------------------------------------------------
# C 헤더
# ---------------------------------------------------------------------------

def c_value(constant, addr_width):
    """상수 하나의 C 값 글자 (부호 없는 값은 u를 붙인다)."""
    if constant.kind == 'sint':
        return f'({constant.value})'
    if constant.kind == 'addr':
        digits = (addr_width + 3) // 4
        return f'0x{constant.value:0{digits}x}u'
    if constant.kind == 'word':
        return f'0x{constant.value:08x}u'
    if constant.kind == 'bits':
        return f'0x{constant.value:x}u'
    return f'{constant.value}u'


def c_record_lines(type_name, prefix, layout, what, function_prefix):
    """C 구조체 하나와 inline 인코딩·디코딩 함수 (필드마다 풀어 쓴다)."""
    c_prefix = C_PREFIX + prefix
    lines = ['', f'/* {what} 하나. 필드 배치는 {c_prefix}_<필드>_WORD, _LSB, _W, _MASK */', 'typedef struct {']
    rows = []
    for field in layout.fields:
        if field.signed:
            rows.append((f'int32_t {field.name};', f'/* {field.doc} */'))
        else:
            rows.append((f'uint32_t {field.name};', f'/* {field.doc} */'))
    lines += aligned_lines(rows, '    ')
    lines.append(f'}} {type_name};')

    lines += ['', f'/* record를 32비트 워드 {c_prefix}_WORDS개로 바꾼다. 필드 값이 폭 밖이면 -1, 아니면 0 */',
              f'static inline int {function_prefix}_encode(const {type_name} *record, uint32_t *words)',
              '{',
              '    uint32_t index;',
              '']
    for field in layout.fields:
        upper = field.name.upper()
        if field.width >= WORD_BITS:
            continue
        if field.signed:
            low = -(1 << (field.width - 1))
            high = (1 << (field.width - 1)) - 1
            lines += [f'    if (record->{field.name} < ({low}) || record->{field.name} > {high}) {{',
                      '        return -1;',
                      '    }']
        else:
            lines += [f'    if (record->{field.name} > ({c_prefix}_{upper}_MASK >> {c_prefix}_{upper}_LSB)) {{',
                      '        return -1;',
                      '    }']
    lines += [f'    for (index = 0u; index < {c_prefix}_WORDS; index++) {{',
              '        words[index] = 0u;',
              '    }']
    for field in layout.fields:
        upper = field.name.upper()
        if field.signed:
            value = f'((uint32_t)record->{field.name} & ({c_prefix}_{upper}_MASK >> {c_prefix}_{upper}_LSB))'
        else:
            value = f'record->{field.name}'
        lines.append(f'    words[{c_prefix}_{upper}_WORD] |= {value} << {c_prefix}_{upper}_LSB;')
    lines += ['    return 0;', '}']

    lines += ['', f'/* 32비트 워드 {c_prefix}_WORDS개를 record로 바꾼다. 예약 비트가 0이 아니면 -1, 아니면 0 */',
              f'static inline int {function_prefix}_decode(const uint32_t *words, {type_name} *record)',
              '{']
    if has_signed_field(layout):
        lines += ['    uint32_t raw;', '']
    for word in range(layout.words):
        if layout.reserved_masks[word] != 0:
            lines += [f'    if ((words[{word}] & {c_prefix}_W{word}_RSVD_MASK) != 0u) {{',
                      '        return -1;',
                      '    }']
    for field in layout.fields:
        upper = field.name.upper()
        extract = f'(words[{c_prefix}_{upper}_WORD] & {c_prefix}_{upper}_MASK) >> {c_prefix}_{upper}_LSB'
        if field.signed:
            sign_bit = 1 << (field.width - 1)
            modulus = 1 << field.width
            lines += [f'    raw = {extract};',
                      f'    if ((raw & 0x{sign_bit:08x}u) != 0u) {{',
                      f'        record->{field.name} = (int32_t)((int64_t)raw - INT64_C({modulus}));',
                      '    }',
                      '    else {',
                      f'        record->{field.name} = (int32_t)raw;',
                      '    }']
        else:
            lines.append(f'    record->{field.name} = {extract};')
    lines += ['    return 0;', '}']
    return lines


def render_c(spec):
    """C 헤더 accel_spec.h의 내용."""
    lines = ['/*', f' * {C_FILE} : 가속기 단일 사양에서 만든 상수, 레지스터 주소와 비트 마스크,',
             ' *                디스크립터·재양자화 표 항목 구조체와 inline 인코딩·디코딩']
    for line in header_lines(spec):
        lines.append(' * ' + line)
    lines += [' * 같은 값이 accel_spec_pkg.sv(SV)와 accel_spec.py(Python)에 있다.',
              ' */',
              f'#ifndef {C_GUARD}',
              f'#define {C_GUARD}',
              '',
              '#include <stdint.h>',
              '',
              '/* 사양 파일 SHA-256 */',
              f'#define {C_PREFIX}SPEC_SHA256 "{spec.digest}"']
    for title, constants in constant_groups(spec):
        lines += ['', f'/* {title} */']
        rows = []
        for constant in constants:
            if constant.kind == 'typedef':
                continue
            comment = ''
            if constant.comment:
                comment = f'/* {constant.comment} */'
            rows.append((f'#define {C_PREFIX}{constant.name} {c_value(constant, spec.addr_width)}', comment))
        lines += aligned_lines(rows, '')
    lines += c_record_lines('accel_desc_t', 'DESC', spec.descriptor, '디스크립터 (층 하나)', 'accel_desc')
    lines += c_record_lines('accel_rq_entry_t', 'RQ', spec.requant, '재양자화 표 항목 (출력 채널 하나)',
                            'accel_rq_entry')
    lines += ['', f'#endif /* {C_GUARD} */', '']
    return '\n'.join(lines)


# ---------------------------------------------------------------------------
# 쓰기와 확인
# ---------------------------------------------------------------------------

def render_all(spec):
    """생성물 세 개의 {파일 이름: 내용}."""
    return {
        SV_FILE: render_sv(spec),
        PY_FILE: render_python(spec),
        C_FILE: render_c(spec),
    }


def write_outputs(out_dir, rendered):
    """생성물 세 개를 out_dir에 쓴다(폴더가 없으면 만든다). 다른 파일은 건드리지 않는다."""
    out_dir.mkdir(parents=True, exist_ok=True)
    for name in OUTPUT_FILES:
        with open(out_dir / name, 'w', encoding='utf-8', newline='\n') as handle:
            handle.write(rendered[name])


def compare_outputs(check_dir, rendered):
    """check_dir의 생성물이 rendered와 같은지 본다. 다른 점 목록을 돌려준다 (같으면 빈 목록)."""
    differences = []
    for name in OUTPUT_FILES:
        path = check_dir / name
        if not path.is_file():
            differences.append(f'{name} : 없다')
            continue
        current = path.read_bytes()
        expected = rendered[name].encode('utf-8')
        if current != expected:
            differences.append(f'{name} : 사양에서 다시 만든 것과 다르다 ({first_difference(current, expected)})')
    return differences


def first_difference(current, expected):
    """두 바이트 열이 처음 다른 줄 번호를 글로 돌려준다."""
    current_lines = current.split(b'\n')
    expected_lines = expected.split(b'\n')
    count = min(len(current_lines), len(expected_lines))
    for index in range(count):
        if current_lines[index] != expected_lines[index]:
            return f'{index + 1}번째 줄부터'
    return f'줄 수 {len(current_lines)} ≠ {len(expected_lines)}'


def print_problems(problems):
    """오류와 값 없음 목록을 표준 오류로 낸다."""
    for message in problems.errors:
        print(f'사양 오류 : {message}', file=sys.stderr)
    if problems.pending:
        print(f'값 없음 {len(problems.pending)}개 (값을 채운 뒤 다시 실행한다) :', file=sys.stderr)
        for item in problems.pending:
            print(f'  {item.path} : {item.meaning} : {item.mark}', file=sys.stderr)


def main(argv=None):
    """명령줄 진입점. 종료 코드를 돌려준다 (모듈 머리의 표)."""
    parser = argparse.ArgumentParser(description='가속기 단일 사양에서 SV 패키지, Python 모듈, C 헤더를 만든다 (1-2).')
    parser.add_argument('--spec', required=True, help='사양 파일 (TOML)')
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--out', help='생성물 세 개를 쓸 폴더')
    mode.add_argument('--check', help='생성물이 사양에서 다시 만든 것과 같은지 볼 폴더')
    try:
        args = parser.parse_args(argv)
    except SystemExit as exc:
        return exc.code if isinstance(exc.code, int) else EXIT_USAGE

    spec_path = Path(args.spec)
    if not spec_path.is_file():
        print(f'사용법 오류 : 사양 파일 {args.spec}이 없다', file=sys.stderr)
        return EXIT_USAGE
    target = Path(args.out if args.out else args.check)
    if target.exists() and not target.is_dir():
        print(f'사용법 오류 : {target}가 폴더가 아니다', file=sys.stderr)
        return EXIT_USAGE
    # 생성물 이름에 파일이 아닌 것(폴더 등)이 있으면 세 파일 가운데 일부만 쓰고 멈출 수 있다. 쓰기 전에 거부한다
    for name in OUTPUT_FILES:
        output_path = target / name
        if output_path.exists() and not output_path.is_file():
            print(f'사용법 오류 : {output_path}가 파일이 아니다', file=sys.stderr)
            return EXIT_USAGE

    spec, problems = load_spec(spec_path)
    print_problems(problems)
    if problems.errors:
        print(f'사양 오류 {len(problems.errors)}건. 아무것도 쓰지 않았다.', file=sys.stderr)
        return EXIT_SPEC_ERROR
    if problems.pending:
        print('값이 빠진 사양이다. 아무것도 쓰지 않았다.', file=sys.stderr)
        return EXIT_PENDING

    rendered = render_all(spec)
    if args.out:
        write_outputs(target, rendered)
        for name in OUTPUT_FILES:
            print(f'썼다 : {target / name}')
        print(f'HW_ID {spec.hw_id:#010x}, 사양 SHA-256 {spec.digest}')
        return EXIT_OK

    differences = compare_outputs(target, rendered)
    if differences:
        for difference in differences:
            print(f'다름 : {target / difference}', file=sys.stderr)
        print(f'생성물 확인 실패 {len(differences)}건. python3 -B spec/gen_spec.py --spec {args.spec} --out {args.check}'
              ' 로 다시 만든다.', file=sys.stderr)
        return EXIT_CHECK_DIFF
    print(f'생성물 확인 통과 : {target}의 {len(OUTPUT_FILES)}개가 {spec.file_name}에서 다시 만든 것과 같다')
    return EXIT_OK


if __name__ == '__main__':
    sys.exit(main())

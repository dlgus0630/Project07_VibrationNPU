#!/usr/bin/env python3
"""v2 코어 이식성 검사 : RTL 파일에서 이식성 규칙 위반을 찾는다.

    python3 -B flow/lint/check_portability.py [옵션] 경로...

경로는 RTL 파일이나 폴더다(폴더는 아래의 *.sv를 모두, 이름 순서로). TB 파일은 넣지 않는다.
위반은 "파일:줄: 규칙번호 설명" 한 줄씩 표준 출력에 내고, 건수 요약은 표준 오류에 낸다.

검사 세 가지 (규칙 표와 근거 문서 절은 같은 폴더의 README.md 2절) :
    글자 검사   L01 ~ L19. 늘 돈다. 주석과 문자열을 뺀 글에서 찾는다(L13만 주석을 본다).
    구조 검사   Y01 ~ Y05. --yosys일 때. Yosys + slang으로 읽고 hierarchy, proc, 래치 셀, check, synth를 본다.
    린트        V01 ~ V02. --verilator일 때. verilator --lint-only -Wall의 경고와 오류를 한 줄씩 옮긴다.

범위 (--scope) :
    core   코어 RTL. 모든 규칙을 본다 (기본값).
    shell  FPGA·ASIC 셸 RTL. 범위가 "RTL 전체"인 규칙만 본다.

종료 코드 :
    0  위반 없음
    1  위반 있음
    2  사용법 오류 (경로 없음, 설정 파일 오류, --yosys에 --top 없음, 도구 없음 등)

구조 검사와 린트의 로그와 중간 파일은 build/lint/run_*/ 에 남는다 (build/는 Git 제외).
"""
from pathlib import Path
from typing import NamedTuple
import argparse
import fnmatch
import json
import re
import shutil
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'flow' / 'common'))
import sim_runner  # noqa: E402  도구 실행(execute)을 다른 실행기와 같이 쓴다

# 도구 위치 : 저장소 밖 ~/tools (설치 기록 ~/tools/INSTALLED.txt). 여기에 없으면 PATH에서 찾는다.
OSS_BIN = Path.home() / 'tools/oss-cad-suite-20261211/oss-cad-suite/bin'

# 도구 한 번의 벽시계 제한 (초)
TOOL_S = 120

# 클럭 이름의 기본 패턴 : 이름에 clk가 들어간 신호 (대소문자 무시)
DEFAULT_CLOCK_PATTERN = 'clk'

# 방향 키워드 (포트 선언)
DIRECTIONS = {'input', 'output', 'inout', 'ref'}

# 변수 선언의 기본 형 키워드 (L17)
BUILTIN_TYPES = {
    'logic', 'reg', 'bit', 'wire', 'tri', 'uwire', 'byte', 'shortint', 'int', 'longint', 'integer',
}

# SystemVerilog 예약어 (IEEE 1800-2017 부록 B). 이름(신호, 형, 모듈)과 키워드를 가를 때 쓴다.
KEYWORDS = {
    'accept_on', 'alias', 'always', 'always_comb', 'always_ff', 'always_latch', 'and', 'assert',
    'assign', 'assume', 'automatic', 'before', 'begin', 'bind', 'bins', 'binsof', 'bit', 'break',
    'buf', 'bufif0', 'bufif1', 'byte', 'case', 'casex', 'casez', 'cell', 'chandle', 'checker',
    'class', 'clocking', 'cmos', 'config', 'const', 'constraint', 'context', 'continue', 'cover',
    'covergroup', 'coverpoint', 'cross', 'deassign', 'default', 'defparam', 'design', 'disable',
    'dist', 'do', 'edge', 'else', 'end', 'endcase', 'endchecker', 'endclass', 'endclocking',
    'endconfig', 'endfunction', 'endgenerate', 'endgroup', 'endinterface', 'endmodule',
    'endpackage', 'endprimitive', 'endprogram', 'endproperty', 'endspecify', 'endsequence',
    'endtable', 'endtask', 'enum', 'event', 'eventually', 'expect', 'export', 'extends', 'extern',
    'final', 'first_match', 'for', 'force', 'foreach', 'forever', 'fork', 'forkjoin', 'function',
    'generate', 'genvar', 'global', 'highz0', 'highz1', 'if', 'iff', 'ifnone', 'ignore_bins',
    'illegal_bins', 'implements', 'implies', 'import', 'incdir', 'include', 'initial', 'inout',
    'input', 'inside', 'instance', 'int', 'integer', 'interconnect', 'interface', 'intersect',
    'join', 'join_any', 'join_none', 'large', 'let', 'liblist', 'library', 'local', 'localparam',
    'logic', 'longint', 'macromodule', 'matches', 'medium', 'modport', 'module', 'nand',
    'negedge', 'nettype', 'new', 'nexttime', 'nmos', 'nor', 'noshowcancelled', 'not', 'notif0',
    'notif1', 'null', 'or', 'output', 'package', 'packed', 'parameter', 'pmos', 'posedge',
    'primitive', 'priority', 'program', 'property', 'protected', 'pull0', 'pull1', 'pulldown',
    'pullup', 'pulsestyle_ondetect', 'pulsestyle_onevent', 'pure', 'rand', 'randc', 'randcase',
    'randsequence', 'rcmos', 'real', 'realtime', 'ref', 'reg', 'reject_on', 'release', 'repeat',
    'restrict', 'return', 'rnmos', 'rpmos', 'rtran', 'rtranif0', 'rtranif1', 's_always',
    's_eventually', 's_nexttime', 's_until', 's_until_with', 'scalared', 'sequence', 'shortint',
    'shortreal', 'showcancelled', 'signed', 'small', 'soft', 'solve', 'specify', 'specparam',
    'static', 'string', 'strong', 'strong0', 'strong1', 'struct', 'super', 'supply0', 'supply1',
    'sync_accept_on', 'sync_reject_on', 'table', 'tagged', 'task', 'this', 'throughout', 'time',
    'timeprecision', 'timeunit', 'tran', 'tranif0', 'tranif1', 'tri', 'tri0', 'tri1', 'triand',
    'trior', 'trireg', 'type', 'typedef', 'union', 'unique', 'unique0', 'unsigned', 'until',
    'until_with', 'untyped', 'use', 'uwire', 'var', 'vectored', 'virtual', 'void', 'wait',
    'wait_order', 'wand', 'weak', 'weak0', 'weak1', 'while', 'wildcard', 'wire', 'with', 'within',
    'wor', 'xnor', 'xor',
}

# L01 : 제조사(Xilinx 7 시리즈·UltraScale) primitive 이름. 인스턴스 자리에 올 때만 본다.
VENDOR_PRIMITIVE_RE = re.compile(r'''
    ^(?:
        RAMB\d+\w*   | RAM\d+[MXS]\w*  | ROM\d+X\d+\w*                       # 블록·분산 메모리
      | DSP48\w*     | DSP58\w*                                             # DSP
      | BUFG\w*      | BUFH\w*         | BUFR | BUFIO\w* | BUFMR\w*         # 클럭 버퍼
      | IBUF\w*      | OBUF\w*         | IOBUF\w*                           # 입출력 버퍼
      | IDDR\w*      | ODDR\w*         | IDELAY\w* | ODELAY\w*              # 입출력 레지스터·지연
      | ISERDES\w*   | OSERDES\w*
      | FD[RCPS]E    | LD[CP]E?                                             # 플립플롭·래치
      | LUT[1-6](?:_2|_D|_L)?        | CARRY[48]  | MUXF[789]               # LUT·캐리·MUX
      | SRL16E?      | SRLC16E         | SRLC32E                            # 시프트 레지스터
      | MMCM\w*      | PLLE\d\w*                                            # 클럭 생성
      | STARTUPE\d   | XADC | PS7 | PS8 | BSCANE\d | ICAPE\d                # 그 밖의 hard block
    )$''', re.X)

# L01 : Vivado IP 카탈로그의 기본 인스턴스 이름 (<IP 이름>_<번호>). 인스턴스 자리에 올 때만 본다.
VENDOR_IP_RE = re.compile(r'''
    ^(?:
        (?:clk_wiz | blk_mem_gen | dist_mem_gen | fifo_generator | mult_gen | div_gen | cordic
          | xfft | ila | vio | processing_system7 | proc_sys_reset | axi_\w+)_\d+
      | xbip_\w+
    )$''', re.X)

# L18 : 클럭 이름 앞뒤에 오면 게이팅으로 의심하는 연산자
GATING_OPERATORS = {'&', '|', '^', '~', '!', '&&', '||', '~&', '~|', '~^', '^~', '?'}

# 토큰 : 공백, 컴파일러 지시어, 수, 이름(키워드와 $시스템 함수 포함), 기호. re.X라서 # 기호는 \#로 쓴다.
TOKEN_RE = re.compile(r'''
    (?P<space>\s+)
  | (?P<backtick>`[A-Za-z_][A-Za-z0-9_]*)
  | (?P<number>(?:\d[\d_]*\s*)?'[sS]?[bBoOdDhH]\s*[0-9a-fA-FxXzZ?_]+
              | '[01xXzZ](?![A-Za-z0-9_])
              | \d[\d_]*(?:\.\d+)?)
  | (?P<ident>[A-Za-z_$][A-Za-z0-9_$]*)
  | (?P<op>\|->|\|=>|\#\#|===|!==|<<<|>>>|<=|>=|==|!=|&&|\|\||<<|>>|~&|~\||~\^|\^~|::|\*\*|\+:|-:|.)
''', re.X)


class UsageError(Exception):
    """사용법 오류 (종료 코드 2)."""


class Token(NamedTuple):
    """글자 검사의 토큰 하나."""
    kind: str      # 'backtick' ` 로 시작하는 컴파일러 지시어, 'number' 수, 'ident' 이름·키워드, 'op' 기호
    text: str      # 토큰 글
    line: int      # 줄 번호 (1부터)
    formal: bool   # True = FORMAL을 정의했을 때만 컴파일되는 구역 (`ifdef FORMAL 안 등)


class Comment(NamedTuple):
    """주석 하나."""
    line: int      # 주석이 시작하는 줄
    text: str      # 여는 기호(// 또는 /*) 바로 뒤부터의 글


class Source(NamedTuple):
    """읽어서 나눈 RTL 파일 하나."""
    path: str                # 명령줄에 준 모양 그대로의 경로 (위반 줄에 쓴다)
    code: str                # 주석과 문자열을 공백으로 바꾼 글 (줄 바꿈은 그대로라 줄 번호가 같다)
    code_with_strings: str   # 주석만 공백으로 바꾼 글 (L11의 DPI import "DPI-C"를 보려고)
    comments: list           # Comment 목록 (L13)
    tokens: list             # Token 목록 (조건부 컴파일 지시어와 그 매크로 이름은 빠짐)


class Violation(NamedTuple):
    """위반 하나. 출력 줄은 "path:line: rule message"."""
    path: str
    line: int
    rule: str
    message: str


class Settings(NamedTuple):
    """검사 설정 (명령줄과 설정 파일을 합친 것)."""
    scope: str               # 'core' 또는 'shell'
    memory_allow: list       # (기준 폴더, 패턴) 목록. 메모리 배열 선언을 둘 수 있는 파일 (L17)
    memory_wrappers: list    # 구조 검사에서 blackbox로 읽고 셀로 허용하는 모듈 이름 (Y04)
    clock_re: re.Pattern     # 클럭 이름 패턴 (L18)
    top: str | None          # 최상위 모듈 (--yosys에 필요, --verilator에는 선택)


#------------------------------------------------------------
# 파일 읽기 : 주석·문자열 나누기, 토큰, FORMAL 구역
#------------------------------------------------------------
def split_comments_and_strings(text):
    """글을 한 글자씩 읽어 주석과 문자열을 나눈다. 돌려주는 값 : (code, code_with_strings, comments)

    code는 주석과 문자열(따옴표 포함)을, code_with_strings는 주석만 공백으로 바꾼다. 줄 바꿈은 그대로 둔다.
    문자열 안의 // 와 /* 는 주석이 아니고, 주석 안의 따옴표는 문자열이 아니다.
    """
    code = []
    code_with_strings = []
    comments = []
    line = 1
    i = 0
    length = len(text)
    while i < length:
        char = text[i]
        pair = text[i:i + 2]

        # 한 줄 주석 : 줄 끝까지
        if pair == '//':
            end = text.find('\n', i)
            if end < 0:
                end = length
            comments.append(Comment(line, text[i + 2:end]))
            blank = ' ' * (end - i)
            code.append(blank)
            code_with_strings.append(blank)
            i = end
            continue

        # 여러 줄 주석 : */ 까지. 줄 바꿈은 남긴다.
        if pair == '/*':
            end = text.find('*/', i + 2)
            end = length if end < 0 else end + 2
            comments.append(Comment(line, text[i + 2:end]))
            blank = blank_keep_newlines(text[i:end])
            code.append(blank)
            code_with_strings.append(blank)
            line += text.count('\n', i, end)
            i = end
            continue

        # 문자열 : 닫는 따옴표까지 (\" 는 건너뜀)
        if char == '"':
            end = i + 1
            while end < length and text[end] != '"' and text[end] != '\n':
                end += 2 if text[end] == '\\' else 1
            end = min(end + 1, length)
            code.append(blank_keep_newlines(text[i:end]))
            code_with_strings.append(text[i:end])
            line += text.count('\n', i, end)
            i = end
            continue

        code.append(char)
        code_with_strings.append(char)
        if char == '\n':
            line += 1
        i += 1
    return ''.join(code), ''.join(code_with_strings), comments


def blank_keep_newlines(text):
    """줄 바꿈은 두고 나머지 글자를 모두 공백으로 바꾼다."""
    return re.sub(r'[^\n]', ' ', text)


class ConditionalBranch:
    """`ifdef·`ifndef 묶음 하나에서 지금 가지의 상태."""

    def __init__(self, requires_formal, after_ifndef_formal):
        self.requires_formal = requires_formal          # 지금 가지는 FORMAL이 정의돼야 컴파일됨
        self.after_ifndef_formal = after_ifndef_formal  # 앞 가지에 `ifndef FORMAL이 있었음


def tokenize(code):
    """주석·문자열을 뺀 글을 토큰으로 나누고, 토큰마다 FORMAL 구역인지 적는다.

    조건부 컴파일 지시어(`ifdef, `ifndef, `elsif, `else, `endif)와 그 매크로 이름은 토큰 목록에 넣지 않는다.
    FORMAL 구역 : 중첩된 가지 가운데 하나라도 "FORMAL이 정의돼야 컴파일되는" 가지인 곳.
        `ifdef FORMAL 의 첫 가지, `elsif FORMAL 가지, `ifndef FORMAL 의 `else·`elsif 가지가 그렇다.
        `ifdef FORMAL 의 `else 가지와 `ifndef FORMAL 의 첫 가지는 FORMAL 구역이 아니다.
    """
    tokens = []
    stack = []
    line = 1
    waiting_macro = None   # 'ifdef', 'ifndef', 'elsif' 다음에 올 매크로 이름을 기다리는 중
    for match in TOKEN_RE.finditer(code):
        kind = match.lastgroup
        text = match.group()
        start_line = line
        line += text.count('\n')
        if kind == 'space':
            continue

        # 조건부 컴파일 지시어 다음의 매크로 이름
        if waiting_macro is not None and kind == 'ident':
            is_formal = text == 'FORMAL'
            if waiting_macro == 'ifdef':
                stack.append(ConditionalBranch(is_formal, False))
            elif waiting_macro == 'ifndef':
                stack.append(ConditionalBranch(False, is_formal))
            elif stack:
                branch = stack[-1]
                branch.requires_formal = is_formal or branch.after_ifndef_formal
            waiting_macro = None
            continue

        # 조건부 컴파일 지시어
        if kind == 'backtick' and text in ('`ifdef', '`ifndef', '`elsif'):
            waiting_macro = text[1:]
            continue
        if kind == 'backtick' and text == '`else':
            if stack:
                branch = stack[-1]
                branch.requires_formal = branch.after_ifndef_formal
            continue
        if kind == 'backtick' and text == '`endif':
            if stack:
                stack.pop()
            continue

        in_formal = False
        for branch in stack:
            if branch.requires_formal:
                in_formal = True
        tokens.append(Token(kind, text, start_line, in_formal))
    return tokens


def read_source(path):
    """RTL 파일 하나를 읽어 Source로 만든다."""
    text = Path(path).read_text(encoding='utf-8', errors='replace')
    code, code_with_strings, comments = split_comments_and_strings(text)
    return Source(path=str(path), code=code, code_with_strings=code_with_strings,
                  comments=comments, tokens=tokenize(code))


def line_of(text, offset):
    """글의 offset 위치가 몇째 줄인지 (1부터)."""
    return text.count('\n', 0, offset) + 1


#------------------------------------------------------------
# 토큰 도우미
#------------------------------------------------------------
def token_text(tokens, index):
    """index 자리의 토큰 글. 범위 밖이면 빈 글."""
    if 0 <= index < len(tokens):
        return tokens[index].text
    return ''


def is_name(token):
    """키워드가 아닌 이름(신호, 형, 모듈, 인스턴스)인지."""
    return token.kind == 'ident' and token.text not in KEYWORDS and not token.text.startswith('$')


def matching_close(tokens, index):
    """tokens[index]의 여는 괄호 ( [ { 에 맞는 닫는 괄호의 자리. 못 찾으면 마지막 토큰 자리."""
    pairs = {'(': ')', '[': ']', '{': '}'}
    opening = tokens[index].text
    closing = pairs[opening]
    depth = 0
    for position in range(index, len(tokens)):
        text = tokens[position].text
        if text == opening:
            depth += 1
        elif text == closing:
            depth -= 1
            if depth == 0:
                return position
    return len(tokens) - 1


def matching_open_backward(tokens, index):
    """tokens[index]의 닫는 괄호 ] 에 맞는 여는 괄호 [ 의 자리. 못 찾으면 -1."""
    depth = 0
    for position in range(index, -1, -1):
        text = tokens[position].text
        if text == ']':
            depth += 1
        elif text == '[':
            depth -= 1
            if depth == 0:
                return position
    return -1


def split_items(tokens, start, end):
    """tokens[start:end]를 괄호 밖의 쉼표로 나눈다. 돌려주는 값 : (시작, 끝) 목록 (끝은 포함하지 않음)."""
    items = []
    depth = 0
    item_start = start
    for position in range(start, end):
        text = tokens[position].text
        if text in ('(', '[', '{'):
            depth += 1
        elif text in (')', ']', '}'):
            depth -= 1
        elif text == ',' and depth == 0:
            items.append((item_start, position))
            item_start = position + 1
    items.append((item_start, end))
    return items


def declared_name_index(tokens, start, end):
    """선언 한 항목(tokens[start:end])에서 선언하는 이름의 자리. 없으면 None.

    괄호 밖의 이름 가운데 = 앞의 마지막 것이다. 예 : input logic [7:0] values [4] → values
    """
    depth = 0
    name_index = None
    for position in range(start, end):
        token = tokens[position]
        if token.text in ('(', '[', '{'):
            depth += 1
        elif token.text in (')', ']', '}'):
            depth -= 1
        elif token.text == '=' and depth == 0:
            break
        elif depth == 0 and is_name(token):
            name_index = position
    return name_index


def module_port_lists(tokens):
    """ANSI 모듈 머리의 포트 목록 자리. 돌려주는 값 : (여는 괄호 자리, 닫는 괄호 자리) 목록.

    module 이름 [import 패키지::*;] [#( parameter … )] ( 포트 … ); 의 마지막 괄호다.
    """
    port_lists = []
    for index, token in enumerate(tokens):
        if token.text not in ('module', 'macromodule'):
            continue
        position = index + 1
        if token_text(tokens, position) in ('automatic', 'static'):
            position += 1
        position += 1                                   # 모듈 이름
        while token_text(tokens, position) == 'import':  # 모듈 머리 import 문
            while position < len(tokens) and tokens[position].text != ';':
                position += 1
            position += 1
        if token_text(tokens, position) == '#' and token_text(tokens, position + 1) == '(':
            position = matching_close(tokens, position + 1) + 1
        if token_text(tokens, position) == '(':
            port_lists.append((position, matching_close(tokens, position)))
    return port_lists


def inside_function_or_task(tokens):
    """토큰마다 function·task 몸통 안인지 (True/False 목록).

    import "DPI-C" function … ; 같은 선언(몸통 없음)은 앞의 세 토큰에 import·export·extern·pure가 있어 뺀다.
    """
    inside = []
    depth = 0
    for index, token in enumerate(tokens):
        if token.text in ('function', 'task'):
            prototype = False
            for back in range(max(0, index - 3), index):
                if tokens[back].text in ('import', 'export', 'extern', 'pure'):
                    prototype = True
            if not prototype:
                depth += 1
        elif token.text in ('endfunction', 'endtask'):
            depth = max(0, depth - 1)
        inside.append(depth > 0)
    return inside


def follows_header_import(tokens, index):
    """tokens[index] 바로 앞이 모듈 머리의 import 문(module 이름 import 패키지::*; 꼴)인지."""
    position = index - 1
    seen_import = False
    while token_text(tokens, position) == ';':
        back = position - 1
        while back >= 0 and tokens[back].text not in (';', 'import'):
            back -= 1
        if back < 0 or tokens[back].text != 'import':
            return False
        seen_import = True
        position = back - 1
    if not seen_import or position < 1:
        return False
    return is_name(tokens[position]) and tokens[position - 1].text in ('module', 'macromodule')


def is_parameter_hash(tokens, index):
    """tokens[index]의 # 이 parameter 목록 #( 인지 (지연이 아님).

    #( 앞이 이름(모듈 이름이나 인스턴스의 모듈 형)이거나, 모듈 머리 import 문이면 parameter 목록이다.
    """
    if token_text(tokens, index + 1) != '(':
        return False
    if index >= 1 and is_name(tokens[index - 1]):
        return True
    return follows_header_import(tokens, index)


def unpacked_variable_names(tokens):
    """이름 뒤에 unpacked 차원이 있는 변수 선언의 이름 자리 목록 (L17).

    "형 [signed] [packed 차원] 이름 [unpacked 차원]" 꼴이고, 형 앞이 문장 경계(; begin end generate,
    begin : 이름표)인 것만 본다. 형은 기본 형 키워드나 이름(사용자 형, 패키지::형)이다.
    포트(앞이 input 등), parameter·localparam, typedef, 대입(mem[a] <= …)은 여기 들지 않는다.
    """
    boundaries = {';', 'begin', 'end', 'generate', 'endgenerate', 'endfunction', 'endtask'}
    qualifiers = {'var', 'static', 'automatic', 'const'}
    names = []
    for index, token in enumerate(tokens):
        if not is_name(token) or token_text(tokens, index + 1) != '[':
            continue

        # 이름 앞을 거꾸로 : packed 차원과 signed·unsigned를 건너뛴다
        position = index - 1
        while position >= 0 and tokens[position].text in (']', 'signed', 'unsigned'):
            if tokens[position].text == ']':
                position = matching_open_backward(tokens, position)
            position -= 1
        if position < 0:
            continue

        # 형 : 기본 형 키워드이거나 이름 (패키지::형이면 패키지 이름까지)
        type_token = tokens[position]
        if type_token.text not in BUILTIN_TYPES and not is_name(type_token):
            continue
        if token_text(tokens, position - 1) == '::':
            position -= 2
        position -= 1
        while position >= 0 and tokens[position].text in qualifiers:
            position -= 1

        # 형 앞이 문장 경계인지 (파일 맨 앞, 경계 토큰, begin·end 뒤의 이름표)
        if position < 0:
            names.append(index)
            continue
        after_label = False
        if position >= 2 and is_name(tokens[position]):
            after_label = tokens[position - 1].text == ':' and tokens[position - 2].text in ('begin', 'end')
        if tokens[position].text in boundaries or after_label:
            names.append(index)
    return names


def is_clock_name(token, settings):
    """클럭 이름 패턴(--clock-pattern)에 맞는 이름인지."""
    return is_name(token) and settings.clock_re.search(token.text) is not None


def allowed_for_memory(path, settings):
    """메모리 배열 허용 목록(--memory-allow, memory_allow)에 든 파일인지.

    패턴에 / 가 없으면 파일 이름과, 있으면 기준 폴더(명령줄은 현재 폴더, 설정 파일은 그 파일의 폴더)에서
    본 경로와 glob으로 비교한다.
    """
    resolved = Path(path).resolve()
    for base, pattern in settings.memory_allow:
        if '/' not in pattern:
            if fnmatch.fnmatchcase(resolved.name, pattern):
                return True
        elif fnmatch.fnmatchcase(str(resolved), str((base / pattern).resolve())):
            return True
    return False


#------------------------------------------------------------
# 글자 검사 규칙 : 규칙마다 함수 하나 (README 2절 표의 순서)
#------------------------------------------------------------
def check_l01_vendor_primitive(source):
    """L01 (코어) : 제조사 primitive·IP 인스턴스. 이름 다음이 #( 이거나 인스턴스 이름이면 인스턴스로 본다."""
    found = []
    tokens = source.tokens
    for index, token in enumerate(tokens):
        if token.kind != 'ident':
            continue
        if not VENDOR_PRIMITIVE_RE.match(token.text) and not VENDOR_IP_RE.match(token.text):
            continue
        following = tokens[index + 1] if index + 1 < len(tokens) else None
        if following is None:
            continue
        if following.text == '#' or is_name(following):
            found.append(Violation(source.path, token.line, 'L01',
                                   f'제조사 primitive·IP 인스턴스 {token.text} : 코어에 쓰지 않는다'))
    return found


def check_l02_xpm(source):
    """L02 (코어) : xpm_ 로 시작하는 Xilinx 매크로 이름."""
    found = []
    for token in source.tokens:
        if token.kind == 'ident' and token.text.startswith('xpm_'):
            found.append(Violation(source.path, token.line, 'L02',
                                   f'Xilinx 매크로 {token.text} : 코어에 쓰지 않는다'))
    return found


def check_l03_attribute(source):
    """L03 (코어) : (* … *) 속성. @(*) 와 (*) 는 속성이 아니다."""
    found = []
    code = source.code
    for match in re.finditer(r'\(\*', code):
        after = code[match.end():].lstrip()
        if after.startswith(')'):
            continue
        before = code[:match.start()].rstrip()
        if before.endswith('@'):
            continue
        name_match = re.match(r'[A-Za-z_]\w*', after)
        name = name_match.group() if name_match else ''
        found.append(Violation(source.path, line_of(code, match.start()), 'L03',
                               f'속성 (* {name} … *) : FPGA 전용 속성은 RTL 밖 XDC로 붙인다'))
    return found


def check_l04_default_nettype(source):
    """L04 (RTL 전체) : `default_nettype 지시어."""
    found = []
    for token in source.tokens:
        if token.kind == 'backtick' and token.text == '`default_nettype':
            found.append(Violation(source.path, token.line, 'L04',
                                   '`default_nettype : 쓰지 않는다 (선언하지 않은 net은 린트의 IMPLICIT로 잡는다)'))
    return found


def check_l05_interface(source):
    """L05 (RTL 전체) : interface, modport 키워드와, 모듈 머리의 인터페이스 포트(인터페이스.modport 이름)."""
    found = []
    tokens = source.tokens
    for token in tokens:
        if token.kind == 'ident' and token.text in ('interface', 'modport'):
            found.append(Violation(source.path, token.line, 'L05',
                                   f'{token.text} : 쓰지 않는다 (안쪽 연결은 구조체 포트로)'))

    # 포트 형이 "인터페이스.modport"인 포트 : 항목 안 괄호 밖에 . 이 있다
    for open_index, close_index in module_port_lists(tokens):
        for start, end in split_items(tokens, open_index + 1, close_index):
            depth = 0
            for position in range(start, end):
                text = tokens[position].text
                if text in ('(', '[', '{'):
                    depth += 1
                elif text in (')', ']', '}'):
                    depth -= 1
                elif text == '.' and depth == 0:
                    found.append(Violation(source.path, tokens[position].line, 'L05',
                                           '인터페이스 포트 (인터페이스.modport) : 쓰지 않는다'))
                    break
    return found


def check_l06_unique_priority(source):
    """L06 (RTL 전체) : unique, unique0, priority (case와 if 모두)."""
    found = []
    tokens = source.tokens
    for index, token in enumerate(tokens):
        if token.kind == 'ident' and token.text in ('unique', 'unique0', 'priority'):
            following = token_text(tokens, index + 1)
            found.append(Violation(source.path, token.line, 'L06',
                                   f'{token.text} {following} : 쓰지 않는다 (default를 둔 보통 case로)'))
    return found


def check_l07_x_value(source):
    """L07 (RTL 전체) : 'x 대입과 x 자리가 든 수 (8'hxx, 1'bx 등)."""
    found = []
    for token in source.tokens:
        if token.kind != 'number' or "'" not in token.text:
            continue
        digits = re.sub(r"^.*'[sS]?[bBoOdDhH]?", '', token.text)
        if 'x' in digits or 'X' in digits:
            found.append(Violation(source.path, token.line, 'L07',
                                   f"X 값 {token.text} : 'x는 대입하지 않는다"))
    return found


def check_l08_initial(source):
    """L08 (RTL 전체) : FORMAL 구역 밖의 initial."""
    found = []
    for token in source.tokens:
        if token.kind == 'ident' and token.text == 'initial' and not token.formal:
            found.append(Violation(source.path, token.line, 'L08',
                                   'initial : `ifdef FORMAL 구역 안에서만 쓴다 (초기값은 리셋이나 적재로)'))
    return found


def check_l09_delay(source):
    """L09 (RTL 전체) : # 지연. parameter 목록 #( 는 뺀다. ## (사이클 지연)은 L14가 본다."""
    found = []
    tokens = source.tokens
    for index, token in enumerate(tokens):
        if token.kind != 'op' or token.text != '#':
            continue
        if is_parameter_hash(tokens, index):
            continue
        following = token_text(tokens, index + 1)
        found.append(Violation(source.path, token.line, 'L09',
                               f'# 지연 #{following} : 쓰지 않는다'))
    return found


def check_l10_always_latch(source):
    """L10 (RTL 전체) : always_latch."""
    found = []
    for token in source.tokens:
        if token.kind == 'ident' and token.text == 'always_latch':
            found.append(Violation(source.path, token.line, 'L10',
                                   'always_latch : 래치를 만들지 않는다'))
    return found


def check_l11_class_string_real(source):
    """L11 (RTL 전체) : class, string, real, shortreal, realtime, DPI import·export."""
    found = []
    for token in source.tokens:
        if token.kind == 'ident' and token.text in ('class', 'string', 'real', 'shortreal', 'realtime'):
            found.append(Violation(source.path, token.line, 'L11',
                                   f'{token.text} : 코어 RTL에 쓰지 않는다'))

    # DPI : 따옴표 안의 "DPI"를 보아야 하므로 문자열을 남긴 글에서 찾는다.
    #       import·export 자체는 문자열 밖(code에도 남은 글)이어야 한다.
    text = source.code_with_strings
    for match in re.finditer(r'\b(import|export)\s+"DPI', text):
        keyword = match.group(1)
        if source.code[match.start():match.start() + len(keyword)] != keyword:
            continue
        found.append(Violation(source.path, line_of(text, match.start()), 'L11',
                               f'DPI {keyword} : 코어 RTL에 쓰지 않는다'))
    return found


def check_l12_readmem(source):
    """L12 (코어) : $readmemh, $readmemb."""
    found = []
    for token in source.tokens:
        if token.kind == 'ident' and token.text in ('$readmemh', '$readmemb'):
            found.append(Violation(source.path, token.line, 'L12',
                                   f'{token.text} : ROM을 초기화하지 않는다 (가중치는 실행 중에 받는다)'))
    return found


def check_l13_verilator_comment(source):
    """L13 (RTL 전체) : 낱말 verilator로 시작하는 주석 (대소문자 무시).

    Verilator는 // 나 /* 바로 뒤(공백 다음)가 verilator인 주석을 지시 주석으로 읽는다.
    """
    found = []
    for comment in source.comments:
        if comment.text.lstrip().lower().startswith('verilator'):
            found.append(Violation(source.path, comment.line, 'L13',
                                   '주석이 낱말 verilator로 시작함 : Verilator가 지시 주석으로 읽는다'))
    return found


def check_l14_concurrent_assertion(source):
    """L14 (RTL 전체) : 동시 assertion의 함의 |->, |=> 와 사이클 지연 ## (FORMAL 구역 안도 본다)."""
    found = []
    for token in source.tokens:
        if token.kind == 'op' and token.text in ('|->', '|=>', '##'):
            found.append(Violation(source.path, token.line, 'L14',
                                   f'동시 assertion {token.text} : 즉시 assert와 $past로 쓴다'))
    return found


def check_l15_unpacked_port(source):
    """L15 (RTL 전체) : unpacked 배열 포트. ANSI 모듈 머리와 몸통의 포트 선언(input … ;)을 본다."""
    found = []
    tokens = source.tokens
    port_items = []

    # ANSI 모듈 머리 : 포트 목록을 쉼표로 나눈 항목마다
    for open_index, close_index in module_port_lists(tokens):
        port_items += split_items(tokens, open_index + 1, close_index)

    # 몸통의 포트 선언 : ; 뒤에 오는 방향 키워드부터 다음 ; 까지 (function·task 안은 뺀다)
    in_routine = inside_function_or_task(tokens)
    for index, token in enumerate(tokens):
        if token.text not in DIRECTIONS or in_routine[index] or token_text(tokens, index - 1) != ';':
            continue
        end = index
        while end < len(tokens) and tokens[end].text != ';':
            end += 1
        port_items += split_items(tokens, index, end)

    for start, end in port_items:
        name_index = declared_name_index(tokens, start, end)
        if name_index is not None and token_text(tokens, name_index + 1) == '[':
            name = tokens[name_index]
            found.append(Violation(source.path, name.line, 'L15',
                                   f'unpacked 배열 포트 {name.text} : packed 2차원으로 쓴다'))
    return found


def check_l16_signed_cast(source):
    """L16 (RTL 전체) : $signed(, $unsigned(."""
    found = []
    for token in source.tokens:
        if token.kind == 'ident' and token.text in ('$signed', '$unsigned'):
            found.append(Violation(source.path, token.line, 'L16',
                                   f'{token.text} : 신호와 상수를 signed로 선언하고, 폭은 크기 캐스트로'))
    return found


def check_l17_memory_array(source, settings):
    """L17 (코어) : 메모리 배열 선언(unpacked 차원이 있는 변수). 허용 목록 파일과 FORMAL 구역은 뺀다."""
    found = []
    if allowed_for_memory(source.path, settings):
        return found
    for index in unpacked_variable_names(source.tokens):
        name = source.tokens[index]
        if name.formal:
            continue
        found.append(Violation(source.path, name.line, 'L17',
                               f'메모리 배열 {name.text} : 메모리 래퍼와 허용한 작은 FIFO 밖에서 선언하지 않는다'))
    return found


def check_l18_clock_gating(source, settings):
    """L18 (코어) : 클럭 게이팅 의심. FORMAL 구역은 뺀다.

    (가) assign 오른쪽에 클럭 이름이 있다 (클럭을 다른 신호로 넘김)
    (나) 클럭 이름 바로 앞이나 뒤에 논리 연산자(& | ^ ~ ! && || ~& ~| ~^ ^~ ?)가 있다
    한 토큰은 한 번만 낸다.
    """
    found = []
    tokens = source.tokens
    reported = set()

    # (가) assign 문의 = 뒤부터 ; 앞까지
    for index, token in enumerate(tokens):
        if token.text != 'assign' or token.formal:
            continue
        position = index + 1
        while position < len(tokens) and tokens[position].text != '=':
            position += 1
        while position < len(tokens) and tokens[position].text != ';':
            if is_clock_name(tokens[position], settings) and position not in reported:
                reported.add(position)
                found.append(Violation(source.path, tokens[position].line, 'L18',
                                       f'assign 오른쪽에 클럭 {tokens[position].text} : '
                                       f'클럭을 다른 신호로 넘기지 않는다 (게이팅 대신 enable)'))
            position += 1

    # (나) 클럭 이름 앞뒤의 논리 연산자
    for index, token in enumerate(tokens):
        if index in reported or token.formal or not is_clock_name(token, settings):
            continue
        before = token_text(tokens, index - 1)
        after = token_text(tokens, index + 1)
        if before in GATING_OPERATORS or after in GATING_OPERATORS:
            reported.add(index)
            found.append(Violation(source.path, token.line, 'L18',
                                   f'클럭 {token.text}에 논리 연산 : 클럭을 게이팅하지 않는다 (게이팅 대신 enable)'))
    return found


def check_l19_plain_always(source):
    """L19 (RTL 전체) : FORMAL 구역 밖의 always (always_ff·always_comb를 쓴다)."""
    found = []
    for token in source.tokens:
        if token.kind == 'ident' and token.text == 'always' and not token.formal:
            found.append(Violation(source.path, token.line, 'L19',
                                   'always : FORMAL 구역 밖에서는 always_ff·always_comb로 쓴다'))
    return found


def check_text(source, settings):
    """글자 검사 규칙을 차례로 돌린다. 범위가 "코어"인 규칙은 --scope core일 때만 돈다."""
    core = settings.scope == 'core'
    found = []
    if core:
        found += check_l01_vendor_primitive(source)
        found += check_l02_xpm(source)
        found += check_l03_attribute(source)
    found += check_l04_default_nettype(source)
    found += check_l05_interface(source)
    found += check_l06_unique_priority(source)
    found += check_l07_x_value(source)
    found += check_l08_initial(source)
    found += check_l09_delay(source)
    found += check_l10_always_latch(source)
    found += check_l11_class_string_real(source)
    if core:
        found += check_l12_readmem(source)
    found += check_l13_verilator_comment(source)
    found += check_l14_concurrent_assertion(source)
    found += check_l15_unpacked_port(source)
    found += check_l16_signed_cast(source)
    if core:
        found += check_l17_memory_array(source, settings)
        found += check_l18_clock_gating(source, settings)
    found += check_l19_plain_always(source)
    return found


#------------------------------------------------------------
# 구조 검사 (--yosys) : Yosys + slang
#------------------------------------------------------------
def find_tool(name):
    """도구 실행 파일. OSS CAD Suite 폴더에 없으면 PATH에서 찾는다. 없으면 None."""
    candidate = OSS_BIN / name
    if candidate.is_file():
        return candidate
    found = shutil.which(name)
    return Path(found) if found else None


def first_source_location(text):
    """Yosys 글에서 첫 소스 위치(파일:줄). 'source: a.sv:4.10-4.16' 이나 'a.sv:4' 꼴. 없으면 None."""
    match = re.search(r'([^\s|:]+\.s?v[h]?):(\d+)', text)
    if match is None:
        return None
    return match.group(1), int(match.group(2))


def cell_location(cell):
    """write_json 셀의 src 속성에서 (파일, 줄). 없으면 None."""
    source = cell.get('attributes', {}).get('src', '')
    return first_source_location(source)


def yosys_script(paths, settings, folder):
    """구조 검사 Yosys 스크립트 글.

    read_slang : --empty-blackboxes로 빈 모듈(제조사 primitive 껍데기 등)은 blackbox로 남겨 Y04가 보게 하고,
                 메모리 래퍼는 --blackboxed-module로 내용을 읽지 않는다.
    proc 뒤 JSON은 래치 셀의 소스 위치를, synth 뒤 JSON은 셀 형식 목록을 읽으려고 남긴다.
    """
    read = ['read_slang', '--empty-blackboxes']
    for module in settings.memory_wrappers:
        read += ['--blackboxed-module', module]
    read += ['--top', settings.top] + [str(path) for path in paths]
    lines = [
        ' '.join(read),
        f'hierarchy -check -top {settings.top}',
        'proc',
        f'write_json {folder / "after_proc.json"}',
        'select -assert-none t:$dlatch t:$adlatch t:$dlatchsr',
        'check -assert',
        f'synth -flatten -top {settings.top}',
        f'write_json {folder / "after_synth.json"}',
    ]
    return '\n'.join(lines) + '\n'


def log_location(log, line_index):
    """위치가 없는 도구 메시지는 로그 파일의 그 줄을 위치로 쓴다."""
    return str(log), line_index + 1


def yosys_latch_violations(folder):
    """Y02 : proc 뒤 JSON에서 래치 셀($dlatch, $adlatch, $dlatchsr)마다 위반 한 줄."""
    found = []
    design = json.loads((folder / 'after_proc.json').read_text(encoding='utf-8'))
    for module_name, module in design.get('modules', {}).items():
        for cell_name, cell in module.get('cells', {}).items():
            if cell.get('type') not in ('$dlatch', '$adlatch', '$dlatchsr'):
                continue
            location = cell_location(cell) or (str(folder / 'after_proc.json'), 1)
            found.append(Violation(location[0], location[1], 'Y02',
                                   f'래치 셀 {cell["type"]} ({module_name}) : 래치를 만들지 않는다'))
    return found


def yosys_check_violations(lines, log):
    """Y03 : check -assert가 낸 Warning 묶음마다 위반 한 줄. 위치는 묶음의 첫 소스 위치."""
    found = []
    start = 0
    for index, line in enumerate(lines):
        if 'Executing CHECK pass' in line:
            start = index
    block = []
    block_line = 0
    for index in range(start, len(lines)):
        line = lines[index]
        if line.startswith('Warning:') or line.startswith('ERROR:'):
            if block:
                found.append(check_block_violation(block, block_line, log))
            block = [line] if line.startswith('Warning:') else []
            block_line = index
        elif block and line.startswith(' '):
            block.append(line)
    return found


def check_block_violation(block, block_line, log):
    """check의 Warning 묶음 하나를 위반으로. logic loop는 always_comb 래치일 수 있다고 덧붙인다."""
    message = block[0][len('Warning:'):].strip().rstrip(':')
    if 'logic loop' in message:
        message += ' (조합 되먹임 : always_comb에서 값을 주지 않는 경로가 있는 래치일 수 있다)'
    location = first_source_location('\n'.join(block)) or log_location(log, block_line)
    return Violation(location[0], location[1], 'Y03', 'check : ' + message)


def yosys_cell_violations(folder, settings):
    """Y04 : synth 뒤 셀 가운데 Yosys 내부 셀($로 시작)이 아니고 메모리 래퍼도 아닌 것."""
    found = []
    design = json.loads((folder / 'after_synth.json').read_text(encoding='utf-8'))
    for module_name, module in design.get('modules', {}).items():
        if module.get('attributes', {}).get('blackbox'):
            continue
        for cell_name, cell in module.get('cells', {}).items():
            cell_type = cell.get('type', '')
            if cell_type.startswith('$') or cell_type in settings.memory_wrappers:
                continue
            location = cell_location(cell) or (str(folder / 'after_synth.json'), 1)
            found.append(Violation(location[0], location[1], 'Y04',
                                   f'정의 없는 셀 {cell_type} ({module_name}.{cell_name}) : '
                                   f'메모리 래퍼 밖에서 쓰지 않는다'))
    return found


def yosys_error_violations(lines, log):
    """Y01 : 읽기·hierarchy 오류. slang 진단(파일:줄: ERROR:)과 hierarchy의 ERROR 줄."""
    found = []
    for index, line in enumerate(lines):
        slang = re.match(r'^(\S+?):(\d+): ERROR: (.*)$', line)
        if slang:
            found.append(Violation(slang.group(1), int(slang.group(2)), 'Y01', '읽기 오류 : ' + slang.group(3)))
        elif line.startswith('ERROR: Module') or 'is not part of the design' in line:
            location = log_location(log, index)
            found.append(Violation(location[0], location[1], 'Y01', 'hierarchy : ' + line[len('ERROR:'):].strip()))
    return found


def run_yosys(paths, settings, folder):
    """구조 검사. Yosys가 처음 실패한 단계의 위반을 돌려준다 (그 뒤 단계는 돌지 않는다).

    단계와 규칙 : 읽기·hierarchy Y01 → proc 뒤 래치 셀 Y02 → check -assert Y03 → synth 뒤 셀 형식 Y04.
    그 밖의 실패(시간 초과, 알 수 없는 ERROR)는 Y05다.
    """
    yosys = find_tool('yosys')
    script = folder / 'portability.ys'
    script.write_text(yosys_script(paths, settings, folder), encoding='utf-8')
    log = folder / 'yosys.log'
    result = sim_runner.execute([yosys, '-m', 'slang', '-s', script], Path.cwd(), log, TOOL_S)
    lines = result['output'].splitlines()

    if result['timed_out']:
        return [Violation(str(log), 1, 'Y05', f'yosys : 벽시계 제한 {TOOL_S} s를 넘김')]
    if result['returncode'] == 0:
        return yosys_cell_violations(folder, settings)

    error_index = len(lines) - 1
    for index, line in enumerate(lines):
        if line.startswith('ERROR:'):
            error_index = index
            break
    error_line = lines[error_index] if lines else ''

    if 'selection is not empty' in error_line:
        return yosys_latch_violations(folder)
    if "problems in 'check -assert'" in error_line:
        return yosys_check_violations(lines, log)
    found = yosys_error_violations(lines, log)
    if found:
        return found
    location = log_location(log, error_index)
    return [Violation(location[0], location[1], 'Y05', 'yosys : ' + error_line.strip())]


#------------------------------------------------------------
# 린트 (--verilator)
#------------------------------------------------------------
def run_verilator(paths, settings, folder):
    """verilator --lint-only -Wall의 경고(V01)와 오류(V02)를 한 줄씩 위반으로 옮긴다.

    -Wno-fatal : 경고가 있어도 종료 코드로 오류와 섞이지 않게 한다. 위치가 없는 오류는 로그의 줄을 쓰고,
    "Exiting due to" 요약 줄은 옮기지 않는다.
    """
    verilator = find_tool('verilator')
    command = [verilator, '--lint-only', '-Wall', '-Wno-fatal', '--Mdir', folder / 'obj_dir']
    if settings.top:
        command += ['--top-module', settings.top]
    command += [str(path) for path in paths]
    log = folder / 'verilator.log'
    result = sim_runner.execute(command, Path.cwd(), log, TOOL_S)
    if result['timed_out']:
        return [Violation(str(log), 1, 'V02', f'verilator : 벽시계 제한 {TOOL_S} s를 넘김')]

    found = []
    for index, line in enumerate(result['output'].splitlines()):
        match = re.match(r'^%(Warning|Error)(?:-([A-Z0-9_]+))?: (.*)$', line)
        if match is None:
            continue
        rule = 'V01' if match.group(1) == 'Warning' else 'V02'
        code = match.group(2) or match.group(1).upper()
        rest = match.group(3)
        located = re.match(r'^(\S+?):(\d+):(?:\d+:)? (.*)$', rest)
        if located:
            found.append(Violation(located.group(1), int(located.group(2)), rule, f'{code} : {located.group(3)}'))
        elif not rest.startswith('Exiting due to'):
            location = log_location(log, index)
            found.append(Violation(location[0], location[1], rule, f'{code} : {rest}'))
    return found


#------------------------------------------------------------
# 명령줄과 설정 파일
#------------------------------------------------------------
def read_config(path):
    """설정 파일을 읽는다. 줄마다 "키 값", # 뒤는 주석. 돌려주는 값 : dict(키 → 값 목록)

    키 : memory_allow (파일 패턴), memory_wrapper (모듈 이름), clock_pattern (정규식, 마지막 것을 씀)
    """
    config_path = Path(path)
    if not config_path.is_file():
        raise UsageError(f'설정 파일이 없다 : {path}')
    values = {'memory_allow': [], 'memory_wrapper': [], 'clock_pattern': []}
    for number, raw in enumerate(config_path.read_text(encoding='utf-8').splitlines(), start=1):
        line = raw.split('#', 1)[0].strip()
        if not line:
            continue
        parts = line.split(None, 1)
        if len(parts) != 2 or parts[0] not in values:
            raise UsageError(f'{path}:{number}: 알 수 없는 설정 줄 "{raw.strip()}" '
                             f'(키는 memory_allow, memory_wrapper, clock_pattern)')
        values[parts[0]].append(parts[1].strip())
    return values


def collect_paths(arguments):
    """명령줄 경로를 파일 목록으로. 폴더는 아래의 *.sv를 이름 순서로. 없는 경로는 사용법 오류."""
    paths = []
    for argument in arguments:
        path = Path(argument)
        if path.is_dir():
            paths += sorted(path.rglob('*.sv'))
        elif path.is_file():
            paths.append(path)
        else:
            raise UsageError(f'경로가 없다 : {argument}')
    if not paths:
        raise UsageError('검사할 .sv 파일이 없다')
    return paths


def make_settings(arguments):
    """명령줄 인자와 설정 파일을 합쳐 Settings를 만든다."""
    memory_allow = []
    memory_wrappers = []
    clock_pattern = DEFAULT_CLOCK_PATTERN

    if arguments.config:
        config = read_config(arguments.config)
        base = Path(arguments.config).resolve().parent
        for pattern in config['memory_allow']:
            memory_allow.append((base, pattern))
        memory_wrappers += config['memory_wrapper']
        if config['clock_pattern']:
            clock_pattern = config['clock_pattern'][-1]

    for pattern in arguments.memory_allow:
        memory_allow.append((Path.cwd(), pattern))
    memory_wrappers += arguments.memory_wrapper
    if arguments.clock_pattern is not None:
        clock_pattern = arguments.clock_pattern

    try:
        clock_re = re.compile(clock_pattern, re.IGNORECASE)
    except re.error as error:
        raise UsageError(f'클럭 이름 패턴이 정규식이 아니다 : {clock_pattern} ({error})')

    return Settings(scope=arguments.scope, memory_allow=memory_allow, memory_wrappers=memory_wrappers,
                    clock_re=clock_re, top=arguments.top)


def parse_arguments(argv):
    """명령줄 인자. argparse의 사용법 오류는 종료 코드 2로 끝난다."""
    parser = argparse.ArgumentParser(
        description='v2 코어 이식성 검사 (규칙 표는 flow/lint/README.md 2절)')
    parser.add_argument('paths', nargs='+', help='RTL 파일이나 폴더 (폴더는 아래의 *.sv)')
    parser.add_argument('--scope', choices=('core', 'shell'), default='core',
                        help='core = 모든 규칙 (기본값), shell = 범위가 "RTL 전체"인 규칙만')
    parser.add_argument('--config', help='설정 파일 (README 4절)')
    parser.add_argument('--memory-allow', action='append', default=[], metavar='PATTERN',
                        help='메모리 배열을 둘 수 있는 파일 (파일 이름이나 경로 glob, 여러 번)')
    parser.add_argument('--memory-wrapper', action='append', default=[], metavar='MODULE',
                        help='구조 검사에서 blackbox로 읽고 셀로 허용하는 메모리 래퍼 모듈 (여러 번)')
    parser.add_argument('--clock-pattern', default=None, metavar='REGEX',
                        help=f'클럭 이름 정규식, 대소문자 무시 (기본값 {DEFAULT_CLOCK_PATTERN})')
    parser.add_argument('--top', help='최상위 모듈 (--yosys에 필요)')
    parser.add_argument('--yosys', action='store_true', help='구조 검사 (Yosys + slang)를 더 한다')
    parser.add_argument('--verilator', action='store_true', help='린트 (verilator --lint-only -Wall)를 더 한다')
    parser.add_argument('--build-dir', default=None,
                        help='구조 검사·린트 로그 폴더 (기본값 build/lint/run_*)')
    return parser.parse_args(argv)


def new_build_folder(arguments):
    """구조 검사·린트의 로그 폴더. --build-dir가 없으면 build/lint/ 아래에 새 run_* 폴더."""
    if arguments.build_dir:
        folder = Path(arguments.build_dir)
        folder.mkdir(parents=True, exist_ok=True)
        return folder.resolve()
    parent = ROOT / 'build' / 'lint'
    parent.mkdir(parents=True, exist_ok=True)
    return Path(tempfile.mkdtemp(prefix='run_', dir=parent))


def with_given_paths(found, paths):
    """도구(slang, Verilator)가 고쳐 낸 경로(현재 폴더 기준 상대 경로 등)를 명령줄에 준 모양으로 되돌린다.

    같은 파일인지는 현재 폴더에서 푼 절대 경로로 본다. 입력 파일이 아닌 경로(로그 파일 등)는 그대로 둔다.
    """
    given = {}
    for path in paths:
        given[Path(path).resolve()] = str(path)
    converted = []
    for violation in found:
        resolved = (Path.cwd() / violation.path).resolve()
        if resolved in given:
            violation = violation._replace(path=given[resolved])
        converted.append(violation)
    return converted


def format_violation(violation):
    """위반 한 줄 : "파일:줄: 규칙번호 설명"."""
    return f'{violation.path}:{violation.line}: {violation.rule} {violation.message}'


def main(argv=None):
    """검사를 돌리고 위반을 찍는다. 돌려주는 값 : 종료 코드 (0 위반 없음, 1 위반 있음, 2 사용법 오류)."""
    arguments = parse_arguments(argv)
    try:
        paths = collect_paths(arguments.paths)
        settings = make_settings(arguments)
        if arguments.yosys and not arguments.top:
            raise UsageError('--yosys에는 --top이 필요하다')
        if arguments.yosys and find_tool('yosys') is None:
            raise UsageError(f'yosys가 없다 ({OSS_BIN} 와 PATH)')
        if arguments.verilator and find_tool('verilator') is None:
            raise UsageError(f'verilator가 없다 ({OSS_BIN} 와 PATH)')
    except UsageError as error:
        print(f'check_portability : {error}', file=sys.stderr)
        return 2

    violations = []
    for path in paths:
        violations += check_text(read_source(path), settings)

    if arguments.yosys or arguments.verilator:
        folder = new_build_folder(arguments)
        print(f'check_portability : 로그 폴더 {folder}', file=sys.stderr)
        if arguments.yosys:
            violations += with_given_paths(run_yosys(paths, settings, folder), paths)
        if arguments.verilator:
            violations += with_given_paths(run_verilator(paths, settings, folder), paths)

    # 같은 줄(파일, 줄, 규칙, 설명이 모두 같음)은 한 번만 낸다. 예 : 비트마다 나오는 Yosys 래치 셀,
    # 한 줄에 두 번 쓴 $signed. 정렬은 Violation의 필드 순서(파일, 줄, 규칙, 설명)대로다.
    violations = sorted(set(violations))
    for violation in violations:
        print(format_violation(violation))
    print(f'check_portability : 파일 {len(paths)}개, 위반 {len(violations)}건', file=sys.stderr)
    return 1 if violations else 0


if __name__ == '__main__':
    sys.exit(main())

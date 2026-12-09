"""VHDL 형식 정리 전·후 파일의 의미 비교.

사용 : python3 -I tools/vhdl_semantic_compare.py <정리 전> <정리 뒤>

주석과 공백을 빼고 토큰으로 비교한다.
- 식별자와 예약어는 소문자로 접는다 (VHDL은 대소문자를 가리지 않는다).
- 문자열 "…"과 문자 리터럴 'x'는 대소문자를 그대로 비교한다. 비트 문자열 x"ff"는 소문자로 접는다.

docs/VHDL_CODING_STANDARD.md 8절이 허용하는 차이만 지운 뒤 다시 비교한다.
  DECL    : `a, b : T` 묶음 선언을 한 줄에 하나로 나눔
  PAREN   : if·elsif 조건 전체를 감싼 괄호 (지운 괄호 쌍 수가 다를 때 표시)
  CLOSE   : 닫는 줄의 이름 (`end entity x;`, `end process x;`)
  IS      : 선택 키워드 is (`process (clk) is`, `component x is`)
  REORDER : architecture 선언부 안 선언의 순서 (선언 모음이 같고, 속성 지정은 대상 선언 뒤)
판정 : SAME 또는 SAME+<허용 차이>, 아니면 DIFF와 첫 차이 위치.
닫는 줄 이름의 값은 비교하지 않는다 (틀린 이름은 compile에서 걸린다).
"""
import re
import sys
from pathlib import Path

OPERATORS = ['<=', '=>', ':=', '/=', '>=', '**', '<>', '??', '?=', '?/=']


def tokenize(text):
    tokens = []
    i = 0
    n = len(text)
    while i < n:
        c = text[i]
        if c.isspace():
            i += 1
        elif text.startswith('--', i):
            while i < n and text[i] != '\n':
                i += 1
        elif text.startswith('/*', i):
            end = text.find('*/', i + 2)
            i = n if end < 0 else end + 2
        elif c == '"':
            j = i + 1
            while j < n:
                if text[j] == '"' and j + 1 < n and text[j + 1] == '"':
                    j += 2
                elif text[j] == '"':
                    break
                else:
                    j += 1
            tokens.append(text[i:j + 1])
            i = j + 1
        elif c == "'" and i + 2 < n and text[i + 2] == "'" and not (
                tokens and (re.match(r'[A-Za-z0-9_]', tokens[-1][-1]) or tokens[-1] in (')', ']'))):
            tokens.append(text[i:i + 3])
            i += 3
        elif re.match(r'[A-Za-z]', c):
            m = re.match(r'[A-Za-z][A-Za-z0-9_]*', text[i:])
            word = m.group(0)
            j = i + len(word)
            if j < n and text[j] == '"' and re.fullmatch(r'(?i)[0-9]*[us]?[bxod]', word):
                k = text.index('"', j + 1)
                tokens.append((word + text[j:k + 1]).lower())
                i = k + 1
            else:
                tokens.append(word.lower())
                i = j
        elif c.isdigit():
            m = re.match(r'[0-9][0-9_]*(#[0-9A-Fa-f_]+#)?(\.[0-9_]+)?([eE][+-]?[0-9]+)?', text[i:])
            tokens.append(m.group(0).lower())
            i += len(m.group(0))
        else:
            for op in sorted(OPERATORS, key=len, reverse=True):
                if text.startswith(op, i):
                    tokens.append(op)
                    i += len(op)
                    break
            else:
                tokens.append(c)
                i += 1
    return tokens


def split_declarations(tokens):
    """`a, b : 나머지 ;` (또는 절의 마지막 항목이라 `)`로 끝남)를 `a : 나머지 ; b : 나머지`로 펼친다."""
    out = []
    i = 0
    n = len(tokens)
    starters = {'(', ';', 'signal', 'variable', 'constant', 'shared', 'file'}
    while i < n:
        if (out and out[-1] in starters and re.fullmatch(r'[a-z][a-z0-9_]*', tokens[i])
                and i + 1 < n and tokens[i + 1] == ','):
            names = [tokens[i]]
            j = i + 1
            while j + 1 < n and tokens[j] == ',' and re.fullmatch(r'[a-z][a-z0-9_]*', tokens[j + 1]):
                names.append(tokens[j + 1])
                j += 2
            if j < n and tokens[j] == ':' and len(names) > 1:
                depth = 0
                k = j + 1
                while k < n:
                    if tokens[k] == '(':
                        depth += 1
                    elif tokens[k] == ')':
                        if depth == 0:
                            break
                        depth -= 1
                    elif tokens[k] == ';' and depth == 0:
                        break
                    k += 1
                rest = tokens[j:k]
                keyword = out[-1] if out[-1] in starters - {'(', ';'} else None
                for index, name in enumerate(names):
                    if index > 0:
                        out.append(';')
                        if keyword:
                            out.append(keyword)
                    out.append(name)
                    out.extend(rest)
                i = k
                continue
        out.append(tokens[i])
        i += 1
    return out


def strip_condition_parens(tokens):
    """`if ( … ) then`, `elsif ( … ) then`에서 조건 전체를 감싼 괄호 쌍을 지운다. (결과, 지운 쌍 수)"""
    out = list(tokens)
    removed = 0
    i = 0
    while i < len(out):
        if out[i] in ('if', 'elsif') and i + 1 < len(out) and out[i + 1] == '(':
            depth = 0
            j = i + 1
            while j < len(out):
                if out[j] == '(':
                    depth += 1
                elif out[j] == ')':
                    depth -= 1
                    if depth == 0:
                        break
                j += 1
            if j + 1 < len(out) and out[j + 1] == 'then':
                del out[j]
                del out[i + 1]
                removed += 1
                continue
        i += 1
    return out, removed


CLOSE_KINDS = {'entity', 'architecture', 'process', 'component', 'package', 'function', 'procedure', 'generate',
               'block', 'configuration', 'record', 'units', 'loop', 'case', 'if'}
RESERVED = CLOSE_KINDS | {'body', 'protected'}


def strip_closing_names(tokens):
    """`end entity x ;`, `end process x ;`, `end package body x ;`, `end x ;`의 이름을 지운다. (결과, 지운 수)"""
    out = []
    removed = 0
    i = 0
    n = len(tokens)
    while i < n:
        out.append(tokens[i])
        if tokens[i] == 'end' and i + 1 < n:
            j = i + 1
            while j < n and tokens[j] in RESERVED:
                out.append(tokens[j])
                j += 1
            if j + 1 < n and tokens[j] != ';' and tokens[j + 1] == ';' and tokens[j] not in RESERVED:
                removed += 1
                j += 1
            i = j
            continue
        i += 1
    return out, removed


def strip_optional_is(tokens):
    """`process [(…)] is`, `component x is`의 선택 키워드 is를 지운다. (결과, 지운 수)"""
    out = list(tokens)
    removed = 0
    i = 0
    while i < len(out):
        if out[i] == 'process' and (i == 0 or out[i - 1] != 'end'):
            j = i + 1
            if j < len(out) and out[j] == '(':
                depth = 0
                while j < len(out):
                    if out[j] == '(':
                        depth += 1
                    elif out[j] == ')':
                        depth -= 1
                        if depth == 0:
                            break
                    j += 1
                j += 1
            if j < len(out) and out[j] == 'is':
                del out[j]
                removed += 1
        elif out[i] == 'component' and (i == 0 or out[i - 1] != 'end') and i + 2 < len(out) and out[i + 2] == 'is':
            del out[i + 2]
            removed += 1
        i += 1
    return out, removed


def architecture_region(tokens):
    """`architecture x of y is` 뒤부터 첫 `begin` 앞까지. 하나뿐이고 함수·프로시저가 없을 때만 돌려준다."""
    starts = [i for i, tok in enumerate(tokens)
              if tok == 'architecture' and i + 4 < len(tokens) and tokens[i + 2] == 'of' and tokens[i + 4] == 'is']
    if len(starts) != 1:
        return None
    start = starts[0] + 5
    end = tokens.index('begin', start)
    if any(tok in ('function', 'procedure') for tok in tokens[start:end]):
        return None
    return start, end


def statements(tokens):
    out, cur, depth = [], [], 0
    for tok in tokens:
        cur.append(tok)
        if tok == '(':
            depth += 1
        elif tok == ')':
            depth -= 1
        elif tok == ';' and depth == 0:
            out.append(tuple(cur))
            cur = []
    if cur:
        out.append(tuple(cur))
    return out


def compare(before_text, after_text):
    raw_a, raw_b = tokenize(before_text), tokenize(after_text)
    a, b = split_declarations(raw_a), split_declarations(raw_b)
    flags = []
    if a != raw_a or b != raw_b:
        flags.append('DECL')
    a, pa = strip_condition_parens(a)
    b, pb = strip_condition_parens(b)
    if pa != pb:
        flags.append(f'PAREN({pa}→{pb})')
    a, na = strip_closing_names(a)
    b, nb = strip_closing_names(b)
    if na != nb:
        flags.append(f'CLOSE({na}→{nb})')
    a, ia = strip_optional_is(a)
    b, ib = strip_optional_is(b)
    if ia != ib:
        flags.append(f'IS({ia}→{ib})')
    if a != b:
        ra, rb = architecture_region(a), architecture_region(b)
        if ra and rb and a[:ra[0]] == b[:rb[0]] and a[ra[1]:] == b[rb[1]:]:
            decl_a, decl_b = statements(a[ra[0]:ra[1]]), statements(b[rb[0]:rb[1]])
            if sorted(decl_a) == sorted(decl_b):
                position = {stmt[1]: k for k, stmt in enumerate(decl_b)
                            if stmt and stmt[0] in ('signal', 'constant', 'type', 'subtype', 'component')}
                for k, stmt in enumerate(decl_b):
                    if stmt and stmt[0] == 'attribute' and 'of' in stmt:
                        target = stmt[stmt.index('of') + 1]
                        if position.get(target, -1) > k:
                            return f'DIFF (속성 지정이 대상 {target} 선언보다 앞)'
                moved = sum(1 for x, y in zip(decl_a, decl_b) if x != y)
                flags.append(f'REORDER({len(decl_a)}개 중 {moved}자리)')
                a = b
    if a == b:
        return 'SAME' + ''.join('+' + f for f in flags)
    for k, (x, y) in enumerate(zip(a, b)):
        if x != y:
            return (f'DIFF at token {k}: before ...{" ".join(a[max(0, k - 8):k + 8])}'
                    f' | after ...{" ".join(b[max(0, k - 8):k + 8])}')
    return f'DIFF (lengths {len(a)} / {len(b)})'


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    before, after = Path(sys.argv[1]), Path(sys.argv[2])
    result = compare(before.read_text(encoding='utf-8'), after.read_text(encoding='utf-8'))
    print(f'{result}  {after.name}')
    if result.startswith('DIFF'):
        sys.exit(1)


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
"""Generate the shared constants from config/constants.json.

Outputs (each starts with "do not edit" and the SHA-256 of the source):
  fourier/rtl/pkg/generated/constants_pkg.sv   SystemVerilog package
  fourier/firmware/generated/constants.h       firmware C header
  tools/generated/constants.py                 Python module

  (no option)         write the outputs, then run --check
  --check             write nothing; fail if an output is missing or differs from what the
                      source gives, or if a value the firmware still writes by hand differs
  --compare-existing  --check plus a comparison with the board-verified Verilog reference,
                      the VHDL register package (while it exists) and the Vivado address map
"""
from pathlib import Path
import argparse
import ast
import hashlib
import json
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'config/constants.json'
OUTPUTS = {
    'sv': ROOT / 'fourier/rtl/pkg/generated/constants_pkg.sv',
    'c': ROOT / 'fourier/firmware/generated/constants.h',
    'python': ROOT / 'tools/generated/constants.py',
}
GENERATOR = 'python3 tools/generate_constants.py'
KINDS = {'value', 'bit', 'field', 'register'}
ACCESS = {'r', 'w', 'rw'}
WORD_BITS = 32
OPERATORS = {
    ast.Add: lambda a, b: a + b,
    ast.Sub: lambda a, b: a - b,
    ast.Mult: lambda a, b: a * b,
    ast.FloorDiv: lambda a, b: a // b,
    ast.LShift: lambda a, b: a << b,
}

# Values the firmware still writes by hand: every name listed must equal the generated value.
# app_registers.h is compared whole; in the other files only the names matching the pattern.
FIRMWARE_HAND = [
    ('fourier/firmware/app_registers.h', r''),
    ('fourier/firmware/sensor_spi.c', r'SPI_(COMMAND|STATUS)_'),
]
# Literals in hand-written firmware that stand for a generated constant.
FIRMWARE_LITERALS = [
    ('fourier/firmware/app_inference.c', r'feature_address = SAMPLE_RAM_BASE_ADDRESS \+ 4 \* \((\d+) \+ channel\)',
     'BRAM_FEATURE_WORD', 'feature word address'),
    ('fourier/firmware/app_inference.c', r'hidden_address = SAMPLE_RAM_BASE_ADDRESS \+ 4 \* \((\d+) \+ channel\)',
     'BRAM_HIDDEN_WORD', 'hidden word address'),
    ('fourier/firmware/app_inference.c', r'logit_address = SAMPLE_RAM_BASE_ADDRESS \+ 4 \* \((\d+) \+ channel\)',
     'BRAM_LOGIT_WORD', 'logit word address'),
    ('fourier/firmware/app_inference.c', r'SAMPLE_RAM_BASE_ADDRESS \+ 4 \* (\d+)\)', 'BRAM_CLASS_WORD',
     'class word address'),
]
# First-creation cross-check against the existing design (--compare-existing).
EXISTING_LITERALS = [
    ('reference/verilog_2026-09/rtl/axi_vibration_top.v', r'CLK_HZ=(\d+)', 'CLK_HZ', 'clock parameter'),
    ('reference/verilog_2026-09/rtl/axi_vibration_top.v', r'ADDR_WIDTH (\d+)', 'AXI_ADDR_W', 'S_AXI ADDR_WIDTH'),
    ('reference/verilog_2026-09/rtl/axi_vibration_top.v', r'DATA_WIDTH (\d+)', 'AXI_DATA_W', 'S_AXI DATA_WIDTH'),
    ('reference/verilog_2026-09/rtl/axi_vibration_top.v', r'MEM_SIZE (\d+)', 'SAMPLE_RAM_BYTES', 'M_BRAM MEM_SIZE'),
    ('reference/verilog_2026-09/rtl/axi_vibration_top.v', r"kp_gain<=(\d+)'sd", 'GAIN_W', 'kp_gain reset width'),
    ('reference/verilog_2026-09/rtl/axi_vibration_top.v', r"kp_gain<=\d+'sd(\d+)", 'DEFAULT_KP', 'kp_gain reset value'),
    ('reference/verilog_2026-09/rtl/axi_vibration_top.v', r"ki_gain<=\d+'sd(\d+)", 'DEFAULT_KI', 'ki_gain reset value'),
    ('reference/verilog_2026-09/rtl/axi_vibration_top.v', r"default:s_axi_bresp<=(\d+)", 'AXI_RESP_SLVERR', 'write decode default response'),
    ('reference/verilog_2026-09/rtl/axi_vibration_top.v', r"s_axi_rdata<=0;s_axi_rresp<=(\d+)", 'AXI_RESP_SLVERR', 'read decode default response'),
    ('reference/verilog_2026-09/rtl/axi_vibration_top.v', r"output reg \[(\d+):0\] open_loop_duty", 'DUTY_VALUE_W - 1', 'open_loop_duty msb'),
    ('reference/verilog_2026-09/rtl/vibration_core.v', r"output wire \[(\d+):0\] bram_addr", 'BRAM_ADDR_W - 1', 'core bram_addr msb'),
    ('reference/verilog_2026-09/rtl/vibration_core.v', r"10'd(\d+)\+out_index", 'BRAM_RESULT_WORD', 'core result base word'),
    ('reference/verilog_2026-09/rtl/vibration_core.v', r"(?<!else )if\(out_index<(\d+)\)", 'BRAM_HIDDEN_WORD - BRAM_RESULT_WORD', 'core feature words'),
    ('reference/verilog_2026-09/rtl/vibration_core.v', r"else if\(out_index<(\d+)\)", 'BRAM_LOGIT_WORD - BRAM_RESULT_WORD', 'core feature and hidden words'),
    ('reference/verilog_2026-09/rtl/vibration_core.v', r"STORE:if\(out_index==(\d+)\)", 'BRAM_RESULT_WORDS - 1', 'core last result index'),
    ('vivado/create_fourier.tcl', r'-offset (0x[0-9A-Fa-f]+) -range 0x[0-9A-Fa-f]+ .*\$ctrl_seg', 'CONTROL_BASE_ADDRESS', 'control segment offset'),
    ('vivado/create_fourier.tcl', r'-offset 0x[0-9A-Fa-f]+ -range (0x[0-9A-Fa-f]+) .*\$ctrl_seg', '1 << AXI_ADDR_W', 'control segment range'),
    ('vivado/create_fourier.tcl', r'-offset (0x[0-9A-Fa-f]+) -range 0x[0-9A-Fa-f]+ .*\$ram_seg', 'SAMPLE_RAM_BASE_ADDRESS', 'BRAM segment offset'),
    ('vivado/create_fourier.tcl', r'-offset 0x[0-9A-Fa-f]+ -range (0x[0-9A-Fa-f]+) .*\$ram_seg', 'SAMPLE_RAM_BYTES', 'BRAM segment range'),
]
REFERENCE_AXI = 'reference/verilog_2026-09/rtl/axi_vibration_top.v'
VHDL_REGS = 'fourier/vhdl/vibration_regs.vhd'
VHDL_REGISTER_NAMES = {'ADDR_SAFETY': 'REG_SAFETY_DETAIL', 'ADDR_SPEED_TARGET': 'REG_SPEED_REFERENCE'}


class ConstantError(RuntimeError):
    pass


def evaluate(expression, names, what):
    """Evaluate an integer or a small integer expression over known names."""
    if isinstance(expression, bool) or not isinstance(expression, (int, str)):
        raise ConstantError(f'{what}: value must be an integer or an expression string')
    if isinstance(expression, int):
        return expression

    def walk(node):
        if isinstance(node, ast.Expression):
            return walk(node.body)
        if isinstance(node, ast.Constant) and type(node.value) is int:
            return node.value
        if isinstance(node, ast.Name):
            if node.id not in names:
                raise KeyError(node.id)
            return names[node.id]
        if isinstance(node, ast.BinOp) and type(node.op) in OPERATORS:
            return OPERATORS[type(node.op)](walk(node.left), walk(node.right))
        if isinstance(node, ast.UnaryOp) and isinstance(node.op, ast.USub):
            return -walk(node.operand)
        raise ConstantError(f'{what}: unsupported expression {expression!r}')

    try:
        tree = ast.parse(expression, mode='eval')
    except SyntaxError as exc:
        raise ConstantError(f'{what}: {exc}') from exc
    return walk(tree)


def load():
    """Read the source, resolve every value and return (digest, groups, values by emitted name)."""
    raw = SOURCE.read_bytes()
    digest = hashlib.sha256(raw).hexdigest()
    data = json.loads(raw)
    groups = []
    pending = []
    for group in data['groups']:
        targets = set(group['targets'])
        if not targets or not targets <= set(OUTPUTS):
            raise ConstantError(f"group {group['name']}: targets must be a subset of {sorted(OUTPUTS)}")
        entries = []
        for item in group['constants']:
            kind = item.get('kind', 'value')
            name = item['name']
            if kind not in KINDS:
                raise ConstantError(f'{name}: unknown kind {kind}')
            if not re.fullmatch(r'[A-Z][A-Z0-9_]*', name):
                raise ConstantError(f'{name}: names are upper-case identifiers')
            doc = item.get('doc', '')
            if '\n' in doc or '*/' in doc:
                raise ConstantError(f'{name}: doc must be one line without */')
            entry = {'name': name, 'kind': kind, 'doc': doc, 'hex': item.get('format') == 'hex',
                     'access': item.get('access'), 'group': group['name']}
            fields = {'value': ['value'], 'bit': ['value'], 'field': ['lsb', 'width'],
                      'register': ['offset']}[kind]
            for field in fields:
                if field not in item:
                    raise ConstantError(f'{name}: kind {kind} needs {field}')
                pending.append((entry, field, item[field]))
            if kind == 'register' and entry['access'] not in ACCESS:
                raise ConstantError(f'{name}: access must be one of {sorted(ACCESS)}')
            entries.append(entry)
        groups.append({'name': group['name'], 'doc': group.get('doc', ''), 'targets': targets,
                       'entries': entries})

    names = {}
    while pending:
        left = []
        for entry, field, expression in pending:
            try:
                entry[field] = evaluate(expression, names, f"{entry['name']}.{field}")
            except KeyError:
                left.append((entry, field, expression))
                continue
            for emitted, value in emitted_values(entry, partial=True).items():
                names[emitted] = value
        if len(left) == len(pending):
            missing = ', '.join(f"{entry['name']}.{field}" for entry, field, _ in left)
            raise ConstantError(f'cannot resolve: {missing}')
        pending = left

    values = {}
    offsets = {}
    for group in groups:
        for entry in group['entries']:
            check_entry(entry, names)
            for emitted, value in emitted_values(entry).items():
                if emitted in values:
                    raise ConstantError(f'{emitted} defined twice')
                values[emitted] = value
            if entry['kind'] == 'register':
                if entry['offset'] in offsets:
                    raise ConstantError(f"{entry['name']}: offset shared with {offsets[entry['offset']]}")
                offsets[entry['offset']] = entry['name']
    return digest, groups, values


def emitted_values(entry, partial=False):
    """Names a constant produces, with their values (masks for bits and fields)."""
    name, kind = entry['name'], entry['kind']
    if kind == 'value':
        return {name: entry['value']} if 'value' in entry or not partial else {}
    if kind == 'register':
        return {name: entry['offset']} if 'offset' in entry or not partial else {}
    if kind == 'bit':
        if 'value' not in entry:
            return {}
        return {name + '_BIT': entry['value'], name: 1 << entry['value']}
    result = {}
    if 'lsb' in entry:
        result[name + '_LSB'] = entry['lsb']
    if 'width' in entry:
        result[name + '_W'] = entry['width']
    if 'lsb' in entry and 'width' in entry:
        result[name + '_MASK'] = ((1 << entry['width']) - 1) << entry['lsb']
    return result


def check_entry(entry, names):
    name, kind = entry['name'], entry['kind']
    if kind == 'bit' and not 0 <= entry['value'] < WORD_BITS:
        raise ConstantError(f'{name}: bit {entry["value"]} outside a {WORD_BITS}-bit word')
    if kind == 'field' and (entry['width'] < 1 or entry['lsb'] < 0 or entry['lsb'] + entry['width'] > WORD_BITS):
        raise ConstantError(f'{name}: field outside a {WORD_BITS}-bit word')
    if kind == 'register':
        if entry['offset'] % (WORD_BITS // 8) or not 0 <= entry['offset'] < (1 << names['AXI_ADDR_W']):
            raise ConstantError(f"{name}: offset {entry['offset']:#x} not word aligned in the AXI window")
    if entry['hex'] and (kind != 'value' or entry['value'] < 0):
        raise ConstantError(f'{name}: hex format is for non-negative values')


def header_lines(digest):
    return [
        '생성 파일 : 직접 고치지 말 것. config/constants.json을 고친 뒤 ' + GENERATOR + ' 를 실행한다.',
        f'원본 : config/constants.json (SHA-256 {digest})',
    ]


def aligned(rows, indent):
    """rows: (declaration, comment). Pads declarations so the comments line up."""
    width = max(len(declaration) for declaration, _ in rows)
    lines = []
    for declaration, comment in rows:
        lines.append(indent + (declaration.ljust(width) + '  ' + comment if comment else declaration).rstrip())
    return lines


def render_sv(digest, groups, values):
    address_digits = (values['AXI_ADDR_W'] + 3) // 4
    lines = ['//------------------------------------------------------------',
             '// constants_pkg : 설계·시험 코드·펌웨어·Python이 함께 쓰는 상수']
    lines += ['// ' + line for line in header_lines(digest)]
    lines += ['//------------------------------------------------------------',
              '`timescale 1ns/1ps', 'package constants_pkg;']
    for group in groups:
        if 'sv' not in group['targets']:
            continue
        rows = []
        for entry in group['entries']:
            name, kind, doc = entry['name'], entry['kind'], entry['doc']
            if kind == 'value':
                value = entry['value']
                literal = f"32'h{value:08X}" if entry['hex'] else str(value)
                type_name = 'int unsigned' if value >= 0 else 'int'
                rows.append((f'localparam {type_name} {name} = {literal};', '// ' + doc))
            elif kind == 'register':
                rows.append((f"localparam logic [AXI_ADDR_W-1:0] {name} = 'h{entry['offset']:0{address_digits}X};",
                             f"// {entry['access']} : {doc}"))
            elif kind == 'bit':
                rows.append((f"localparam int unsigned {name}_BIT = {entry['value']};", '// ' + doc))
            else:
                rows.append((f"localparam int unsigned {name}_LSB = {entry['lsb']};", '// ' + doc))
                rows.append((f"localparam int unsigned {name}_W = {entry['width']};", ''))
        lines += ['', f"    // {group['name']} : {group['doc']}"] + aligned(rows, '    ')
    lines += ['', 'endpackage : constants_pkg', '']
    return '\n'.join(lines)


def render_c(digest, groups, values):
    address_digits = (values['AXI_ADDR_W'] + 3) // 4
    lines = ['/*', ' * constants.h : 설계·시험 코드·펌웨어·Python이 함께 쓰는 상수']
    lines += [' * ' + line for line in header_lines(digest)]
    lines += [' */', '#ifndef GENERATED_CONSTANTS_H', '#define GENERATED_CONSTANTS_H']
    for group in groups:
        if 'c' not in group['targets']:
            continue
        rows = []
        for entry in group['entries']:
            name, kind, doc = entry['name'], entry['kind'], entry['doc']
            comment = f'/* {doc} */' if doc else ''
            if kind == 'value':
                value = entry['value']
                literal = f'0x{value:08x}U' if entry['hex'] else (f'{value}U' if value >= 0 else f'({value})')
                rows.append((f'#define {name} {literal}', comment))
            elif kind == 'register':
                rows.append((f"#define {name} 0x{entry['offset']:0{address_digits}x}U",
                             f"/* {entry['access']} : {doc} */"))
            elif kind == 'bit':
                rows.append((f"#define {name}_BIT {entry['value']}U", comment))
                rows.append((f'#define {name} (1U << {name}_BIT)', ''))
            else:
                rows.append((f"#define {name}_LSB {entry['lsb']}U", comment))
                rows.append((f"#define {name}_W {entry['width']}U", ''))
                rows.append((f"#define {name}_MASK (0x{(1 << entry['width']) - 1:x}U << {name}_LSB)", ''))
        lines += ['', f"/* {group['name']} : {group['doc']} */"] + aligned(rows, '')
    lines += ['', '#endif', '']
    return '\n'.join(lines)


def render_python(digest, groups, values):
    address_digits = (values['AXI_ADDR_W'] + 3) // 4
    lines = ['"""설계·시험 코드·펌웨어·Python이 함께 쓰는 상수.', '']
    lines += header_lines(digest)
    lines += ['"""', '', f"SOURCE_SHA256 = '{digest}'"]
    access = []
    for group in groups:
        if 'python' not in group['targets']:
            continue
        rows = []
        for entry in group['entries']:
            name, kind, doc = entry['name'], entry['kind'], entry['doc']
            comment = '# ' + doc if doc else ''
            if kind == 'value':
                value = entry['value']
                rows.append((f'{name} = ' + (f'0x{value:08X}' if entry['hex'] else str(value)), comment))
            elif kind == 'register':
                rows.append((f"{name} = 0x{entry['offset']:0{address_digits}X}", f"# {entry['access']} : {doc}"))
                access.append(f"    '{name}': '{entry['access']}',")
            elif kind == 'bit':
                rows.append((f"{name}_BIT = {entry['value']}", comment))
                rows.append((f'{name} = 1 << {name}_BIT', ''))
            else:
                rows.append((f"{name}_LSB = {entry['lsb']}", comment))
                rows.append((f"{name}_W = {entry['width']}", ''))
                rows.append((f"{name}_MASK = 0x{(1 << entry['width']) - 1:X} << {name}_LSB", ''))
        lines += ['', f"# {group['name']} : {group['doc']}"] + aligned(rows, '')
    if access:
        lines += ['', '# 레지스터 이름 → access (r 읽기, w 쓰기, rw 둘 다)', 'REGISTER_ACCESS = {'] + access + ['}']
    lines.append('')
    return '\n'.join(lines)


RENDER = {'sv': render_sv, 'c': render_c, 'python': render_python}


def emitted_for(groups, target):
    names = {}
    for group in groups:
        if target in group['targets']:
            for entry in group['entries']:
                names.update(emitted_values(entry))
    return names


def c_value(text):
    """Value of a C integer expression such as 0x43c00000U or (1U << 16)."""
    cleaned = re.sub(r'\b(0[xX][0-9a-fA-F]+|\d+)[uUlL]+\b', r'\1', text.strip())
    return evaluate(cleaned, {}, text)


def firmware_problems(groups, report):
    problems = []
    generated = emitted_for(groups, 'c')
    for relative, pattern in FIRMWARE_HAND:
        text = (ROOT / relative).read_text(encoding='utf-8')
        text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
        found = {}
        for name, value in re.findall(r'^\s*#define\s+(\w+)[ \t]+(\S.*?)\s*$', text, re.M):
            found[name] = value
        for block in re.findall(r'\benum\s*\{(.*?)\}', text, re.S):
            for item in block.split(','):
                if '=' in item:
                    name, value = item.split('=', 1)
                    found[name.strip()] = value.strip()
        for name, value in sorted(found.items()):
            if not re.match(pattern, name):
                continue
            try:
                number = c_value(value)
            except ConstantError:
                problems.append(f'{relative}: {name} = {value} is not a plain integer')
                continue
            if name not in generated:
                problems.append(f'{relative}: {name} is not in config/constants.json')
            elif generated[name] != number:
                problems.append(f'{relative}: {name} = {number:#x}, constants.json gives {generated[name]:#x}')
            else:
                report.append(f'OK    {relative}: {name} = {number:#x}')
    problems += literal_problems(FIRMWARE_LITERALS, emitted_for(groups, 'python') | generated, report)
    return problems


def literal_problems(rules, names, report):
    problems = []
    for relative, pattern, expression, what in rules:
        path = ROOT / relative
        if not path.is_file():
            report.append(f'SKIP  {relative}: not present ({what})')
            continue
        matches = re.findall(pattern, path.read_text(encoding='utf-8'))
        expected = evaluate(expression, names, expression)
        if not matches:
            problems.append(f'{relative}: {what} not found')
            continue
        for match in matches:
            number = int(match, 0)
            if number != expected:
                problems.append(f'{relative}: {what} = {number}, constants.json gives {expression} = {expected}')
            else:
                report.append(f'OK    {relative}: {what} = {match} ({expression})')
    return problems


def existing_problems(groups, values, report):
    problems = literal_problems(EXISTING_LITERALS, values, report)
    registers = {entry['name']: entry for group in groups for entry in group['entries']
                 if entry['kind'] == 'register'}

    text = (ROOT / REFERENCE_AXI).read_text(encoding='utf-8')
    for label, section, letter in (('write', r'case\(addr_hold\)(.*?)endcase', 'w'),
                                   ('read', r'case\(s_axi_araddr\)(.*?)endcase', 'r')):
        block = re.search(section, text, re.S).group(1)
        decoded = {int(value, 16) for value in re.findall(r"12'h([0-9a-fA-F]{3}):", block)}
        expected = {entry['offset'] for entry in registers.values() if letter in entry['access']}
        if decoded != expected:
            problems.append(f'{REFERENCE_AXI}: {label} decode {sorted(map(hex, decoded ^ expected))} differs')
        else:
            report.append(f'OK    {REFERENCE_AXI}: {label} decode = {len(decoded)} addresses with access {letter}')

    path = ROOT / VHDL_REGS
    if not path.is_file():
        report.append(f'SKIP  {VHDL_REGS}: not present')
        return problems
    text = path.read_text(encoding='utf-8')
    found = {}
    for name, value in re.findall(r'CONSTANT\s+(ADDR_\w+)\s*:\s*register_address\s*:=\s*x"([0-9A-Fa-f]+)"', text):
        found[VHDL_REGISTER_NAMES.get(name, 'REG_' + name[len('ADDR_'):])] = (name, int(value, 16))
    for name in sorted(set(found) | set(registers)):
        if name not in found or name not in registers:
            problems.append(f'{VHDL_REGS}: register {name} only on one side')
        elif found[name][1] != registers[name]['offset']:
            problems.append(f'{VHDL_REGS}: {found[name][0]} = {found[name][1]:#x}, constants.json {name} = '
                            f"{registers[name]['offset']:#x}")
        else:
            report.append(f'OK    {VHDL_REGS}: {found[name][0]} = {found[name][1]:#05x} ({name})')
    for name, value, width in re.findall(r'CONSTANT\s+(DEFAULT_K[PI])\s*:.*?to_signed\((\d+),\s*(\d+)\)', text):
        if int(value) != values[name] or int(width) != values['GAIN_W']:
            problems.append(f'{VHDL_REGS}: {name} = {value} ({width} bits) differs')
        else:
            report.append(f'OK    {VHDL_REGS}: {name} = {value} ({width} bits)')
    for name, bits in re.findall(r'CONSTANT\s+AXI_(OKAY|SLVERR)\s*:.*?:=\s*"([01]+)"', text):
        if int(bits, 2) != values['AXI_RESP_' + name]:
            problems.append(f'{VHDL_REGS}: AXI_{name} = "{bits}" differs')
        else:
            report.append(f'OK    {VHDL_REGS}: AXI_{name} = "{bits}"')
    return problems


def stale_outputs(rendered):
    problems = []
    for target, path in OUTPUTS.items():
        relative = path.relative_to(ROOT)
        if not path.is_file():
            problems.append(f'{relative}: missing; run {GENERATOR}')
        elif path.read_text(encoding='utf-8') != rendered[target]:
            problems.append(f'{relative}: differs from config/constants.json; run {GENERATOR}')
    return problems


def check(compare_existing=False, report=None, firmware=True):
    """Problems found (empty when the outputs and the hand-written firmware values agree).

    firmware=False checks only that the generated files are current (what a simulation needs).
    """
    report = [] if report is None else report
    digest, groups, values = load()
    rendered = {target: RENDER[target](digest, groups, values) for target in OUTPUTS}
    problems = stale_outputs(rendered)
    if firmware:
        problems += firmware_problems(groups, report)
    if compare_existing:
        problems += existing_problems(groups, values, report)
    return problems


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--check', action='store_true', help='write nothing; report stale outputs and differences')
    mode.add_argument('--compare-existing', action='store_true',
                      help='--check plus the Verilog reference, VHDL register package and Vivado address map')
    parser.add_argument('--verbose', action='store_true', help='print every value that agreed')
    args = parser.parse_args()
    if not (args.check or args.compare_existing):
        digest, groups, values = load()
        for target, path in OUTPUTS.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(RENDER[target](digest, groups, values), encoding='utf-8')
            print(f'wrote {path.relative_to(ROOT)}')
    report = []
    problems = check(args.compare_existing, report)
    if args.verbose or args.compare_existing:
        print('\n'.join(report))
    if problems:
        print('\n'.join('DIFF  ' + problem for problem in problems))
        print(f'CONSTANTS CHECK FAIL: {len(problems)} problem(s)')
        return 1
    print(f'CONSTANTS CHECK PASS: outputs match config/constants.json, {len(report)} existing values agree')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (ConstantError, OSError, KeyError, json.JSONDecodeError) as exc:
        print(f'CONSTANTS CHECK FAIL: {exc}', file=sys.stderr)
        sys.exit(1)

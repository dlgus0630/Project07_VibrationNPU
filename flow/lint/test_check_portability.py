"""check_portability.py 시험 : 규칙마다 걸리는 조각, 예외 조각, 깨끗한 조각, 명령줄, 구조 검사와 린트.

실행 (저장소 루트에서) : python3 -B -m unittest discover -s flow/lint -p 'test_*.py' -v

조각은 test_cases/ 에 있다. L13 조각만은 시험이 build/lint/ 아래 임시 폴더에 써서 쓴다.
저장소의 SV 파일에 낱말 verilator로 시작하는 주석을 두지 않으려는 것이다.
구조 검사(--yosys)와 린트(--verilator) 시험은 도구가 없으면 건너뛴다. 로그는 build/lint/ 아래 임시 폴더에
쓰고 시험이 끝나면 지운다. 기대값의 줄 번호는 조각 파일의 줄 번호다.
"""
from pathlib import Path
import contextlib
import io
import subprocess
import sys
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import check_portability  # noqa: E402

CASES = HERE / 'test_cases'
BUILD = check_portability.ROOT / 'build' / 'lint'

# L13 조각 : 낱말 verilator로 시작하는 주석 두 곳(17행 한 줄 주석, 18행 코드 뒤의 여러 줄 주석)
L13_TEXT = '''//------------------------------------------------------------
// l13_verilator_comment : 낱말 verilator로 시작하는 주석 (L13에 걸리는 조각)
//------------------------------------------------------------
// 영역 : v2 1-5 코어 이식성 검사 시험 조각 (시험이 임시 폴더에 쓴다)
// 목적 : L13이 한 줄 주석과 코드 뒤의 여러 줄 주석 두 곳을 잡는지 본다.
// 구성 : 포트 → 출력 처리
//------------------------------------------------------------
`timescale 1ns/1ps

module l13_verilator_comment (
   input  logic a,                // 입력
   output logic y                 // a를 그대로
);

   // 아래 두 주석은 Verilator가 지시 주석으로 읽는다

   // verilator lint_off UNUSEDSIGNAL
   assign y = a;                  /* Verilator public */

endmodule : l13_verilator_comment
'''


def run_check(arguments):
    """check_portability.main을 부른다. 돌려주는 값 : (종료 코드, 표준 출력의 줄 목록).

    argparse의 사용법 오류는 SystemExit(2)로 끝나므로 그 코드를 돌려준다.
    """
    output = io.StringIO()
    errors = io.StringIO()
    with contextlib.redirect_stdout(output), contextlib.redirect_stderr(errors):
        try:
            code = check_portability.main([str(argument) for argument in arguments])
        except SystemExit as stop:
            code = stop.code
    return code, output.getvalue().splitlines()


def found_pairs(lines):
    """위반 줄("파일:줄: 규칙번호 설명") 목록을 (줄 번호, 규칙번호) 목록으로 바꾼다."""
    pairs = []
    for line in lines:
        location, rest = line.split(': ', 1)
        line_number = int(location.rsplit(':', 1)[1])
        rule = rest.split(' ', 1)[0]
        pairs.append((line_number, rule))
    return pairs


def build_folder():
    """build/lint/ 아래 임시 폴더 (with 문으로 쓰고 끝나면 지운다)."""
    BUILD.mkdir(parents=True, exist_ok=True)
    return tempfile.TemporaryDirectory(prefix='test_', dir=BUILD)


#------------------------------------------------------------
# 글자 검사 : 규칙마다 걸리는 조각
#------------------------------------------------------------
class TextRuleTest(unittest.TestCase):
    """규칙마다 걸리는 조각 하나. 걸리는 줄과 규칙번호를 모두 비교한다."""

    def test_l01_vendor_primitive(self):
        """L01 : BUFG, FDRE, DSP48E1 #( 인스턴스 세 곳."""
        code, lines = run_check([CASES / 'l01_vendor_primitive.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(18, 'L01'), (23, 'L01'), (31, 'L01')])

    def test_l02_xpm_macro(self):
        """L02 : xpm_cdc_single 인스턴스 한 곳. 그 #( 는 L09에 걸리지 않는다."""
        code, lines = run_check([CASES / 'l02_xpm_macro.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(17, 'L02')])

    def test_l03_attribute(self):
        """L03 : (* use_dsp *) 와 (* ASYNC_REG *) 두 곳."""
        code, lines = run_check([CASES / 'l03_attribute.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(17, 'L03'), (20, 'L03')])
        self.assertIn('use_dsp', lines[0])
        self.assertIn('ASYNC_REG', lines[1])

    def test_l04_default_nettype(self):
        """L04 : `default_nettype 한 곳."""
        code, lines = run_check([CASES / 'l04_default_nettype.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(9, 'L04')])

    def test_l05_interface(self):
        """L05 : interface 선언, modport 선언, 인터페이스.modport 포트 세 곳."""
        code, lines = run_check([CASES / 'l05_interface.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(10, 'L05'), (12, 'L05'), (16, 'L05')])

    def test_l06_unique_priority(self):
        """L06 : unique case, priority case, unique0 case, unique if 네 곳."""
        code, lines = run_check([CASES / 'l06_unique_priority.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(20, 'L06'), (28, 'L06'), (36, 'L06'), (44, 'L06')])

    def test_l07_x_value(self):
        """L07 : 8'hxx 와 'x 두 곳."""
        code, lines = run_check([CASES / 'l07_x_value.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(18, 'L07'), (19, 'L07')])

    def test_l08_initial(self):
        """L08 : 조건부 컴파일 밖, `ifndef FORMAL 첫 가지, `ifdef FORMAL 의 `else 가지 세 곳."""
        code, lines = run_check([CASES / 'l08_initial.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(16, 'L08'), (19, 'L08'), (26, 'L08')])

    def test_l09_delay(self):
        """L09 : #1 과 <= 뒤의 #(2) 두 곳."""
        code, lines = run_check([CASES / 'l09_delay.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(18, 'L09'), (19, 'L09')])

    def test_l10_always_latch(self):
        """L10 : always_latch 한 곳."""
        code, lines = run_check([CASES / 'l10_always_latch.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(16, 'L10')])

    def test_l11_class_string_real(self):
        """L11 : string, real, shortreal, DPI import, class 다섯 곳."""
        code, lines = run_check([CASES / 'l11_class_string_real.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(15, 'L11'), (16, 'L11'), (17, 'L11'), (19, 'L11'), (25, 'L11')])

    def test_l12_readmem(self):
        """L12 : $readmemh, $readmemb 두 곳. 같은 조각의 ROM 배열(L17)과 initial(L08)도 걸린다."""
        code, lines = run_check([CASES / 'l12_readmem.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(17, 'L17'), (19, 'L08'), (20, 'L12'), (21, 'L12')])

    def test_l13_verilator_comment(self):
        """L13 : 낱말 verilator로 시작하는 한 줄 주석과, 코드 뒤에 Verilator로 시작하는 여러 줄 주석 두 곳."""
        with build_folder() as folder:
            path = Path(folder) / 'l13_verilator_comment.sv'
            path.write_text(L13_TEXT, encoding='utf-8')
            code, lines = run_check([path])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(17, 'L13'), (18, 'L13')])

    def test_l14_concurrent_assertion(self):
        """L14 : FORMAL 구역 안에서도 걸린다. 첫 속성의 ## 와 |->, 둘째 속성의 |=>."""
        code, lines = run_check([CASES / 'l14_concurrent_assertion.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(31, 'L14'), (31, 'L14'), (32, 'L14')])

    def test_l15_unpacked_port(self):
        """L15 : ANSI 머리의 포트, 쉼표로 이어진 포트, 옛 형식 몸통의 포트 선언 세 곳."""
        code, lines = run_check([CASES / 'l15_unpacked_port.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(11, 'L15'), (12, 'L15'), (22, 'L15')])
        self.assertIn('pair_out', lines[1])

    def test_l16_signed_cast(self):
        """L16 : 17행의 $signed 두 번(같은 줄은 한 번만 냄)과 18행의 $unsigned."""
        code, lines = run_check([CASES / 'l16_signed_cast.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(17, 'L16'), (18, 'L16')])

    def test_l17_memory_array(self):
        """L17 : 기본 형 배열, 사용자 형 배열, generate 이름표 뒤의 배열 세 곳. 원소에 쓰는 줄은 걸리지 않는다."""
        code, lines = run_check([CASES / 'l17_memory_array.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(22, 'L17'), (23, 'L17'), (35, 'L17')])

    def test_l18_clock_gating(self):
        """L18 : assign으로 클럭에 AND, assign으로 클럭 복사, 포트 연결의 ~clk 세 곳."""
        code, lines = run_check([CASES / 'l18_clock_gating.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(22, 'L18'), (23, 'L18'), (26, 'L18')])

    def test_l19_plain_always(self):
        """L19 : always @(posedge clk)와 always @(*) 두 곳. @(*)는 L03에 걸리지 않는다."""
        code, lines = run_check([CASES / 'l19_plain_always.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(17, 'L19'), (21, 'L19')])


#------------------------------------------------------------
# 글자 검사 : 예외가 지켜지는 조각과 깨끗한 조각
#------------------------------------------------------------
class TextExceptionTest(unittest.TestCase):
    """예외 꼴이 걸리지 않는지(위반 0, 종료 코드 0) 본다."""

    def test_formal_initial(self):
        """FORMAL 구역 안의 initial과 always : `ifdef FORMAL, 중첩 `ifdef, `ifndef FORMAL 의 `else, `elsif FORMAL."""
        code, lines = run_check([CASES / 'l08_ok_formal_initial.sv'])
        self.assertEqual(lines, [])
        self.assertEqual(code, 0)

    def test_parameter_hash(self):
        """parameter 목록 #( : 모듈 머리, 모듈 머리 import 문 뒤, 인스턴스."""
        code, lines = run_check([CASES / 'l09_ok_parameter.sv'])
        self.assertEqual(lines, [])
        self.assertEqual(code, 0)

    def test_fill_zero_one(self):
        """'0·'1 채움, 16진·2진 수, 크기 캐스트 16'(x)."""
        code, lines = run_check([CASES / 'l07_ok_fill.sv'])
        self.assertEqual(lines, [])
        self.assertEqual(code, 0)

    def test_words_in_comments(self):
        """주석 안의 금지어 (한 줄 주석, 여러 줄 주석, 코드 뒤 주석)."""
        code, lines = run_check([CASES / 'ok_comment_words.sv'])
        self.assertEqual(lines, [])
        self.assertEqual(code, 0)

    def test_words_in_strings(self):
        """문자열 안의 금지어. 문자열 안의 // 와 /* 는 주석이 아니고 \\" 는 문자열을 닫지 않는다."""
        code, lines = run_check([CASES / 'ok_string_words.sv'])
        self.assertEqual(lines, [])
        self.assertEqual(code, 0)

    def test_memory_allow_option(self):
        """허용 파일의 배열 : --memory-allow 파일 이름."""
        code, lines = run_check(['--memory-allow', 'l17_memory_array.sv', CASES / 'l17_memory_array.sv'])
        self.assertEqual(lines, [])
        self.assertEqual(code, 0)

    def test_memory_allow_path_pattern(self):
        """허용 파일의 배열 : --memory-allow 경로 glob (/ 가 든 패턴)."""
        code, lines = run_check(['--memory-allow', str(CASES / 'l17_*.sv'), CASES / 'l17_memory_array.sv'])
        self.assertEqual(lines, [])
        self.assertEqual(code, 0)

    def test_memory_allow_config(self):
        """허용 파일의 배열 : 설정 파일의 memory_allow 줄 (test_cases/l17_allow.cfg)."""
        code, lines = run_check(['--config', CASES / 'l17_allow.cfg', CASES / 'l17_memory_array.sv'])
        self.assertEqual(lines, [])
        self.assertEqual(code, 0)

    def test_memory_allow_other_file(self):
        """허용 목록에 다른 파일만 있으면 그대로 걸린다."""
        code, lines = run_check(['--memory-allow', 'mem_1rw.sv', CASES / 'l17_memory_array.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(22, 'L17'), (23, 'L17'), (35, 'L17')])

    def test_clock_pattern_option(self):
        """--clock-pattern으로 클럭 이름을 바꾸면 이름에 clk가 든 신호는 L18에 걸리지 않는다."""
        code, lines = run_check(['--clock-pattern', '^sys_ck$', CASES / 'l18_clock_gating.sv'])
        self.assertEqual(lines, [])
        self.assertEqual(code, 0)

    def test_scope_shell_skips_core_rules(self):
        """--scope shell : 범위가 "코어"인 L01·L17·L18은 돌지 않는다."""
        code, lines = run_check(['--scope', 'shell', CASES / 'l01_vendor_primitive.sv',
                                 CASES / 'l17_memory_array.sv', CASES / 'l18_clock_gating.sv'])
        self.assertEqual(lines, [])
        self.assertEqual(code, 0)

    def test_scope_shell_keeps_all_rtl_rules(self):
        """--scope shell : 범위가 "RTL 전체"인 L08은 그대로 돈다."""
        code, lines = run_check(['--scope', 'shell', CASES / 'l08_initial.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(16, 'L08'), (19, 'L08'), (26, 'L08')])

    def test_clean(self):
        """모든 규칙을 지킨 깨끗한 조각은 위반 0."""
        code, lines = run_check([CASES / 'clean.sv'])
        self.assertEqual(lines, [])
        self.assertEqual(code, 0)

    def test_structural_fragments_pass_text_check(self):
        """구조 검사용 조각(always_comb 래치, 내용 없는 모듈)은 글자 검사로는 걸리지 않는다."""
        code, lines = run_check([CASES / 'y03_comb_latch.sv', CASES / 'y04_blackbox_cell.sv'])
        self.assertEqual(lines, [])
        self.assertEqual(code, 0)


#------------------------------------------------------------
# 명령줄 : 출력 형식, 폴더 인자, 종료 코드
#------------------------------------------------------------
class CommandLineTest(unittest.TestCase):
    """출력 줄 형식, 폴더 인자, 종료 코드 0·1·2."""

    def test_output_line_format(self):
        """위반 줄은 "명령줄에 준 경로:줄: 규칙번호 설명"이다."""
        path = CASES / 'l04_default_nettype.sv'
        code, lines = run_check([path])
        self.assertEqual(code, 1)
        self.assertEqual(len(lines), 1)
        self.assertTrue(lines[0].startswith(f'{path}:9: L04 '))

    def test_folder_argument(self):
        """폴더를 주면 아래의 *.sv를 모두 본다. 다른 파일의 위반이 함께 나오고 깨끗한 조각은 나오지 않는다."""
        code, lines = run_check([CASES])
        self.assertEqual(code, 1)
        self.assertIn(f'{CASES / "l01_vendor_primitive.sv"}:18: L01 '
                      f'제조사 primitive·IP 인스턴스 BUFG : 코어에 쓰지 않는다', lines)
        self.assertIn(f'{CASES / "l19_plain_always.sv"}:21: L19 '
                      f'always : FORMAL 구역 밖에서는 always_ff·always_comb로 쓴다', lines)
        for line in lines:
            self.assertFalse(line.startswith(str(CASES / 'clean.sv')))

    def test_missing_path(self):
        """없는 경로는 사용법 오류 (종료 코드 2)."""
        code, lines = run_check([CASES / 'no_such_file.sv'])
        self.assertEqual(code, 2)
        self.assertEqual(lines, [])

    def test_no_path(self):
        """경로가 하나도 없으면 사용법 오류 (argparse, 종료 코드 2)."""
        code, lines = run_check([])
        self.assertEqual(code, 2)

    def test_yosys_needs_top(self):
        """--yosys에 --top이 없으면 사용법 오류 (종료 코드 2)."""
        code, lines = run_check(['--yosys', CASES / 'clean.sv'])
        self.assertEqual(code, 2)

    def test_bad_clock_pattern(self):
        """정규식이 아닌 --clock-pattern은 사용법 오류 (종료 코드 2)."""
        code, lines = run_check(['--clock-pattern', '(', CASES / 'clean.sv'])
        self.assertEqual(code, 2)

    def test_bad_config_key(self):
        """설정 파일의 알 수 없는 키는 사용법 오류 (종료 코드 2)."""
        with build_folder() as folder:
            config = Path(folder) / 'bad.cfg'
            config.write_text('memory_allowed l17_memory_array.sv\n', encoding='utf-8')
            code, lines = run_check(['--config', config, CASES / 'clean.sv'])
        self.assertEqual(code, 2)

    def test_script_exit_codes(self):
        """명령줄로 직접 실행 : 깨끗한 조각은 0, 걸리는 조각은 1이고 위반 줄을 표준 출력에 낸다."""
        script = HERE / 'check_portability.py'
        clean = subprocess.run([sys.executable, '-B', script, CASES / 'clean.sv'],
                               capture_output=True, text=True, timeout=60)
        self.assertEqual(clean.returncode, 0)
        self.assertEqual(clean.stdout, '')

        dirty = subprocess.run([sys.executable, '-B', script, CASES / 'l04_default_nettype.sv'],
                               capture_output=True, text=True, timeout=60)
        self.assertEqual(dirty.returncode, 1)
        self.assertIn(':9: L04 ', dirty.stdout)


#------------------------------------------------------------
# 구조 검사 (--yosys) : Yosys가 있을 때만
#------------------------------------------------------------
@unittest.skipUnless(check_portability.find_tool('yosys'), 'yosys가 없다')
class YosysTest(unittest.TestCase):
    """Yosys + slang 구조 검사. 깨끗한 조각과 래치 조각, 그리고 Y01·Y02·Y04."""

    def run_yosys(self, top, paths, extra=()):
        """--yosys --top top으로 돌린다. 로그는 build/lint/ 아래 임시 폴더에 쓰고 지운다."""
        with build_folder() as folder:
            arguments = ['--yosys', '--top', top, '--build-dir', folder] + list(extra) + list(paths)
            return run_check(arguments)

    def test_clean(self):
        """깨끗한 조각 : 위반 0."""
        code, lines = self.run_yosys('clean', [CASES / 'clean.sv'])
        self.assertEqual(lines, [])
        self.assertEqual(code, 0)

    def test_comb_latch(self):
        """always_comb 래치 : check -assert의 조합 되먹임(Y03) 한 줄, 위치는 q = d 줄."""
        code, lines = self.run_yosys('y03_comb_latch', [CASES / 'y03_comb_latch.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(19, 'Y03')])
        self.assertIn('logic loop', lines[0])

    def test_always_latch_cell(self):
        """always_latch : 글자 검사 L10과 래치 셀 Y02 (비트마다 나온 같은 줄은 한 번만)."""
        code, lines = self.run_yosys('l10_always_latch', [CASES / 'l10_always_latch.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(16, 'L10'), (16, 'Y02')])

    def test_unknown_primitive(self):
        """정의 없는 제조사 primitive : 글자 검사 L01과 읽기 오류 Y01이 세 곳마다."""
        code, lines = self.run_yosys('l01_vendor_primitive', [CASES / 'l01_vendor_primitive.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(18, 'L01'), (18, 'Y01'), (23, 'L01'), (23, 'Y01'),
                                              (31, 'L01'), (31, 'Y01')])

    def test_blackbox_cell(self):
        """내용 없는 모듈의 인스턴스 : 합성 뒤 정의 없는 셀(Y04), 위치는 인스턴스 줄."""
        code, lines = self.run_yosys('y04_blackbox_cell', [CASES / 'y04_blackbox_cell.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(24, 'Y04')])
        self.assertIn('y04_ext_macro', lines[0])

    def test_blackbox_cell_allowed_as_wrapper(self):
        """--memory-wrapper로 허용한 모듈의 셀은 위반이 아니다."""
        code, lines = self.run_yosys('y04_blackbox_cell', [CASES / 'y04_blackbox_cell.sv'],
                                     ['--memory-wrapper', 'y04_ext_macro'])
        self.assertEqual(lines, [])
        self.assertEqual(code, 0)


#------------------------------------------------------------
# 린트 (--verilator) : Verilator가 있을 때만
#------------------------------------------------------------
@unittest.skipUnless(check_portability.find_tool('verilator'), 'verilator가 없다')
class VerilatorTest(unittest.TestCase):
    """verilator --lint-only -Wall. 깨끗한 조각과 래치 조각."""

    def run_verilator(self, top, paths):
        """--verilator --top top으로 돌린다. 로그는 build/lint/ 아래 임시 폴더에 쓰고 지운다."""
        with build_folder() as folder:
            arguments = ['--verilator', '--top', top, '--build-dir', folder] + list(paths)
            return run_check(arguments)

    def test_clean(self):
        """깨끗한 조각 : 경고 0."""
        code, lines = self.run_verilator('clean', [CASES / 'clean.sv'])
        self.assertEqual(lines, [])
        self.assertEqual(code, 0)

    def test_comb_latch(self):
        """always_comb 래치 : LATCH 경고 한 줄이 V01 한 줄이 된다 (위치는 always_comb 줄)."""
        code, lines = self.run_verilator('y03_comb_latch', [CASES / 'y03_comb_latch.sv'])
        self.assertEqual(code, 1)
        self.assertEqual(found_pairs(lines), [(17, 'V01')])
        self.assertIn('LATCH', lines[0])


if __name__ == '__main__':
    unittest.main()

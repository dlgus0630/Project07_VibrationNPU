"""생성물 시험 : 결정성, 머리말(do not edit, 사양 SHA-256, HW_ID), --check, 명령줄 오류,
그리고 도구 확인(Verilator 린트와 구조체 배치 시뮬레이션, Vivado xvlog, flow/lint 이식성 검사, C 컴파일러).

실행 (저장소 루트에서) : python3 -B -m unittest discover -s spec -p 'test_*.py' -v
도구가 없으면 그 시험은 건너뛴다(skip). 건너뛴 시험은 통과가 아니다.
"""
from pathlib import Path
import hashlib
import subprocess
import sys
import unittest

from spec_test_helpers import (REPO, cc_path, generate, load_generated_module, replace_once, run_generator,
                               small_spec_text, verilator_path, work_dir, write_spec, xvlog_path)


OUTPUT_NAMES = ('accel_spec_pkg.sv', 'accel_spec.py', 'accel_spec.h')
PORTABILITY_CHECKER = REPO / 'flow' / 'lint' / 'check_portability.py'


def read_bytes(folder, name):
    """folder/name의 바이트."""
    return (Path(folder) / name).read_bytes()


def run_tool(command, cwd):
    """외부 도구를 돌린다. CompletedProcess를 돌려준다 (표준 출력과 표준 오류를 합친 글은 stdout)."""
    arguments = []
    for part in command:
        arguments.append(str(part))
    return subprocess.run(arguments, cwd=cwd, timeout=600, text=True,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT)


class DeterminismTest(unittest.TestCase):
    """같은 사양이면 같은 생성물."""

    def test_two_runs_give_identical_files(self):
        with work_dir() as first, work_dir() as second:
            first_out = generate(first, small_spec_text())
            second_out = generate(second, small_spec_text())
            self.assertEqual(read_bytes(first_out, 'accel_spec_pkg.sv'), read_bytes(second_out, 'accel_spec_pkg.sv'))
            self.assertEqual(read_bytes(first_out, 'accel_spec.py'), read_bytes(second_out, 'accel_spec.py'))
            self.assertEqual(read_bytes(first_out, 'accel_spec.h'), read_bytes(second_out, 'accel_spec.h'))

    def test_spec_in_another_folder_gives_identical_files(self):
        # 머리말에는 사양 파일 이름만 적고 폴더 경로는 적지 않는다
        with work_dir() as folder:
            first_out = generate(folder, small_spec_text())
            deeper = Path(folder) / 'deeper' / 'place'
            deeper.mkdir(parents=True)
            second_out = generate(deeper, small_spec_text())
            self.assertEqual(read_bytes(first_out, 'accel_spec_pkg.sv'), read_bytes(second_out, 'accel_spec_pkg.sv'))
            self.assertEqual(read_bytes(first_out, 'accel_spec.py'), read_bytes(second_out, 'accel_spec.py'))
            self.assertEqual(read_bytes(first_out, 'accel_spec.h'), read_bytes(second_out, 'accel_spec.h'))


class HeaderTest(unittest.TestCase):
    """생성물 머리말 : 직접 고치지 말 것, 사양 파일의 SHA-256, HW_ID 값."""

    @classmethod
    def setUpClass(cls):
        cls.folder = work_dir()
        cls.out = generate(cls.folder.name, small_spec_text())
        cls.digest = hashlib.sha256(small_spec_text().encode('utf-8')).hexdigest()

    @classmethod
    def tearDownClass(cls):
        cls.folder.cleanup()

    def test_every_output_says_do_not_edit(self):
        self.assertIn('do not edit', (self.out / 'accel_spec_pkg.sv').read_text(encoding='utf-8'))
        self.assertIn('do not edit', (self.out / 'accel_spec.py').read_text(encoding='utf-8'))
        self.assertIn('do not edit', (self.out / 'accel_spec.h').read_text(encoding='utf-8'))

    def test_every_output_names_spec_file_and_its_sha256(self):
        expected = f'원본 : small.toml (SHA-256 {self.digest})'
        self.assertIn(expected, (self.out / 'accel_spec_pkg.sv').read_text(encoding='utf-8'))
        self.assertIn(expected, (self.out / 'accel_spec.py').read_text(encoding='utf-8'))
        self.assertIn(expected, (self.out / 'accel_spec.h').read_text(encoding='utf-8'))

    def test_hw_id_is_first_32_bits_of_sha256(self):
        hw_id = int(self.digest[:8], 16)
        module = load_generated_module(self.out)
        self.assertEqual(module.HW_ID_VALUE, hw_id)
        self.assertEqual(module.SPEC_SHA256, self.digest)
        sv_text = (self.out / 'accel_spec_pkg.sv').read_text(encoding='utf-8')
        self.assertIn(f"localparam logic [31:0] HW_ID_VALUE = 32'h{self.digest[:8].upper()};", sv_text)
        self.assertIn(f"localparam logic [255:0] SPEC_SHA256 = 256'h{self.digest};", sv_text)
        c_text = (self.out / 'accel_spec.h').read_text(encoding='utf-8')
        self.assertIn(f'#define ACCEL_HW_ID_VALUE 0x{self.digest[:8]}u', c_text)
        self.assertIn(f'#define ACCEL_SPEC_SHA256 "{self.digest}"', c_text)

    def test_comment_edit_changes_hw_id(self):
        # HW_ID는 파일 바이트의 해시라 주석 한 줄도 HW_ID를 바꾼다
        edited = small_spec_text() + '# 주석 한 줄\n'
        with work_dir() as folder:
            module = load_generated_module(generate(folder, edited))
        self.assertEqual(module.HW_ID_VALUE, int(hashlib.sha256(edited.encode('utf-8')).hexdigest()[:8], 16))
        self.assertNotEqual(module.HW_ID_VALUE, int(self.digest[:8], 16))


class CheckModeTest(unittest.TestCase):
    """--check : 생성물이 사양에서 다시 만든 것과 같은지. 다르면 종료 코드 4, 아무것도 쓰지 않는다."""

    def test_fresh_outputs_pass(self):
        with work_dir() as folder:
            out = generate(folder, small_spec_text())
            result = run_generator('--spec', Path(folder) / 'small.toml', '--check', out)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn('생성물 확인 통과', result.stdout)

    def test_one_character_changed_in_sv_package(self):
        with work_dir() as folder:
            out = generate(folder, small_spec_text())
            package = out / 'accel_spec_pkg.sv'
            changed = replace_once(package.read_text(encoding='utf-8'), 'LAYERS_MAX = 4;', 'LAYERS_MAX = 5;')
            package.write_text(changed, encoding='utf-8')
            result = run_generator('--spec', Path(folder) / 'small.toml', '--check', out)
            self.assertEqual(result.returncode, 4)
            self.assertIn('accel_spec_pkg.sv : 사양에서 다시 만든 것과 다르다', result.stderr)
            self.assertNotIn('accel_spec.h :', result.stderr)
            # --check는 고치지 않는다
            self.assertEqual(package.read_text(encoding='utf-8'), changed)

    def test_one_character_changed_in_c_header(self):
        with work_dir() as folder:
            out = generate(folder, small_spec_text())
            header = out / 'accel_spec.h'
            changed = replace_once(header.read_text(encoding='utf-8'), '#define ACCEL_LAYERS_MAX 4u', '#define ACCEL_LAYERS_MAX 5u')
            header.write_text(changed, encoding='utf-8')
            result = run_generator('--spec', Path(folder) / 'small.toml', '--check', out)
            self.assertEqual(result.returncode, 4)
            self.assertIn('accel_spec.h : 사양에서 다시 만든 것과 다르다', result.stderr)

    def test_missing_python_module(self):
        with work_dir() as folder:
            out = generate(folder, small_spec_text())
            (out / 'accel_spec.py').unlink()
            result = run_generator('--spec', Path(folder) / 'small.toml', '--check', out)
            self.assertEqual(result.returncode, 4)
            self.assertIn('accel_spec.py : 없다', result.stderr)

    def test_spec_comment_edit_after_generation(self):
        # 사양 파일만 고치고 다시 만들지 않으면 세 파일 모두 다르다 (머리말의 SHA-256과 HW_ID)
        with work_dir() as folder:
            out = generate(folder, small_spec_text())
            write_spec(folder, small_spec_text() + '# 주석 한 줄\n')
            result = run_generator('--spec', Path(folder) / 'small.toml', '--check', out)
            self.assertEqual(result.returncode, 4)
            self.assertIn('accel_spec_pkg.sv : 사양에서 다시 만든 것과 다르다', result.stderr)
            self.assertIn('accel_spec.py : 사양에서 다시 만든 것과 다르다', result.stderr)
            self.assertIn('accel_spec.h : 사양에서 다시 만든 것과 다르다', result.stderr)

    def test_spec_error_leaves_existing_outputs_untouched(self):
        # 이미 만든 생성물이 있는 폴더에 틀린 사양으로 --out을 해도 생성물이 그대로다
        with work_dir() as folder:
            out = generate(folder, small_spec_text())
            before = read_bytes(out, 'accel_spec_pkg.sv')
            wrong = replace_once(small_spec_text(), 'bias_width = 20', 'bias_width = 25')
            spec_path = write_spec(folder, wrong, name='wrong.toml')
            result = run_generator('--spec', spec_path, '--out', out)
            self.assertEqual(result.returncode, 1)
            self.assertIn('아무것도 쓰지 않았다', result.stderr)
            self.assertEqual(read_bytes(out, 'accel_spec_pkg.sv'), before)


class CommandLineTest(unittest.TestCase):
    """명령줄 사용법 오류는 종료 코드 2."""

    def test_missing_spec_file(self):
        with work_dir() as folder:
            result = run_generator('--spec', Path(folder) / 'none.toml', '--out', Path(folder) / 'out')
            self.assertEqual(result.returncode, 2)
            self.assertIn('사용법 오류 : 사양 파일', result.stderr)
            self.assertFalse((Path(folder) / 'out').exists())

    def test_no_mode_given(self):
        result = run_generator('--spec', 'spec/test_specs/small.toml')
        self.assertEqual(result.returncode, 2)

    def test_both_modes_given(self):
        with work_dir() as folder:
            result = run_generator('--spec', 'spec/test_specs/small.toml', '--out', folder, '--check', folder)
            self.assertEqual(result.returncode, 2)

    def test_target_is_a_file(self):
        with work_dir() as folder:
            plain_file = Path(folder) / 'plain.txt'
            plain_file.write_text('x\n', encoding='utf-8')
            result = run_generator('--spec', 'spec/test_specs/small.toml', '--out', plain_file)
            self.assertEqual(result.returncode, 2)
            self.assertIn('폴더가 아니다', result.stderr)

    def test_output_name_taken_by_folder(self):
        # accel_spec.py 자리에 폴더가 있으면 쓰기 전에 거부한다. 앞 순서의 accel_spec_pkg.sv도 바뀌지 않는다
        with work_dir() as folder:
            out = Path(folder) / 'out'
            (out / 'accel_spec.py').mkdir(parents=True)
            (out / 'accel_spec_pkg.sv').write_text('BEFORE\n', encoding='utf-8')
            result = run_generator('--spec', 'spec/test_specs/small.toml', '--out', out)
            self.assertEqual(result.returncode, 2)
            self.assertIn('accel_spec.py가 파일이 아니다', result.stderr)
            self.assertEqual((out / 'accel_spec_pkg.sv').read_text(encoding='utf-8'), 'BEFORE\n')
            self.assertFalse((out / 'accel_spec.h').exists())


# Verilator 제어 파일 : 패키지 파일 안의 UNUSEDPARAM만 끈다. 패키지는 상수를 모아 둔 것이라
# 한 모듈이 모든 상수를 쓰지 않는다. 사양 하위 집합은 패키지 안에 린트 주석을 두지 않는다
VERILATOR_CONTROL = """`verilator_config
lint_off -rule UNUSEDPARAM -file "*/accel_spec_pkg.sv"
"""

# 패키지 형식을 쓰는 작은 모듈 : 모든 입력을 쓰고 모든 출력을 구동한다
USER_MODULE = """`timescale 1ns/1ps

module use_pkg
   import accel_spec_pkg::*;
(
   input  desc_t      desc_in,
   input  rq_entry_t  entry_in,
   input  axi_addr_t  addr,
   output desc_t      desc_out,
   output rq_entry_t  entry_out,
   output logic       is_ctrl
);

   assign desc_out  = desc_in;
   assign entry_out = entry_in;
   assign is_ctrl   = (addr == REG_CTRL);

endmodule
"""

# 구조체 배치 시뮬레이션 : 워드를 패키지 구조체로 바꿔 필드를 출력한다 (워드 6이 MSB 쪽)
LAYOUT_TB = """`timescale 1ns/1ps

module tb_layout;
   import accel_spec_pkg::*;

   desc_t     desc;
   rq_entry_t entry;

   initial begin
      desc  = desc_t'({32'h00000005, 32'h0000002D, 32'h00000000, 32'h00000000,
                       32'h00000046, 32'h00000045, 32'h000000D9});
      entry = rq_entry_t'({32'h0000C3E8, 32'h000FFFFD});
      $display("kind=%0d act=%0d last=%0d src=%0d dst=%0d kernel=%0d stride=%0d pad=%0d",
               desc.kind, desc.act, desc.last, desc.src, desc.dst, desc.kernel, desc.stride, desc.pad);
      $display("in_ch=%0d out_ch=%0d in_len=%0d out_len=%0d src_off=%0d dst_off=%0d w_off=%0d q_off=%0d",
               desc.in_ch, desc.out_ch, desc.in_len, desc.out_len, desc.src_off, desc.dst_off, desc.w_off,
               desc.q_off);
      $display("bias=%0d mult=%0d shift=%0d", entry.bias, entry.mult, entry.shift);
      $finish;
   end

endmodule
"""

# C 시험 프로그램 : 같은 FC 디스크립터와 재양자화 항목을 인코딩해 워드를 출력하고, 폭 밖 값은 -1인지 본다
C_PROGRAM = """#include <stdio.h>
#include "accel_spec.h"

int main(void)
{
    accel_desc_t desc = {0};
    accel_desc_t back = {0};
    accel_rq_entry_t entry = {0};
    accel_rq_entry_t entry_back = {0};
    uint32_t words[ACCEL_DESC_WORDS];
    uint32_t rq_words[ACCEL_RQ_WORDS];
    unsigned index;

    desc.kind = ACCEL_KIND_FC;
    desc.act = ACCEL_ACT_NONE;
    desc.last = 1u;
    desc.src = ACCEL_BUF_ACT_A;
    desc.dst = ACCEL_BUF_RESULT;
    desc.in_ch = 5u;
    desc.out_ch = 4u;
    desc.in_len = 6u;
    desc.out_len = 1u;
    desc.w_off = 45u;
    desc.q_off = 5u;
    if (accel_desc_encode(&desc, words) != 0) {
        return 1;
    }
    for (index = 0; index < ACCEL_DESC_WORDS; index++) {
        printf("desc %u 0x%08lx\\n", index, (unsigned long)words[index]);
    }
    if (accel_desc_decode(words, &back) != 0 || back.w_off != 45u || back.dst != ACCEL_BUF_RESULT) {
        return 2;
    }

    entry.bias = -3;
    entry.mult = 1000u;
    entry.shift = 12u;
    if (accel_rq_entry_encode(&entry, rq_words) != 0) {
        return 3;
    }
    printf("rq 0 0x%08lx\\n", (unsigned long)rq_words[0]);
    printf("rq 1 0x%08lx\\n", (unsigned long)rq_words[1]);
    if (accel_rq_entry_decode(rq_words, &entry_back) != 0 || entry_back.bias != -3) {
        return 4;
    }

    desc.kernel = 8u;
    printf("kernel 8 -> %d\\n", accel_desc_encode(&desc, words));
    entry.bias = 524288;
    printf("bias 524288 -> %d\\n", accel_rq_entry_encode(&entry, rq_words));
    return 0;
}
"""


class ToolTest(unittest.TestCase):
    """생성물을 실제 도구에 넣어 본다. 도구가 없으면 건너뛴다."""

    @classmethod
    def setUpClass(cls):
        cls.folder = work_dir()
        cls.out = generate(cls.folder.name, small_spec_text())
        cls.package = cls.out / 'accel_spec_pkg.sv'

    @classmethod
    def tearDownClass(cls):
        cls.folder.cleanup()

    @unittest.skipUnless(verilator_path(), 'Verilator가 없다')
    def test_verilator_lint_package_alone_only_unused_parameters(self):
        # 패키지만 -Wall로 보면 쓰이지 않은 상수 경고(UNUSEDPARAM)만 나오고 다른 경고·오류는 없다
        result = run_tool([verilator_path(), '--lint-only', '-Wall', self.package], cwd=self.out)
        warning_lines = []
        error_lines = []
        for line in result.stdout.splitlines():
            if line.startswith('%Warning-'):
                warning_lines.append(line)
            if line.startswith('%Error') and 'Exiting due to' not in line:
                error_lines.append(line)
        self.assertEqual(error_lines, [], result.stdout)
        self.assertGreater(len(warning_lines), 0, result.stdout)
        for line in warning_lines:
            self.assertTrue(line.startswith('%Warning-UNUSEDPARAM:'), line)

    @unittest.skipUnless(verilator_path(), 'Verilator가 없다')
    def test_verilator_lint_with_control_file_and_user_module(self):
        # 패키지 파일의 UNUSEDPARAM만 끄는 제어 파일 + 형식을 쓰는 모듈 : 경고 0
        control = self.out / 'accel_spec.vlt'
        control.write_text(VERILATOR_CONTROL, encoding='utf-8')
        user = self.out / 'use_pkg.sv'
        user.write_text(USER_MODULE, encoding='utf-8')
        result = run_tool([verilator_path(), '--lint-only', '-Wall', '--top-module', 'use_pkg',
                           control, self.package, user], cwd=self.out)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertNotIn('%Warning', result.stdout)
        self.assertNotIn('%Error', result.stdout)

    @unittest.skipUnless(verilator_path(), 'Verilator가 없다')
    def test_verilator_struct_layout_matches_python_encoder(self):
        # 준비 : FC 디스크립터 워드와 재양자화 항목 워드 (test_descriptor.py의 손 계산 값)
        module = load_generated_module(self.out)
        desc = module.decode_descriptor([0xD9, 0x45, 0x46, 0, 0, 0x2D, 0x05])
        entry = module.decode_requant_entry([0x000FFFFD, 0x0000C3E8])
        build = self.out / 'layout_build'
        tb = self.out / 'tb_layout.sv'
        tb.write_text(LAYOUT_TB, encoding='utf-8')
        # 실행
        compiled = run_tool([verilator_path(), '--binary', '--top-module', 'tb_layout', '-Mdir', build,
                             '-o', 'tb_layout', self.package, tb], cwd=self.out)
        self.assertEqual(compiled.returncode, 0, compiled.stdout[-3000:])
        simulated = run_tool([build / 'tb_layout'], cwd=self.out)
        self.assertEqual(simulated.returncode, 0, simulated.stdout)
        # 확인 : SV 구조체 필드 = Python 디코더 필드
        expected_line_1 = (f'kind={desc.kind} act={desc.act} last={desc.last} src={desc.src} dst={desc.dst} '
                           f'kernel={desc.kernel} stride={desc.stride} pad={desc.pad}')
        expected_line_2 = (f'in_ch={desc.in_ch} out_ch={desc.out_ch} in_len={desc.in_len} out_len={desc.out_len} '
                           f'src_off={desc.src_off} dst_off={desc.dst_off} w_off={desc.w_off} q_off={desc.q_off}')
        expected_line_3 = f'bias={entry.bias} mult={entry.mult} shift={entry.shift}'
        self.assertIn(expected_line_1, simulated.stdout)
        self.assertIn(expected_line_2, simulated.stdout)
        self.assertIn(expected_line_3, simulated.stdout)
        self.assertIn('bias=-3 mult=1000 shift=12', simulated.stdout)

    @unittest.skipUnless(xvlog_path(), 'Vivado xvlog가 없다')
    def test_xvlog_compiles_package(self):
        # xvlog는 현재 폴더에 기록 파일을 남기므로 생성물 폴더 아래의 빈 폴더에서 돌린다
        run_folder = self.out / 'xvlog_run'
        run_folder.mkdir()
        result = run_tool([xvlog_path(), '-sv', self.package], cwd=run_folder)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertNotIn('WARNING:', result.stdout)
        self.assertNotIn('ERROR:', result.stdout)

    def test_portability_text_checks_pass(self):
        # flow/lint 이식성 검사 (글 검사, 핵심 범위)
        result = run_tool([sys.executable, '-B', PORTABILITY_CHECKER, self.package], cwd=REPO)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn('위반 0건', result.stdout)

    @unittest.skipUnless(cc_path(), 'C 컴파일러 cc가 없다')
    def test_c_header_syntax_with_warnings(self):
        result = run_tool([cc_path(), '-fsyntax-only', '-Wall', '-Wextra', self.out / 'accel_spec.h'], cwd=self.out)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(result.stdout, '')

    @unittest.skipUnless(cc_path(), 'C 컴파일러 cc가 없다')
    def test_c_encoder_matches_python_encoder(self):
        # 준비 : Python 인코더의 워드
        module = load_generated_module(self.out)
        fc = module.Descriptor(kind=module.KIND_FC, act=module.ACT_NONE, last=1, src=module.BUF_ACT_A,
                               dst=module.BUF_RESULT, kernel=0, stride=0, pad=0, in_ch=5, out_ch=4, in_len=6,
                               out_len=1, src_off=0, dst_off=0, w_off=45, q_off=5)
        python_words = module.encode_descriptor(fc)
        python_rq = module.encode_requant_entry(module.RequantEntry(bias=-3, mult=1000, shift=12))
        program = self.out / 'c_check.c'
        program.write_text(C_PROGRAM, encoding='utf-8')
        binary = self.out / 'c_check'
        # 실행
        compiled = run_tool([cc_path(), '-std=c99', '-Wall', '-Wextra', '-pedantic', '-o', binary, program], cwd=self.out)
        self.assertEqual(compiled.returncode, 0, compiled.stdout)
        self.assertEqual(compiled.stdout, '')
        ran = run_tool([binary], cwd=self.out)
        self.assertEqual(ran.returncode, 0, ran.stdout)
        # 확인
        self.assertIn(f'desc 0 0x{python_words[0]:08x}', ran.stdout)
        self.assertIn(f'desc 1 0x{python_words[1]:08x}', ran.stdout)
        self.assertIn(f'desc 2 0x{python_words[2]:08x}', ran.stdout)
        self.assertIn(f'desc 5 0x{python_words[5]:08x}', ran.stdout)
        self.assertIn(f'desc 6 0x{python_words[6]:08x}', ran.stdout)
        self.assertIn(f'rq 0 0x{python_rq[0]:08x}', ran.stdout)
        self.assertIn(f'rq 1 0x{python_rq[1]:08x}', ran.stdout)
        self.assertIn('rq 0 0x000ffffd', ran.stdout)
        self.assertIn('kernel 8 -> -1', ran.stdout)
        self.assertIn('bias 524288 -> -1', ran.stdout)


if __name__ == '__main__':
    unittest.main()

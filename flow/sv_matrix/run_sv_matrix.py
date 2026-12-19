#!/usr/bin/env python3
"""v2 0-1 SystemVerilog 도구 호환 매트릭스 실행기.

    python3 flow/sv_matrix/run_sv_matrix.py [--case r01_counter]

행(문법 사례)마다 열(도구) 8개를 README 2절 순서대로 돌린다. 열마다 함수 하나이고,
열의 로그와 산출물은 build/sv_matrix/run_*/<행>/<열>/ 에 남는다 (build/는 Git 제외).
계획과 열마다 통과 기준은 같은 폴더의 README.md다.

음성 사례 (README 5절) : R01을 돌릴 때만 cases/negative/r01_implicit_net.sv를 vl_lint와 같은 옵션으로
검사한다. 매트릭스 칸이 아니므로 results.json의 r01_negative 키와 summary.md의 음성 사례 절에 따로 적는다.
형식 검증 행(R11 ~ R13)의 음성 사례(거짓 속성)는 다르다. sby 열이 거짓 속성 작업으로 돌리고 칸 판정에 넣는다.

칸 상태 (실행기가 정함) :
    PASS   열의 통과 기준을 채움
    FAIL   끝까지 돌았지만 TB가 틀린 값을 찾음 (TEST FAIL, $error)
    ERROR  도구가 거부했거나(문법·합성 오류) 끝까지 돌지 못함 (시간 초과, 비정상 종료, PASS 줄 없음)
    NA     해당 없음
○·△·× 기호는 사람이 로그를 읽고 정한다. 실행기는 상태, 사유, 경고 줄 수, 로그 이름만 모은다.

칸이 FAIL이나 ERROR여도 종료 코드는 0이다 (매트릭스는 실패도 결과로 남긴다).
도구 실행 파일이 없어 돌릴 수 없을 때만 1로 끝난다.
"""
from pathlib import Path
from typing import NamedTuple
import argparse
import json
import re
import shutil
import sys

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / 'flow' / 'common'))
import sim_runner  # noqa: E402  도구 실행(execute)과 xsim 판정(judge_tool, judge_simulation)을 같이 쓴다

# 도구 위치 : 저장소 밖 ~/tools (설치 기록 ~/tools/INSTALLED.txt). PATH에 없으므로 전체 경로로 부른다.
OSS_BIN = Path.home() / 'tools/oss-cad-suite-20261211/oss-cad-suite/bin'
SV2V = Path.home() / 'tools/sv2v-v0.0.13/sv2v-Linux/sv2v'
VIVADO = sim_runner.VIVADO_BIN
GLBL = Path('/tools/Xilinx/Vivado/2024.2/data/verilog/src/glbl.v')
PART = 'xc7z020clg400-1'

# 도구 한 번의 벽시계 제한 (초). 넘으면 sim_runner.execute가 프로세스 묶음을 끝내고 칸은 ERROR가 된다.
VIVADO_SYNTH_S = 120
VERILATOR_BUILD_S = 120
SBY_S = 120
TOOL_S = 60

# 표와 summary.md의 열 순서 (README 2절)
COLUMNS = ('xsim', 'viv_syn', 'vl_lint', 'vl_sim', 'ys_sv', 'ys_slang', 'sv2v_ys', 'sby')


class Formal(NamedTuple):
    """sby 열의 형식 검증 정의. 작업 두 개를 돌린다 (run_sby).

    참 속성 작업   : 설계 파일의 `ifdef FORMAL 구역 속성. 기대 결과 PASS (증명 성공)
    거짓 속성 작업 : 음성 사례의 거짓 속성. 기대 결과 FAIL (반례)
    """
    true_top: str        # 참 속성 작업의 최상위 모듈
    true_sources: list   # 참 속성 작업의 소스, 읽는 순서대로
    false_top: str       # 거짓 속성 작업의 최상위 모듈 (음성 사례)
    false_sources: list  # 거짓 속성 작업의 소스, 읽는 순서대로
    depth: int           # 증명 깊이 (.sby [options]의 depth)


class Case(NamedTuple):
    """매트릭스의 행 하나."""
    name: str              # 행 이름 (결과 폴더 이름)
    top: str               # 합성·린트 최상위 모듈
    tb: str                # TB 최상위 모듈 ("TEST PASS <tb>" 줄의 이름)
    sources: list          # 설계 소스, 읽는 순서대로 (패키지 먼저)
    packages: list         # sources 가운데 패키지 파일 (넷리스트 시뮬레이션에서 TB가 import한다)
    tb_source: Path        # TB 소스
    formal: Formal | None  # 형식 검증 행(R11 ~ R13)의 sby 작업 정의, 다른 행은 None (sby 열 NA)


CASE_DIR = HERE / 'cases'
NEGATIVE_DIR = CASE_DIR / 'negative'
TB_DIR = HERE / 'tb'

# R01 : logic, always_ff, always_comb, 이름 붙인 블록 (4비트 카운터). 음성 사례는 check_r01_implicit_net이 본다.
R01 = Case(
    name='r01_counter',
    top='r01_counter',
    tb='tb_r01_counter',
    sources=[CASE_DIR / 'r01_counter.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r01_counter.sv',
    formal=None,
)

# R02 : package, 모듈 머리 import, localparam, typedef(스칼라) (패키지 형식으로 폭을 정한 load 레지스터)
R02 = Case(
    name='r02_pkg_reg',
    top='r02_pkg_reg',
    tb='tb_r02_pkg_reg',
    sources=[CASE_DIR / 'r02_width_pkg.sv', CASE_DIR / 'r02_pkg_reg.sv'],
    packages=[CASE_DIR / 'r02_width_pkg.sv'],
    tb_source=TB_DIR / 'tb_r02_pkg_reg.sv',
    formal=None,
)

# R03 : typedef enum 상태 기계 (3상태 FSM, 상태 출력).
#       TB는 state_code를 비트 값으로 확인하고 패키지를 import하지 않으므로 packages는 비운다.
R03 = Case(
    name='r03_enum_fsm',
    top='r03_enum_fsm',
    tb='tb_r03_enum_fsm',
    sources=[CASE_DIR / 'r03_fsm_pkg.sv', CASE_DIR / 'r03_enum_fsm.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r03_enum_fsm.sv',
    formal=None,
)

# R04a : 안쪽 모듈 사이 구조체 포트 (결정 B가 허용하는 쓰임). 최상위 포트는 평범한 벡터다.
R04A = Case(
    name='r04a_struct_top',
    top='r04a_struct_top',
    tb='tb_r04a_struct_top',
    sources=[CASE_DIR / 'r04_struct_pkg.sv', CASE_DIR / 'r04a_struct_stage.sv', CASE_DIR / 'r04a_struct_top.sv'],
    packages=[CASE_DIR / 'r04_struct_pkg.sv'],
    tb_source=TB_DIR / 'tb_r04a_struct_top.sv',
    formal=None,
)

# R04b : 최상위 포트에 구조체 (결정 B의 △ 기록용). 대표 사례였던 행이라 파일 이름과 행 이름은 그대로 둔다.
R04B = Case(
    name='r04_struct_port',
    top='r04_struct_port',
    tb='tb_r04_struct_port',
    sources=[CASE_DIR / 'r04_struct_pkg.sv', CASE_DIR / 'r04_struct_port.sv'],
    packages=[CASE_DIR / 'r04_struct_pkg.sv'],
    tb_source=TB_DIR / 'tb_r04_struct_port.sv',
    formal=None,
)

# R05a : 다차원 packed 포트를 안쪽 모듈 사이에서만 쓴다 (R04a와 같은 구성). 최상위 포트는 1차원 벡터다.
R05A = Case(
    name='r05a_packed_top',
    top='r05a_packed_top',
    tb='tb_r05a_packed_top',
    sources=[CASE_DIR / 'r05_packed_bytes.sv', CASE_DIR / 'r05a_packed_top.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r05a_packed_top.sv',
    formal=None,
)

# R05b : 최상위 포트에 packed 2차원 (△ 기록용). 바이트 선택과 전체 대입. 파일 이름과 행 이름은 그대로 둔다.
R05B = Case(
    name='r05_packed_bytes',
    top='r05_packed_bytes',
    tb='tb_r05_packed_bytes',
    sources=[CASE_DIR / 'r05_packed_bytes.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r05_packed_bytes.sv',
    formal=None,
)

# R06 : generate for·if, $clog2, parameter int (매개변수로 폭과 단 수가 바뀌는 지연선, 기본값 WIDTH 8 · DEPTH 5)
R06 = Case(
    name='r06_delay_line',
    top='r06_delay_line',
    tb='tb_r06_delay_line',
    sources=[CASE_DIR / 'r06_delay_line.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r06_delay_line.sv',
    formal=None,
)

# R07 : function automatic (모듈 안 포화 덧셈 함수)
R07 = Case(
    name='r07_sat_add',
    top='r07_sat_add',
    tb='tb_r07_sat_add',
    sources=[CASE_DIR / 'r07_sat_add.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r07_sat_add.sv',
    formal=None,
)

# R08 : interface, modport (금지 후보). 최상위 포트는 1차원 벡터, 안에서 인터페이스로 두 모듈을 잇는다.
R08 = Case(
    name='r08_iface_top',
    top='r08_iface_top',
    tb='tb_r08_iface_top',
    sources=[CASE_DIR / 'r08_link_if.sv', CASE_DIR / 'r08_sender.sv', CASE_DIR / 'r08_receiver.sv',
             CASE_DIR / 'r08_iface_top.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r08_iface_top.sv',
    formal=None,
)

# R09 : unique case, priority case (금지 후보). 맞는 항목이 없는 sel 3에서 도구마다 어떻게 하는지 본다.
R09 = Case(
    name='r09_unique_case',
    top='r09_unique_case',
    tb='tb_r09_unique_case',
    sources=[CASE_DIR / 'r09_unique_case.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r09_unique_case.sv',
    formal=None,
)

# R10 : '0, '1, 'x 채움. 'x 대입의 도구별 값은 TB가 INFO 줄로 기록만 한다.
R10 = Case(
    name='r10_fill',
    top='r10_fill',
    tb='tb_r10_fill',
    sources=[CASE_DIR / 'r10_fill.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r10_fill.sv',
    formal=None,
)

# R14a : unpacked 배열 포트를 안쪽 모듈 사이에서만 쓴다. 최상위 포트는 1차원 벡터다.
R14A = Case(
    name='r14a_unpacked_top',
    top='r14a_unpacked_top',
    tb='tb_r14a_unpacked_top',
    sources=[CASE_DIR / 'r14_unpacked_sum.sv', CASE_DIR / 'r14a_unpacked_top.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r14a_unpacked_top.sv',
    formal=None,
)

# R14b : 최상위 포트에 unpacked 배열 (금지 후보, △·× 기록용)
R14B = Case(
    name='r14_unpacked_sum',
    top='r14_unpacked_sum',
    tb='tb_r14_unpacked_sum',
    sources=[CASE_DIR / 'r14_unpacked_sum.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r14_unpacked_sum.sv',
    formal=None,
)

# R11 : `ifdef FORMAL 구역 안의 즉시 assert와 $past (형식 검증 행의 대표 사례). 카운터는 R01과 같다.
#       sby 열은 참 속성 작업(설계 파일)과 거짓 속성 작업(음성 사례 r11_false_property)을 돌린다.
R11 = Case(
    name='r11_counter_formal',
    top='r11_counter_formal',
    tb='tb_r11_counter_formal',
    sources=[CASE_DIR / 'r11_counter_formal.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r11_counter_formal.sv',
    formal=Formal(
        true_top='r11_counter_formal',
        true_sources=[CASE_DIR / 'r11_counter_formal.sv'],
        false_top='r11_false_property',
        false_sources=[CASE_DIR / 'r11_counter_formal.sv', NEGATIVE_DIR / 'r11_false_property.sv'],
        depth=20,
    ),
)

# R12 : 동시 assertion (assert property, |->, ##n, disable iff). `ifdef FORMAL 구역 안에 이름표를 붙인 모듈 항목으로 둔다.
#       sby 열은 참 속성 작업(설계 파일)과 거짓 속성 작업(음성 사례 r12_false_property, 지연을 1로 잘못 적음)을 돌린다.
R12 = Case(
    name='r12_delay2',
    top='r12_delay2',
    tb='tb_r12_delay2',
    sources=[CASE_DIR / 'r12_delay2.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r12_delay2.sv',
    formal=Formal(
        true_top='r12_delay2',
        true_sources=[CASE_DIR / 'r12_delay2.sv'],
        false_top='r12_false_property',
        false_sources=[CASE_DIR / 'r12_delay2.sv', NEGATIVE_DIR / 'r12_false_property.sv'],
        depth=20,
    ),
)

# R13 : bind (설계 파일을 고치지 않고 검사 모듈을 밖에서 붙인다). 설계와 TB는 R01 파일을 그대로 쓰므로
#       sby 밖의 열은 R01을 다시 시험하는 셈이다. 검사 모듈과 bind 문은 sby 작업에만 들어간다.
R13 = Case(
    name='r13_bind',
    top='r01_counter',
    tb='tb_r01_counter',
    sources=[CASE_DIR / 'r01_counter.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r01_counter.sv',
    formal=Formal(
        true_top='r01_counter',
        true_sources=[CASE_DIR / 'r01_counter.sv', CASE_DIR / 'r13_counter_checker.sv', CASE_DIR / 'r13_bind.sv'],
        false_top='r01_counter',
        false_sources=[CASE_DIR / 'r01_counter.sv', NEGATIVE_DIR / 'r13_false_checker.sv'],
        depth=20,
    ),
)

# R15 : signed 선언, signed 곱셈, 부호 확장, 산술 시프트 (0-2 mac_pipe의 전제). INT8 × INT8 곱을 26비트로 누산한다.
R15 = Case(
    name='r15_signed_mac',
    top='r15_signed_mac',
    tb='tb_r15_signed_mac',
    sources=[CASE_DIR / 'r15_signed_mac.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r15_signed_mac.sv',
    formal=None,
)

# R16 : 모듈 안 unpacked 메모리 배열 (C 형식 크기 선언), 변수 인덱스 동기 쓰기와 조합 읽기 (0-2 async_fifo의 전제).
R16 = Case(
    name='r16_mem_array',
    top='r16_mem_array',
    tb='tb_r16_mem_array',
    sources=[CASE_DIR / 'r16_mem_array.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r16_mem_array.sv',
    formal=None,
)

# R17 : 이름 붙인 signed 형(typedef), 이름 형 캐스트, signed 형 포트 (C01 · C02 · C03 · C06). TB는 패키지를 import하지 않는다.
R17 = Case(
    name='r17_signed_types',
    top='r17_signed_types',
    tb='tb_r17_signed_types',
    sources=[CASE_DIR / 'r17_types_pkg.sv', CASE_DIR / 'r17_int8_mul.sv', CASE_DIR / 'r17_signed_types.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r17_signed_types.sv',
    formal=None,
)

# R18 : 식의 폭·부호 규칙 (C04 부분 선택, C07 signed 비교, C10 단항 음수, C12 연결 안 곱, C30 ?:, C35 signed·unsigned 비교).
R18 = Case(
    name='r18_expr_rules',
    top='r18_expr_rules',
    tb='tb_r18_expr_rules',
    sources=[CASE_DIR / 'r18_expr_rules.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r18_expr_rules.sv',
    formal=None,
)

# R19 : 가변량 시프트와 축약 OR (C08 signed >>>, C09 <<, C39 |x). 시프트 양은 입력 신호다.
R19 = Case(
    name='r19_shift_reduce',
    top='r19_shift_reduce',
    tb='tb_r19_shift_reduce',
    sources=[CASE_DIR / 'r19_shift_reduce.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r19_shift_reduce.sv',
    formal=None,
)

# R20 : 가변 위치 부분 선택 [base +: 8] (C13 조합 읽기, C14 레지스터 바이트 쓰기). base는 {lane, 3'b000}이다.
R20 = Case(
    name='r20_indexed_part_select',
    top='r20_indexed_part_select',
    tb='tb_r20_indexed_part_select',
    sources=[CASE_DIR / 'r20_indexed_part_select.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r20_indexed_part_select.sv',
    formal=None,
)

# R21 : 동기 읽기 메모리 (C15 동기 읽기, C18 같은 주소 읽는 중 쓰기). 한 always_ff에서 쓰기와 읽기를 한다.
R21 = Case(
    name='r21_sync_read_mem',
    top='r21_sync_read_mem',
    tb='tb_r21_sync_read_mem',
    sources=[CASE_DIR / 'r21_sync_read_mem.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r21_sync_read_mem.sv',
    formal=None,
)

# R22 : 절차적 for (C24 function automatic 안, C25 always_ff 리셋 안, C27 always_comb 안). 반복 횟수는 상수다.
R22 = Case(
    name='r22_procedural_for',
    top='r22_procedural_for',
    tb='tb_r22_procedural_for',
    sources=[CASE_DIR / 'r22_procedural_for.sv'],
    packages=[],
    tb_source=TB_DIR / 'tb_r22_procedural_for.sv',
    formal=None,
)

CASES = [R01, R02, R03, R04A, R04B, R05A, R05B, R06, R07, R08, R09, R10, R14A, R14B, R11, R12, R13, R15, R16,
         R17, R18, R19, R20, R21, R22]


#------------------------------------------------------------
# 공통 도움 함수
#------------------------------------------------------------
def count_warnings(log):
    """로그의 경고 줄 수. 경고 줄의 머리는 도구마다 다르다.

    WARNING: 와 CRITICAL WARNING: (Vivado, xvlog, xelab, xsim), %Warning (Verilator), Warning: (Yosys, sv2v)
    """
    count = 0
    for line in log.read_text(encoding='utf-8', errors='replace').splitlines():
        if line.startswith(('WARNING:', 'CRITICAL WARNING:', '%Warning', 'Warning:')):
            count += 1
    return count


def column_result(status, reason, folder, logs):
    """열 결과 하나. warnings는 이 열이 남긴 로그 전체의 경고 줄 수다."""
    warnings = 0
    for log in logs:
        warnings += count_warnings(folder / log)
    return dict(status=status, reason=reason, warnings=warnings, logs=logs)


def matrix_status(runner_status):
    """sim_runner.judge_simulation의 상태를 칸 상태로 바꾼다.

    PASS와 FAIL은 그대로 쓰고, 나머지(TIMEOUT, SIM_ERROR, INCOMPLETE)는 끝까지 돌지 못한 것이므로 ERROR다.
    """
    if runner_status in ('PASS', 'FAIL'):
        return runner_status
    return 'ERROR'


def first_verilator_error(output):
    """Verilator 출력의 첫 %Error 줄. 없으면 마지막 줄."""
    lines = [line.strip() for line in output.splitlines() if line.strip()]
    for line in lines:
        if '%Error' in line:
            return line
    return lines[-1] if lines else 'no output'


def simulate_netlist(case, folder, netlist_files, xelab_extra):
    """합성한 넷리스트를 RTL과 같은 TB로 xsim에서 돌린다. 돌려주는 값 : (칸 상태, 사유, 로그 이름 목록)

    TB를 돌리는 시뮬레이터를 xsim 하나로 고정한다. 그래야 칸마다 결과 차이가 합성 앞단에서만 나온다 (README 2절).
    넷리스트에는 설계 모듈만 있고 패키지가 없다. TB가 패키지를 import하므로 패키지 소스도 같이 컴파일한다.
    xelab_extra : Vivado 넷리스트는 두 번째 최상위 glbl과 UNISIM 라이브러리(-L unisims_ver)를 넘긴다.
    --timescale 1ns/1ps : Yosys write_verilog 넷리스트에는 `timescale이 없다. TB는 timeunit을 쓰므로 그대로 엮으면
                          XSIM 43-4099 오류가 난다. timescale이 없는 모듈에만 1ns/1ps를 주고, `timescale이 있는
                          Vivado 넷리스트는 바뀌지 않는다. 컴파일 순서(패키지가 먼저 오는지)에 기대지 않으려는 것이다.
    """
    logs = []
    snapshot = case.tb + '_netlist'

    xvlog = sim_runner.execute([VIVADO / 'xvlog', '-sv', '--nolog'] + case.packages + netlist_files + [case.tb_source],
                               folder, folder / 'netlist_xvlog.log', TOOL_S)
    logs.append('netlist_xvlog.log')
    status, reason = sim_runner.judge_tool(xvlog, 'ERROR')
    if status:
        return 'ERROR', 'netlist xvlog : ' + reason, logs

    xelab = sim_runner.execute([VIVADO / 'xelab', '--nolog', '--timescale', '1ns/1ps', case.tb] + xelab_extra
                               + ['-s', snapshot],
                               folder, folder / 'netlist_xelab.log', TOOL_S)
    logs.append('netlist_xelab.log')
    status, reason = sim_runner.judge_tool(xelab, 'ERROR')
    if status:
        return 'ERROR', 'netlist xelab : ' + reason, logs

    xsim = sim_runner.execute([VIVADO / 'xsim', snapshot, '-runall', '--nolog'],
                              folder, folder / 'netlist_xsim.log', TOOL_S)
    logs.append('netlist_xsim.log')
    status, reason = sim_runner.judge_simulation(xsim, case.tb)
    return matrix_status(status), f'netlist xsim {status} : {reason}', logs


#------------------------------------------------------------
# 열 함수 : 열마다 하나, README 2절 순서
#------------------------------------------------------------
def run_xsim(case, folder):
    """xsim 열 : RTL과 TB를 xvlog -sv → xelab → xsim -runall로 돌린다."""
    folder.mkdir(parents=True)
    logs = []
    snapshot = case.tb + '_rtl'

    xvlog = sim_runner.execute([VIVADO / 'xvlog', '-sv', '--nolog'] + case.sources + [case.tb_source],
                               folder, folder / 'xvlog.log', TOOL_S)
    logs.append('xvlog.log')
    status, reason = sim_runner.judge_tool(xvlog, 'ERROR')
    if status:
        return column_result('ERROR', 'xvlog : ' + reason, folder, logs)

    xelab = sim_runner.execute([VIVADO / 'xelab', '--nolog', case.tb, '-s', snapshot],
                               folder, folder / 'xelab.log', TOOL_S)
    logs.append('xelab.log')
    status, reason = sim_runner.judge_tool(xelab, 'ERROR')
    if status:
        return column_result('ERROR', 'xelab : ' + reason, folder, logs)

    xsim = sim_runner.execute([VIVADO / 'xsim', snapshot, '-runall', '--nolog'],
                              folder, folder / 'xsim.log', TOOL_S)
    logs.append('xsim.log')
    status, reason = sim_runner.judge_simulation(xsim, case.tb)
    return column_result(matrix_status(status), f'xsim {status} : {reason}', folder, logs)


def run_vivado_synth(case, folder):
    """viv_syn 열 : Vivado out of context 합성 → funcsim 넷리스트를 같은 TB로 xsim."""
    folder.mkdir(parents=True)
    logs = []

    synth = sim_runner.execute([VIVADO / 'vivado', '-mode', 'batch', '-nojournal', '-nolog',
                                '-source', HERE / 'vivado_synth.tcl',
                                '-tclargs', case.top, PART, folder] + case.sources,
                               folder, folder / 'vivado.log', VIVADO_SYNTH_S)
    logs.append('vivado.log')
    status, reason = sim_runner.judge_tool(synth, 'ERROR')
    if status:
        return column_result('ERROR', 'vivado : ' + reason, folder, logs)

    netlist = folder / (case.top + '_funcsim.v')
    status, reason, sim_logs = simulate_netlist(case, folder, [netlist, GLBL], ['glbl', '-L', 'unisims_ver'])
    logs += sim_logs
    return column_result(status, reason, folder, logs)


def run_verilator_lint(case, folder):
    """vl_lint 열 : verilator --lint-only -Wall로 설계 소스만 검사한다 (TB 없음).

    통과 기준은 오류 0이고 경고는 기록만 한다 (README 2절). -Wall 경고는 그대로 두면 종료 코드를 1로
    만들어 오류와 구별되지 않으므로 -Wno-fatal을 붙인다. 경고는 로그에 그대로 남고 warnings로 센다.
    """
    folder.mkdir(parents=True)
    logs = []

    lint = sim_runner.execute([OSS_BIN / 'verilator', '--lint-only', '-Wall', '-Wno-fatal',
                               '--top-module', case.top] + case.sources,
                              folder, folder / 'verilator_lint.log', TOOL_S)
    logs.append('verilator_lint.log')
    if lint['timed_out']:
        return column_result('ERROR', f'verilator : wall-clock limit {TOOL_S} s passed', folder, logs)
    if lint['returncode'] != 0 or '%Error' in lint['output']:
        reason = f'verilator : exit code {lint["returncode"]}: {first_verilator_error(lint["output"])}'
        return column_result('ERROR', reason, folder, logs)
    return column_result('PASS', 'verilator --lint-only : no %Error', folder, logs)


def run_verilator_sim(case, folder):
    """vl_sim 열 : verilator --binary --timing으로 RTL과 TB를 빌드해 실행한다.

    통과 기준 : 실행 종료 코드 0, "TEST PASS <tb>" 줄이 하나, %Error 줄 없음 (README 2절).
    TB의 $error는 Verilator에서 "%Error: … Assertion failed in … TCn FAIL : …"로 찍히고,
    기본 설정(+verilator+error+limit 1)에서는 첫 $error에서 시뮬레이션이 멈춘다.
    """
    folder.mkdir(parents=True)
    logs = []
    binary = folder / 'obj_dir' / ('V' + case.tb)

    build = sim_runner.execute([OSS_BIN / 'verilator', '--binary', '--timing', '--top-module', case.tb,
                                '--Mdir', folder / 'obj_dir'] + case.sources + [case.tb_source],
                               folder, folder / 'verilator_build.log', VERILATOR_BUILD_S)
    logs.append('verilator_build.log')
    if build['timed_out']:
        return column_result('ERROR', f'verilator build : wall-clock limit {VERILATOR_BUILD_S} s passed',
                             folder, logs)
    if build['returncode'] != 0 or not binary.is_file():
        reason = f'verilator build : exit code {build["returncode"]}: {first_verilator_error(build["output"])}'
        return column_result('ERROR', reason, folder, logs)

    run = sim_runner.execute([binary], folder, folder / 'verilator_run.log', TOOL_S)
    logs.append('verilator_run.log')
    lines = run['output'].splitlines()
    if run['timed_out']:
        return column_result('ERROR', f'run : wall-clock limit {TOOL_S} s passed', folder, logs)
    for line in lines:
        if 'TEST FAIL' in line or 'Assertion failed' in line:
            return column_result('FAIL', 'run : ' + line.strip(), folder, logs)
    if run['returncode'] != 0:
        reason = f'run : exit code {run["returncode"]}: {first_verilator_error(run["output"])}'
        return column_result('ERROR', reason, folder, logs)
    for line in lines:
        if '%Error' in line:
            return column_result('ERROR', 'run : ' + line.strip(), folder, logs)
    marker = re.compile(r'TEST PASS ' + re.escape(case.tb) + r'(?![A-Za-z0-9_])')
    passes = [line.strip() for line in lines if marker.search(line)]
    if len(passes) != 1:
        return column_result('ERROR', f'run : "TEST PASS {case.tb}" printed {len(passes)} times', folder, logs)
    return column_result('PASS', 'run : ' + passes[0], folder, logs)


def run_yosys_sv(case, folder):
    """ys_sv 열 : Yosys read_verilog -sv → synth → write_verilog, 넷리스트를 같은 TB로 xsim."""
    folder.mkdir(parents=True)
    logs = []
    netlist = folder / (case.top + '_netlist.v')

    files = ' '.join(str(source) for source in case.sources)
    script = f'read_verilog -sv {files}; synth -top {case.top}; write_verilog -noattr {netlist}'
    synth = sim_runner.execute([OSS_BIN / 'yosys', '-p', script], folder, folder / 'yosys.log', TOOL_S)
    logs.append('yosys.log')
    status, reason = sim_runner.judge_tool(synth, 'ERROR')
    if status:
        return column_result('ERROR', 'yosys : ' + reason, folder, logs)

    status, reason, sim_logs = simulate_netlist(case, folder, [netlist], [])
    logs += sim_logs
    return column_result(status, reason, folder, logs)


def run_yosys_slang(case, folder):
    """ys_slang 열 : Yosys + slang 플러그인 read_slang → synth → write_verilog, 넷리스트를 같은 TB로 xsim."""
    folder.mkdir(parents=True)
    logs = []
    netlist = folder / (case.top + '_netlist.v')

    files = ' '.join(str(source) for source in case.sources)
    script = f'read_slang {files} --top {case.top}; synth -top {case.top}; write_verilog -noattr {netlist}'
    synth = sim_runner.execute([OSS_BIN / 'yosys', '-m', 'slang', '-p', script],
                               folder, folder / 'yosys.log', TOOL_S)
    logs.append('yosys.log')
    status, reason = sim_runner.judge_tool(synth, 'ERROR')
    if status:
        return column_result('ERROR', 'yosys : ' + reason, folder, logs)

    status, reason, sim_logs = simulate_netlist(case, folder, [netlist], [])
    logs += sim_logs
    return column_result(status, reason, folder, logs)


def run_sv2v_yosys(case, folder):
    """sv2v_ys 열 : sv2v로 Verilog-2005로 바꾼 뒤 Yosys read_verilog → synth → write_verilog, 같은 TB로 xsim."""
    folder.mkdir(parents=True)
    logs = []
    converted = folder / (case.top + '_sv2v.v')
    netlist = folder / (case.top + '_netlist.v')

    sv2v = sim_runner.execute([SV2V] + case.sources + ['-w', converted], folder, folder / 'sv2v.log', TOOL_S)
    logs.append('sv2v.log')
    status, reason = sim_runner.judge_tool(sv2v, 'ERROR')
    if status:
        return column_result('ERROR', 'sv2v : ' + reason, folder, logs)

    script = f'read_verilog {converted}; synth -top {case.top}; write_verilog -noattr {netlist}'
    synth = sim_runner.execute([OSS_BIN / 'yosys', '-p', script], folder, folder / 'yosys.log', TOOL_S)
    logs.append('yosys.log')
    status, reason = sim_runner.judge_tool(synth, 'ERROR')
    if status:
        return column_result('ERROR', 'yosys : ' + reason, folder, logs)

    status, reason, sim_logs = simulate_netlist(case, folder, [netlist], [])
    logs += sim_logs
    return column_result(status, reason, folder, logs)


def write_sby_file(path, top, sources, depth):
    """sby 작업 파일 하나를 쓴다.

    mode prove : 기본 단계(BMC)와 귀납 단계를 같이 돌려 속성이 언제나 맞는지 증명한다.
    엔진       : smtbmc에 풀이기 yices (OSS CAD Suite bin의 yices-smt2)
    앞단       : 결정 C(README 7절)에 따라 slang. -D FORMAL로 설계 파일의 `ifdef FORMAL 구역을 넣는다.
    [files]    : sby가 작업 폴더의 src/에 복사한다. [script]는 그 src/에서 돌므로 파일 이름만 쓴다.
    """
    names = ' '.join(source.name for source in sources)
    files = '\n'.join(str(source) for source in sources)
    text = ('[options]\n'
            'mode prove\n'
            f'depth {depth}\n'
            '\n'
            '[engines]\n'
            'smtbmc yices\n'
            '\n'
            '[script]\n'
            'plugin -i slang\n'
            f'read_slang -D FORMAL {names} --top {top}\n'
            f'prep -top {top}\n'
            '\n'
            '[files]\n'
            f'{files}\n')
    path.write_text(text, encoding='utf-8')


def sby_outcome(run):
    """sby 작업 하나의 결과. 돌려주는 값 : (결과 낱말, 사유 글)

    결과 낱말은 sby 마지막 줄 "DONE (PASS, rc=0)"의 괄호 안 첫 낱말이다 (PASS, FAIL, UNKNOWN, ERROR 등).
    DONE 줄이 없거나 시간을 넘기면 ERROR다. 사유 글은 DONE 줄의 [작업 이름]부터 끝까지이고,
    반례가 있으면 sby가 찍은 "failed assertion …" 줄을 덧붙인다 (어느 속성이 어디서 깨졌는지).
    PASS나 FAIL이 아니면 첫 ERROR: 줄을 덧붙인다 (앞단이 어디서 무엇을 거부했는지, 예 : base: 파일:줄: ERROR: …).
    """
    if run['timed_out']:
        return 'ERROR', f'wall-clock limit {SBY_S} s passed'

    done_line = ''
    failed_line = ''
    first_error = ''
    for line in run['output'].splitlines():
        if ' DONE (' in line:
            done_line = line.strip()
        if 'failed assertion' in line:
            failed_line = line.split('failed assertion', 1)[1].strip()
        if 'ERROR:' in line and not first_error:
            first_error = line[line.find(']') + 1:].strip()

    if not done_line:
        lines = [line.strip() for line in run['output'].splitlines() if line.strip()]
        last = lines[-1] if lines else 'no output'
        return 'ERROR', f'exit code {run["returncode"]}: no DONE line: {last}'

    word = re.search(r'DONE \((\w+)', done_line).group(1)
    text = done_line[done_line.find('['):]
    if failed_line:
        text += f', failed assertion {failed_line}'
    if word not in ('PASS', 'FAIL') and first_error:
        text += f', first error {first_error}'
    return word, text


def run_sby(case, folder):
    """sby 열 : 형식 검증 행(R11 ~ R13)만 돌린다. 형식 검증 정의(case.formal)가 없으면 NA.

    작업 두 개를 차례로 돌린다. 작업마다 .sby 파일을 이 열 폴더에 쓰고 sby -f로 돌린다.
        참 속성 작업   : <행>_true.sby,  기대 결과 PASS (증명 성공)
        거짓 속성 작업 : <행>_false.sby, 기대 결과 FAIL (반례). FAIL이 나와야 증명기가 속성을 실제로 검사한 것이다.
    판정 : 어느 작업이든 PASS나 FAIL로 끝나지 못하면(ERROR, UNKNOWN, 시간 초과) ERROR,
           참 속성 작업 PASS이고 거짓 속성 작업 FAIL이면 PASS, 그 밖에는 FAIL.
    PATH : OSS CAD Suite의 bin/sby는 셸 감싸개로, 자기 bin 폴더를 PATH 앞에 넣은 뒤 sby를 부른다.
           그래서 sby가 부르는 yosys, yosys-smtbmc, yices-smt2를 같은 bin에서 찾는다.
           실행기는 PATH를 바꾸지 않고 sby만 전체 경로로 부른다.
    로그 : 작업마다 sby 콘솔(sby_true.log, sby_false.log)과, 있으면 모델을 만든 Yosys 로그(<작업>/model/design.log).
           경고 줄 수는 Yosys 로그에서 센다 (sby 콘솔 줄은 "SBY"로 시작해 경고로 세지 않는다).
    """
    if case.formal is None:
        return dict(status='NA', reason='assertion 행이 아님', warnings=0, logs=[])
    folder.mkdir(parents=True)
    logs = []
    formal = case.formal

    # 참 속성 작업 : 설계 파일의 속성, 기대 PASS
    true_job = case.name + '_true'
    write_sby_file(folder / (true_job + '.sby'), formal.true_top, formal.true_sources, formal.depth)
    true_run = sim_runner.execute([OSS_BIN / 'sby', '-f', true_job + '.sby'],
                                  folder, folder / 'sby_true.log', SBY_S)
    logs.append('sby_true.log')
    if (folder / true_job / 'model' / 'design.log').is_file():
        logs.append(f'{true_job}/model/design.log')
    true_word, true_text = sby_outcome(true_run)

    # 거짓 속성 작업 : 음성 사례의 거짓 속성, 기대 FAIL (반례)
    false_job = case.name + '_false'
    write_sby_file(folder / (false_job + '.sby'), formal.false_top, formal.false_sources, formal.depth)
    false_run = sim_runner.execute([OSS_BIN / 'sby', '-f', false_job + '.sby'],
                                   folder, folder / 'sby_false.log', SBY_S)
    logs.append('sby_false.log')
    if (folder / false_job / 'model' / 'design.log').is_file():
        logs.append(f'{false_job}/model/design.log')
    false_word, false_text = sby_outcome(false_run)

    # 판정
    reason = f'true job (expect PASS) {true_text} / false job (expect FAIL) {false_text}'
    if true_word not in ('PASS', 'FAIL') or false_word not in ('PASS', 'FAIL'):
        status = 'ERROR'
    elif true_word == 'PASS' and false_word == 'FAIL':
        status = 'PASS'
    else:
        status = 'FAIL'
    return column_result(status, reason, folder, logs)


#------------------------------------------------------------
# 음성 사례 : 매트릭스 칸이 아니다. summary.md의 음성 사례 절에 따로 적는다 (README 5절)
#------------------------------------------------------------
def check_r01_implicit_net(folder):
    """R01 음성 사례 : 선언하지 않은 net 두 곳을 vl_lint가 IMPLICIT 경고로 잡는지 본다 (결정 A, README 7절).

    음성 파일만 vl_lint 열과 같은 옵션(verilator --lint-only -Wall -Wno-fatal)으로 검사하고,
    두 이름의 %Warning-IMPLICIT 줄을 따로 찾는다.
        undeclared_assign_net : assign 왼쪽에 선언 없이 쓴 이름
        undeclared_port_net   : 하위 모듈 출력 포트에 선언 없이 연결한 이름
    판정 : 두 줄이 모두 있으면 PASS, 하나라도 없으면 FAIL.
    이름은 따옴표까지 맞춰 %Warning-IMPLICIT로 시작하는 줄에서만 찾는다. Verilator가 그 다음 줄에 덧붙이는
    "Suggested alternative: '…'" 줄은 다른 이름을 담고 있지만 %Warning-IMPLICIT로 시작하지 않으므로 세지 않는다.
    """
    # 준비 : 검사할 음성 파일과 로그 이름
    folder.mkdir(parents=True)
    source = NEGATIVE_DIR / 'r01_implicit_net.sv'
    log = 'verilator_lint.log'

    # 실행 : 음성 파일 하나만 린트
    lint = sim_runner.execute([OSS_BIN / 'verilator', '--lint-only', '-Wall', '-Wno-fatal',
                               '--top-module', 'r01_implicit_net', source],
                              folder, folder / log, TOOL_S)

    # 확인 (가) : assign 왼쪽의 undeclared_assign_net을 IMPLICIT로 잡았는가
    assign_match = re.search(r"^%Warning-IMPLICIT:.*'undeclared_assign_net'.*$", lint['output'], re.MULTILINE)
    if assign_match:
        assign_found = True
        assign_line = assign_match.group(0).strip()
    else:
        assign_found = False
        assign_line = ''

    # 확인 (나) : 인스턴스 포트에 연결한 undeclared_port_net을 IMPLICIT로 잡았는가
    port_match = re.search(r"^%Warning-IMPLICIT:.*'undeclared_port_net'.*$", lint['output'], re.MULTILINE)
    if port_match:
        port_found = True
        port_line = port_match.group(0).strip()
    else:
        port_found = False
        port_line = ''

    # 판정 : 두 곳을 모두 잡았을 때만 PASS
    if assign_found and port_found:
        status = 'PASS'
    else:
        status = 'FAIL'

    return dict(status=status,
                source=source.relative_to(ROOT).as_posix(),
                undeclared_assign_net=dict(found=assign_found, line=assign_line),
                undeclared_port_net=dict(found=port_found, line=port_line),
                warnings=count_warnings(folder / log),
                logs=[log])


#------------------------------------------------------------
# 결과 출력
#------------------------------------------------------------
def cell(result):
    """표 칸 : 상태와 경고 줄 수. 예 : PASS (경고 2)"""
    return f'{result["status"]} (경고 {result["warnings"]})'


def table_header():
    return '| 행 | ' + ' | '.join(COLUMNS) + ' |'


def table_row(name, row):
    return '| ' + name + ' | ' + ' | '.join(cell(row[column]) for column in COLUMNS) + ' |'


def print_cell(case, column, result):
    print(f'  {case.name} {column} : {result["status"]} (경고 {result["warnings"]}) {result["reason"]}', flush=True)


def found_text(entry):
    """음성 사례에서 이름 하나의 검출 여부를 글로 쓴다."""
    if entry['found']:
        return '검출'
    return '검출 안 됨'


def print_r01_negative(result):
    print(f'  r01_negative : {result["status"]} (경고 {result["warnings"]}) '
          f'undeclared_assign_net {found_text(result["undeclared_assign_net"])}, '
          f'undeclared_port_net {found_text(result["undeclared_port_net"])}', flush=True)


def write_summary(run, results, r01_negative):
    """summary.md : 행마다 칸 상태 표, 그 아래에 칸마다 사유와 로그 위치, 끝에 음성 사례 절.

    r01_negative : check_r01_implicit_net의 결과. R01을 돌리지 않았으면 None이다.
    """
    lines = ['# SV 도구 호환 매트릭스 실행 결과',
             '',
             f'실행 폴더 : {run.relative_to(ROOT).as_posix()}',
             '',
             '칸은 실행기의 상태와 경고 줄 수다. ○·△·× 기호는 사람이 로그를 읽고 정한다 '
             '(flow/sv_matrix/README.md 4절).',
             '',
             table_header(),
             '|---|' + '---|' * len(COLUMNS)]
    for name, row in results.items():
        lines.append(table_row(name, row))
    lines += ['', '## 칸별 사유와 로그', '']
    for name, row in results.items():
        for column in COLUMNS:
            result = row[column]
            logs = ', '.join(f'{name}/{column}/{log}' for log in result['logs']) or '없음'
            lines.append(f'- {name} {column} : {result["status"]}, 경고 {result["warnings"]}, '
                         f'{result["reason"]} (로그 : {logs})')

    # 음성 사례 절 : 매트릭스 칸이 아니다 (README 5절)
    lines += ['', '## 음성 사례', '',
              '도구가 잡아야 하는 잘못을 일부러 넣은 파일의 검사 결과다. 매트릭스 칸이 아니다 (README 5절).',
              '']
    if r01_negative is None:
        lines.append('- 이번 실행에는 음성 사례가 없다 (R01을 돌리지 않음)')
    else:
        assign = r01_negative['undeclared_assign_net']
        port = r01_negative['undeclared_port_net']
        lines.append(f'- r01_negative : {r01_negative["status"]}, 경고 {r01_negative["warnings"]}, '
                     f'{r01_negative["source"]}를 verilator --lint-only -Wall -Wno-fatal로 검사 '
                     f'(로그 : {R01.name}/negative/{r01_negative["logs"][0]})')
        lines.append(f'  - undeclared_assign_net (assign 왼쪽) : {found_text(assign)} {assign["line"]}')
        lines.append(f'  - undeclared_port_net (인스턴스 포트 연결) : {found_text(port)} {port["line"]}')
    (run / 'summary.md').write_text('\n'.join(lines) + '\n', encoding='utf-8')


def check_tools():
    """실행기가 부르는 도구 파일이 모두 있는지 본다. 하나라도 없으면 매트릭스를 돌릴 수 없으므로 1로 끝낸다."""
    needed = [VIVADO / 'vivado', VIVADO / 'xvlog', VIVADO / 'xelab', VIVADO / 'xsim', GLBL,
              OSS_BIN / 'verilator', OSS_BIN / 'yosys', OSS_BIN / 'sby', SV2V]
    missing = [str(path) for path in needed if not path.is_file()]
    # verilator --binary는 C++ 빌드에 make와 g++를 쓴다
    for program in ('make', 'g++'):
        if shutil.which(program) is None:
            missing.append(program)
    if missing:
        print('Missing tool: ' + ', '.join(missing), file=sys.stderr)
        sys.exit(1)


#------------------------------------------------------------
# 실행 : 행마다 열 함수 8개를 차례로 부른다
#------------------------------------------------------------
def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--case', choices=[case.name for case in CASES], help='이 행만 돌린다 (없으면 모든 행)')
    args = parser.parse_args()
    check_tools()

    run = sim_runner.new_run_folder('build/sv_matrix')
    results = {}
    r01_negative = None
    for case in CASES:
        if args.case and case.name != args.case:
            continue
        case_folder = run / case.name
        row = {}

        row['xsim'] = run_xsim(case, case_folder / 'xsim')
        print_cell(case, 'xsim', row['xsim'])
        row['viv_syn'] = run_vivado_synth(case, case_folder / 'viv_syn')
        print_cell(case, 'viv_syn', row['viv_syn'])
        row['vl_lint'] = run_verilator_lint(case, case_folder / 'vl_lint')
        print_cell(case, 'vl_lint', row['vl_lint'])
        row['vl_sim'] = run_verilator_sim(case, case_folder / 'vl_sim')
        print_cell(case, 'vl_sim', row['vl_sim'])
        row['ys_sv'] = run_yosys_sv(case, case_folder / 'ys_sv')
        print_cell(case, 'ys_sv', row['ys_sv'])
        row['ys_slang'] = run_yosys_slang(case, case_folder / 'ys_slang')
        print_cell(case, 'ys_slang', row['ys_slang'])
        row['sv2v_ys'] = run_sv2v_yosys(case, case_folder / 'sv2v_ys')
        print_cell(case, 'sv2v_ys', row['sv2v_ys'])
        row['sby'] = run_sby(case, case_folder / 'sby')
        print_cell(case, 'sby', row['sby'])

        results[case.name] = row

        # R01을 돌릴 때만 음성 사례도 검사한다 (매트릭스 칸이 아님)
        if case.name == R01.name:
            r01_negative = check_r01_implicit_net(case_folder / 'negative')
            print_r01_negative(r01_negative)

    print(table_header())
    for name, row in results.items():
        print(table_row(name, row))

    # results.json : 행 이름마다 열 결과, R01을 돌렸으면 r01_negative 키에 음성 사례 결과
    report = dict(results)
    if r01_negative is not None:
        report['r01_negative'] = r01_negative
    (run / 'results.json').write_text(json.dumps(report, indent=2, ensure_ascii=False) + '\n', encoding='utf-8')
    write_summary(run, results, r01_negative)
    print(f'결과 : {run / "results.json"}, {run / "summary.md"}')
    return 0


if __name__ == '__main__':
    sys.exit(main())

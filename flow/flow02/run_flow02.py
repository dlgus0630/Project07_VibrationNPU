#!/usr/bin/env python3
"""v2 0-2 흐름 시험 실행기 (mac_pipe, async_fifo).

    python3 flow/flow02/run_flow02.py [--module mac_pipe|async_fifo] [--only lint|tb|formal|fpga|gls]

두 선택 모두 없으면 모든 작업을 돈다. 작업은 lint → tb → formal → fpga → gls 순서로 돌고,
작업마다 함수 하나다. 작업의 로그와 산출물은 build/flow02/run_*/<작업 이름>/ 에 남는다 (build/는 Git 제외).
작업 목록, 기준, 근거 문서는 같은 폴더의 README.md다.

작업 상태 (실행기가 정함) :
    PASS   작업의 기준을 채움
    FAIL   끝까지 돌았지만 기준을 못 채움 (린트 경고, TB가 틀린 값을 찾음, 증명 반례, CDC 기준 불합격)
    ERROR  도구가 거부했거나 끝까지 돌지 못함 (문법 오류, 시간 초과, 비정상 종료, 소스 없음, 넷리스트 없음)
    NA     해당 없음

gls 작업은 같은 실행의 fpga 작업이 만든 넷리스트를 쓴다. 그래서 --only gls만 돌리면 gls 작업은 모두 ERROR다.
ASIC 흐름은 flow/asic/run_asic.py로 따로 돌리고, 이 실행기에는 아직 넣지 않았다 (summary.md에 한 줄로 적는다).

종료 코드 : 고른 작업이 모두 PASS면 0, 하나라도 PASS가 아니면 1, 도구 실행 파일이 없으면 2.
"""
from pathlib import Path
import argparse
import json
import math
import re
import shutil
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'flow' / 'common'))
import sim_runner  # noqa: E402  도구 실행(execute), xsim 판정(judge_tool, judge_simulation), 실행 폴더, sha256을 같이 쓴다

# 도구 위치 : 저장소 밖 ~/tools (설치 기록 ~/tools/INSTALLED.txt). PATH에 없으므로 전체 경로로 부른다.
OSS_BIN = Path.home() / 'tools/oss-cad-suite-20261211/oss-cad-suite/bin'
VIVADO = sim_runner.VIVADO_BIN
GLBL = Path('/tools/Xilinx/Vivado/2024.2/data/verilog/src/glbl.v')

# 도구 한 번의 벽시계 제한 (초). 넘으면 sim_runner.execute가 프로세스 묶음을 끝내고 작업은 ERROR가 된다.
TOOL_S = 60                # xvlog, xelab, xsim, Verilator가 만든 실행 파일
VERILATOR_BUILD_S = 300    # verilator --binary (C++ 빌드 포함)
LINT_S = 120               # verilator --lint-only
SBY_MAC_S = 900            # mac_pipe prove·cover 한 번 (작업 m1 m2 m3를 함께)
SBY_FIFO_PROVE_S = 3600    # async_fifo prove (확인용 구현에서 약 15분)
SBY_FIFO_COVER_S = 600     # async_fifo cover
VIVADO_FLOW_S = 1800       # run_fpga.tcl 한 번 (합성 → 배치 → 배선 → 보고서)

# 작업자 RTL (아직 저장소에 없을 수 있다. 작업마다 시작할 때 있는지 본다)
MAC_PIPE = ROOT / 'rtl/core/mac_pipe.sv'
SYNC_2FF = ROOT / 'rtl/common/sync_2ff.sv'
ASYNC_FIFO = ROOT / 'rtl/common/async_fifo.sv'

# TB (tb/README.md)
TB_MAC_PIPE = ROOT / 'tb/tb_mac_pipe.sv'
TB_ASYNC_FIFO = ROOT / 'tb/tb_async_fifo.sv'

# 형식 검증 (formal/*/README.md). .sby의 [files]가 ../../rtl/… 상대 경로라 sby는 이 폴더에서 부른다.
FORMAL_MAC = ROOT / 'formal/mac_pipe'
FORMAL_FIFO = ROOT / 'formal/async_fifo'
MAC_CHECKER = FORMAL_MAC / 'mac_pipe_checker.sv'
MAC_BIND = FORMAL_MAC / 'mac_pipe_bind.sv'
FIFO_CHECKER = FORMAL_FIFO / 'async_fifo_checker.sv'
FIFO_BIND = FORMAL_FIFO / 'async_fifo_bind.sv'

# FPGA 흐름 (flow/fpga/README.md). sync_2ff.xdc는 run_fpga.tcl이 소스에 sync_2ff.sv가 있을 때 스스로 읽는다.
FPGA_DIR = ROOT / 'flow/fpga'
RUN_FPGA = FPGA_DIR / 'run_fpga.tcl'
MAC_XDC = ROOT / 'constraints/fpga/mac_pipe.xdc'
FIFO_XDC = ROOT / 'constraints/fpga/async_fifo.xdc'
SYNC_XDC = ROOT / 'constraints/fpga/sync_2ff.xdc'
FPGA_OUT = 'out'   # fpga 작업 폴더 안의 run_fpga.tcl 출력 폴더 (보고서, <최상위>_funcsim.v)

# async_fifo FPGA 기준 (FPGA README 3절)
ASYNC_REG_CELLS = 16                    # 2단 × (ADDR_W 3 + 1)비트 × 2방향
ALLOWED_CDC_RULES = ('CDC-3', 'CDC-6')  # route_cdc.rpt 규칙 표에 나와도 되는 ID
GRAY_BITS = 4                           # 방향마다 그레이 포인터 비트 수 (ADDR_W 3 + 1)

# results.json의 sources 칸에 해시를 적는 입력 파일 (없으면 null)
SOURCES = [MAC_PIPE, SYNC_2FF, ASYNC_FIFO, TB_MAC_PIPE, TB_ASYNC_FIFO,
           MAC_CHECKER, MAC_BIND, FORMAL_MAC / 'mac_pipe_prove.sby', FORMAL_MAC / 'mac_pipe_cover.sby',
           FIFO_CHECKER, FIFO_BIND, FORMAL_FIFO / 'async_fifo_prove.sby', FORMAL_FIFO / 'async_fifo_cover.sby',
           RUN_FPGA, MAC_XDC, FIFO_XDC, SYNC_XDC]

# sby 콘솔 줄 : "SBY  2:35:23 [<작업 폴더>] DONE (FAIL, rc=2)". 대괄호 안은 sby에 준 경로다.
SBY_LINE = re.compile(r'^SBY\s+\S+\s+\[([^\]]+)\]\s+(.*)$')


#------------------------------------------------------------
# 공통 도움 함수
#------------------------------------------------------------
def relative(path):
    """저장소 기준 상대 경로 글. 저장소 밖 경로면 그대로 쓴다."""
    try:
        return Path(path).relative_to(ROOT).as_posix()
    except ValueError:
        return str(path)


def first_missing(paths):
    """paths 가운데 처음으로 없는 파일의 저장소 기준 상대 경로. 모두 있으면 None."""
    for path in paths:
        if not path.is_file():
            return relative(path)
    return None


def count_warnings(log):
    """로그의 경고 줄 수. 경고 줄의 머리는 도구마다 다르다. 로그 파일이 없으면 0.

    WARNING: 와 CRITICAL WARNING: (Vivado, xvlog, xelab, xsim), %Warning (Verilator), Warning: (Yosys)
    """
    if not log.is_file():
        return 0
    count = 0
    for line in log.read_text(encoding='utf-8', errors='replace').splitlines():
        if line.startswith(('WARNING:', 'CRITICAL WARNING:', '%Warning', 'Warning:')):
            count += 1
    return count


def job_result(folder, start, status, reason, logs, measurements=None):
    """작업 결과 하나 (status, reason, warnings, logs, wall_s, FPGA 작업이면 measurements).

    warnings는 이 작업이 남긴 로그 전체의 경고 줄 수, wall_s는 작업 시작부터 걸린 초다.
    끝난 작업을 콘솔에 한 줄로 찍는다 (작업 이름, 상태, 걸린 초, 사유 앞부분).
    """
    warnings = 0
    for log in logs:
        warnings += count_warnings(folder / log)
    result = dict(status=status, reason=reason, warnings=warnings, logs=logs,
                  wall_s=round(time.monotonic() - start, 1))
    if measurements is not None:
        result['measurements'] = measurements
    print(f'{folder.name} : {status} {result["wall_s"]} s {reason[:120]}', flush=True)
    return result


def matrix_status(runner_status):
    """sim_runner.judge_simulation의 상태를 작업 상태로 바꾼다.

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


def last_line(output):
    """출력의 마지막 빈칸 아닌 줄. 출력이 없으면 'no output'."""
    lines = [line.strip() for line in output.splitlines() if line.strip()]
    return lines[-1] if lines else 'no output'


#------------------------------------------------------------
# 도구 단계 : 작업 함수들이 같이 쓰는 도구 호출과 판정
#------------------------------------------------------------
def verilator_lint(folder, options, sources):
    """verilator --lint-only -Wall <options> <sources>. 돌려주는 값 : (작업 상태, 사유)

    기준 : 종료 코드 0, %Warning 줄 0, %Error 줄 0.
    판정 순서 :
        시간 초과                         → ERROR
        %Error 줄 (문법 오류 등 도구 거부) → ERROR
        %Warning 줄                       → FAIL  (끝까지 검사했고 경고가 남음)
        종료 코드가 0이 아님              → ERROR
    -Wall 경고가 있으면 Verilator가 끝에 "%Error: Exiting due to N warning(s)"를 덧붙이고 종료 코드 1로 끝난다.
    이 줄은 경고에서 나온 것이므로 도구 거부로 세지 않는다.
    """
    lint = sim_runner.execute([OSS_BIN / 'verilator', '--lint-only', '-Wall'] + options + sources,
                              folder, folder / 'verilator_lint.log', LINT_S)
    if lint['timed_out']:
        return 'ERROR', f'verilator : wall-clock limit {LINT_S} s passed'
    if lint['returncode'] < 0:
        return 'ERROR', f'verilator : killed by signal {-lint["returncode"]}'

    warning_lines = []
    error_lines = []
    for line in lint['output'].splitlines():
        if line.startswith('%Warning'):
            warning_lines.append(line.strip())
        elif line.startswith('%Error') and not line.startswith('%Error: Exiting due to'):
            error_lines.append(line.strip())

    if error_lines:
        return 'ERROR', f'verilator : exit code {lint["returncode"]}: {error_lines[0]}'
    if warning_lines:
        return 'FAIL', f'verilator : {len(warning_lines)} %Warning line(s), first: {warning_lines[0]}'
    if lint['returncode'] != 0:
        return 'ERROR', f'verilator : exit code {lint["returncode"]}: {first_verilator_error(lint["output"])}'
    return 'PASS', 'verilator --lint-only -Wall : no %Warning, no %Error'


def xsim_tb(folder, sources, tb, generics, snapshot, expected):
    """RTL과 TB를 xvlog -sv → xelab → xsim -runall로 돌린다. 돌려주는 값 : (작업 상태, 사유, 로그 이름 목록)

    generics : xelab에 넘기는 인수 목록 (예 : ['-generic_top', 'MUL_STAGES=2'])
    expected : PASS 줄에 있어야 하는 글 (예 : 'MUL_STAGES 2 '). TB가 PASS 줄에 받은 parameter 값을 찍는다.
    판정 : xvlog·xelab은 sim_runner.judge_tool (오류면 ERROR),
           xsim은 sim_runner.judge_simulation(…, tb)를 matrix_status로 바꾼 값.
           PASS여도 PASS 줄에 expected가 없으면 ERROR다. parameter 이름이 틀렸거나 값이 빠져
           기본값으로 돈 결과를 요청한 조합의 PASS로 적지 않는다.
    """
    logs = []

    xvlog = sim_runner.execute([VIVADO / 'xvlog', '-sv', '--nolog'] + sources,
                               folder, folder / 'xvlog.log', TOOL_S)
    logs.append('xvlog.log')
    status, reason = sim_runner.judge_tool(xvlog, 'ERROR')
    if status:
        return 'ERROR', 'xvlog : ' + reason, logs

    xelab = sim_runner.execute([VIVADO / 'xelab', '--nolog', '--timescale', '1ns/1ps', tb] + generics
                               + ['-s', snapshot],
                               folder, folder / 'xelab.log', TOOL_S)
    logs.append('xelab.log')
    status, reason = sim_runner.judge_tool(xelab, 'ERROR')
    if status:
        return 'ERROR', 'xelab : ' + reason, logs

    xsim = sim_runner.execute([VIVADO / 'xsim', snapshot, '-runall', '--nolog'],
                              folder, folder / 'xsim.log', TOOL_S)
    logs.append('xsim.log')
    status, reason = sim_runner.judge_simulation(xsim, tb)
    if status == 'PASS' and expected not in reason:
        return 'ERROR', f'xsim : PASS line does not show the requested parameter "{expected}" : {reason}', logs
    return matrix_status(status), f'xsim {status} : {reason}', logs


def verilator_tb(folder, sources, tb, parameters, expected):
    """verilator --binary --timing --assert로 RTL과 TB를 빌드해 실행한다. 돌려주는 값 : (작업 상태, 사유, 로그 이름 목록)

    --assert : Verilator 5.055는 assert를 기본으로 켜지만, 판이 바뀌어 기본값이 달라지면 TB의 assert … else가
               소리 없이 꺼질 수 있어 명시한다.

    parameters : TB 최상위 parameter (예 : ['-GMUL_STAGES=2'])
    expected   : PASS 줄에 있어야 하는 글 (xsim_tb와 같다)
    판정 (0-1 매트릭스 vl_sim 열과 같은 규칙) :
        빌드 시간 초과, 빌드 종료 코드가 0이 아니거나 실행 파일 없음 → ERROR
        실행 시간 초과                                               → ERROR
        "TEST FAIL" 또는 "Assertion failed" 줄                       → FAIL
        실행 종료 코드가 0이 아님, %Error 줄                          → ERROR
        "TEST PASS <tb>" 줄이 정확히 하나가 아님                      → ERROR
        PASS 줄에 expected가 없음                                     → ERROR
    TB의 $error는 Verilator에서 "%Error: … Assertion failed in … TCn FAIL : …"로 찍히고,
    기본 설정(+verilator+error+limit 1)에서는 첫 $error에서 시뮬레이션이 멈춘다.
    """
    logs = []
    binary = folder / 'obj_dir' / ('V' + tb)

    build = sim_runner.execute([OSS_BIN / 'verilator', '--binary', '--timing', '--assert'] + parameters
                               + ['--top-module', tb, '--Mdir', folder / 'obj_dir'] + sources,
                               folder, folder / 'verilator_build.log', VERILATOR_BUILD_S)
    logs.append('verilator_build.log')
    if build['timed_out']:
        return 'ERROR', f'verilator build : wall-clock limit {VERILATOR_BUILD_S} s passed', logs
    if build['returncode'] != 0 or not binary.is_file():
        return 'ERROR', f'verilator build : exit code {build["returncode"]}: {first_verilator_error(build["output"])}', logs

    run = sim_runner.execute([binary], folder, folder / 'verilator_run.log', TOOL_S)
    logs.append('verilator_run.log')
    lines = run['output'].splitlines()
    if run['timed_out']:
        return 'ERROR', f'run : wall-clock limit {TOOL_S} s passed', logs
    for line in lines:
        if 'TEST FAIL' in line or 'Assertion failed' in line:
            return 'FAIL', 'run : ' + line.strip(), logs
    if run['returncode'] != 0:
        return 'ERROR', f'run : exit code {run["returncode"]}: {first_verilator_error(run["output"])}', logs
    for line in lines:
        if '%Error' in line:
            return 'ERROR', 'run : ' + line.strip(), logs
    marker = re.compile(r'TEST PASS ' + re.escape(tb) + r'(?![A-Za-z0-9_])')
    passes = [line.strip() for line in lines if marker.search(line)]
    if len(passes) != 1:
        return 'ERROR', f'run : "TEST PASS {tb}" printed {len(passes)} times', logs
    if expected not in passes[0]:
        return 'ERROR', f'run : PASS line does not show the requested parameter "{expected}" : {passes[0]}', logs
    return 'PASS', 'run : ' + passes[0], logs


def xsim_netlist(folder, netlist, tb_source, tb, generics, snapshot, expected):
    """Vivado funcsim 넷리스트에 RTL과 같은 TB를 붙여 xsim으로 돌린다. 돌려주는 값 : (작업 상태, 사유, 로그 이름 목록)

    명령 (FPGA README 4절) :
        xvlog --nolog <넷리스트> glbl.v
        xvlog -sv --nolog <TB>
        xelab --nolog --relax --timescale 1ns/1ps -L unisims_ver <tb> glbl <generics> -s <snapshot>
        xsim <snapshot> -runall --nolog
    --relax : 넷리스트에는 parameter가 남지 않아, TB가 DUT에 넘기는 parameter가 VRFC 10-2861 오류가 된다.
              --relax로 경고로 바꾸고 넘긴 값은 무시된다. 그래서 넷리스트를 만든 generic과 TB parameter를 같게 돌린다.
              TB 자신의 parameter는 그대로 받는다. PASS 줄의 expected는 TB가 요청한 값으로 돌았는지를 본다.
    판정 : xsim_tb와 같다 (PASS 줄에 expected가 없으면 ERROR).
    """
    logs = []

    netlist_xvlog = sim_runner.execute([VIVADO / 'xvlog', '--nolog', netlist, GLBL],
                                       folder, folder / 'netlist_xvlog.log', TOOL_S)
    logs.append('netlist_xvlog.log')
    status, reason = sim_runner.judge_tool(netlist_xvlog, 'ERROR')
    if status:
        return 'ERROR', 'netlist xvlog : ' + reason, logs

    tb_xvlog = sim_runner.execute([VIVADO / 'xvlog', '-sv', '--nolog', tb_source],
                                  folder, folder / 'tb_xvlog.log', TOOL_S)
    logs.append('tb_xvlog.log')
    status, reason = sim_runner.judge_tool(tb_xvlog, 'ERROR')
    if status:
        return 'ERROR', 'tb xvlog : ' + reason, logs

    xelab = sim_runner.execute([VIVADO / 'xelab', '--nolog', '--relax', '--timescale', '1ns/1ps',
                                '-L', 'unisims_ver', tb, 'glbl'] + generics + ['-s', snapshot],
                               folder, folder / 'xelab.log', TOOL_S)
    logs.append('xelab.log')
    status, reason = sim_runner.judge_tool(xelab, 'ERROR')
    if status:
        return 'ERROR', 'xelab : ' + reason, logs

    xsim = sim_runner.execute([VIVADO / 'xsim', snapshot, '-runall', '--nolog'],
                              folder, folder / 'xsim.log', TOOL_S)
    logs.append('xsim.log')
    status, reason = sim_runner.judge_simulation(xsim, tb)
    if status == 'PASS' and expected not in reason:
        return 'ERROR', f'netlist xsim : PASS line does not show the requested parameter "{expected}" : {reason}', logs
    return matrix_status(status), f'netlist xsim {status} : {reason}', logs


def sby_task_outcome(run, task_dir):
    """sby 콘솔에서 작업 폴더 이름이 task_dir인 줄만 보고 그 작업의 결과를 정한다. 돌려주는 값 : (결과 낱말, 사유 글)

    결과 낱말 : "DONE (PASS, rc=0)" 괄호 안 첫 낱말 (PASS, FAIL, UNKNOWN, ERROR 등).
                DONE 줄이 없으면 ERROR다 (시간 초과면 사유에 그렇게 적는다).
                여러 작업을 나란히 돌리므로 대괄호 안 경로의 마지막 이름으로 작업을 가른다.
    사유 글   : "<task_dir> DONE (…)". 반례면 sby 요약의 "failed assertion …" 줄,
                cover가 닿지 못했으면 닿지 못한 cover의 이름과 위치,
                PASS·FAIL이 아니면 첫 ERROR 줄을 덧붙인다.
    PASS는 sby가 정상으로 끝났을 때만이다. DONE 줄이 PASS여도 시간 초과이거나
    sby 종료 코드가 0이 아니면(신호로 끝남 포함) ERROR다. FAIL은 반례를 찾은 것이므로 그대로 둔다.
    """
    done_text = ''
    failed_text = ''
    unreached = []
    in_unreached = False
    error_text = ''
    for line in run['output'].splitlines():
        match = SBY_LINE.match(line)
        if match is None:
            continue
        if Path(match.group(1)).name != task_dir:
            continue
        text = match.group(2).strip()
        if text.startswith('DONE ('):
            done_text = text
        if 'failed assertion' in text and not failed_text:
            failed_text = text.split('failed assertion', 1)[1].strip()
        # sby 요약은 "summary: unreached cover statements:" 줄 다음에
        # 닿지 못한 cover마다 "summary:   <이름> at <위치>" 줄을 하나씩 쓴다 (sby_core.py summarize)
        if in_unreached and text.startswith('summary:   '):
            unreached.append(text[len('summary:'):].strip())
        else:
            in_unreached = False
        if 'unreached cover statement' in text:
            in_unreached = True
        if 'ERROR' in text and not error_text:
            error_text = text

    if not done_text:
        if run['timed_out']:
            return 'ERROR', f'{task_dir} : wall-clock limit {run["limit_s"]} s passed, no DONE line'
        return 'ERROR', f'{task_dir} : exit code {run["returncode"]}: no DONE line: {last_line(run["output"])}'

    done_match = re.search(r'DONE \((\w+)', done_text)
    if done_match is None:
        return 'ERROR', f'{task_dir} : unreadable DONE line "{done_text}"'
    word = done_match.group(1)
    text = f'{task_dir} {done_text}'
    if failed_text:
        text += f', failed assertion {failed_text}'
    if unreached:
        text += f', unreached cover {"; ".join(unreached)}'
    if word not in ('PASS', 'FAIL') and error_text:
        text += f', first error {error_text}'

    if word == 'PASS' and run['timed_out']:
        return 'ERROR', f'{text}, but wall-clock limit {run["limit_s"]} s passed'
    if word == 'PASS' and run['returncode'] != 0:
        return 'ERROR', f'{text}, but sby exit code {run["returncode"]}'
    return word, text


def model_log(folder, task_dir):
    """sby 작업이 모델을 만들 때 남긴 Yosys 로그. 있으면 [작업 폴더 기준 경로], 없으면 []."""
    log = f'{task_dir}/model/design.log'
    if (folder / log).is_file():
        return [log]
    return []


def vivado_flow(folder, top, generic, xdc, sources):
    """run_fpga.tcl을 부른다 (cwd = 작업 폴더, 출력 폴더 = <작업 폴더>/out). 돌려주는 값 : sim_runner.execute 결과

    generic : 'MUL_STAGES=2'처럼 최상위 parameter 하나, 없으면 'none'
    """
    return sim_runner.execute([VIVADO / 'vivado', '-mode', 'batch', '-nojournal', '-nolog',
                               '-source', RUN_FPGA,
                               '-tclargs', top, folder / FPGA_OUT, generic, xdc] + sources,
                              folder, folder / 'vivado.log', VIVADO_FLOW_S)


def vivado_error(flow):
    """FPGA 공통 기준 중 끝까지 돌지 못한 경우 (ERROR). 돌려주는 값 : 사유 글, 문제가 없으면 ''

    시간 초과, 종료 코드가 0이 아님, 로그에 "ERROR:"로 시작하는 줄, "RESULT WNS_ns" 줄 없음
    (run_fpga.tcl은 배선과 보고서를 모두 마친 뒤 이 줄을 찍는다).
    """
    output = flow['output']
    if flow['timed_out']:
        return f'vivado : wall-clock limit {VIVADO_FLOW_S} s passed'
    for line in output.splitlines():
        if line.startswith('ERROR:'):
            return f'vivado.log : exit code {flow["returncode"]}: {line.strip()}'
    if flow['returncode'] != 0:
        return f'vivado.log : exit code {flow["returncode"]}: {last_line(output)}'
    if not re.search(r'^RESULT WNS_ns', output, re.MULTILINE):
        return 'vivado.log : no "RESULT WNS_ns" line (flow did not reach the end)'
    return ''


def bound_parameter(output, name):
    """합성 로그에서 최상위 parameter가 받은 값을 읽는다. 돌려주는 값 : 정수, 줄이 없거나 값을 못 읽으면 None

    synth_design -generic으로 넘긴 값은 "Parameter <name> bound to: <값>" 줄로 나온다 (Vivado 2024.2 확인, 2026-12-20).
    int unsigned parameter의 값은 32'b0…010처럼 2진으로 찍힌다. 10진 수로 찍히는 경우도 읽는다.
    이름을 틀리게 넘기면 이 줄 대신 "WARNING: [Synth 8-3301] Unused top level parameter/generic <이름>"이 나오고
    parameter는 기본값으로 합성된다.
    """
    match = re.search(r'^\s*Parameter ' + re.escape(name) + r' bound to: (\S+)', output, re.MULTILINE)
    if match is None:
        return None
    value = match.group(1)
    binary = re.fullmatch(r"\d+'b([01]+)", value)
    if binary:
        return int(binary.group(1), 2)
    if value.isdigit():
        return int(value)
    return None


def vivado_problems(output):
    """FPGA 공통 기준 중 끝까지 돌았지만 못 채운 것 (FAIL). 돌려주는 값 : 문제 글 목록

    "CRITICAL WARNING:"으로 시작하는 줄, "RESULT WNS_ns" 줄에 숫자가 없음 (시간 경로가 없음).
    """
    problems = []

    critical = []
    for line in output.splitlines():
        if line.startswith('CRITICAL WARNING:'):
            critical.append(line.strip())
    if critical:
        problems.append(f'vivado.log : {len(critical)} CRITICAL WARNING line(s), first: {critical[0]}')

    wns_line = re.search(r'^RESULT WNS_ns.*$', output, re.MULTILINE).group(0).strip()
    if not re.match(r'^RESULT WNS_ns -?\d+(\.\d+)?$', wns_line):
        problems.append(f'vivado.log : no number in "{wns_line}"')

    return problems


def cdc_summary_row(text, source_clock, destination_clock):
    """route_cdc_summary.rpt에서 source_clock → destination_clock 행을 찾는다. 없으면 None.

    행 모양 : Severity  Source Clock  Destination Clock  CDC Type  Exceptions  Endpoints  Safe  Unsafe  Unknown  No ASYNC_REG
              Warning   wr_clk        rd_clk             No Common Primary Clock  Max Delay Datapath Only  4  4  0  0  0
    CDC Type과 Exceptions에 빈칸이 있으므로, 끝에서부터 숫자 5개를 읽는다.
    돌려주는 값 : dict(line, endpoints, safe, unsafe, unknown, no_async_reg)
    """
    for line in text.splitlines():
        fields = line.split()
        if len(fields) < 8:
            continue
        if fields[1] != source_clock or fields[2] != destination_clock:
            continue
        last_five = fields[-5:]
        if not all(field.isdigit() for field in last_five):
            continue
        return dict(line=' '.join(fields),
                    endpoints=int(last_five[0]),
                    safe=int(last_five[1]),
                    unsafe=int(last_five[2]),
                    unknown=int(last_five[3]),
                    no_async_reg=int(last_five[4]))
    return None


def cdc_row_problem(row, direction):
    """CDC 요약 행 하나의 기준 (Endpoints == Safe, Unsafe 0, Unknown 0, No ASYNC_REG 0). 돌려주는 값 : 문제 글, 없으면 ''"""
    if row is None:
        return f'route_cdc_summary.rpt : no {direction} row'
    wrong = []
    if row['safe'] != row['endpoints']:
        wrong.append(f'Safe {row["safe"]} != Endpoints {row["endpoints"]}')
    if row['unsafe'] != 0:
        wrong.append(f'Unsafe {row["unsafe"]}')
    if row['unknown'] != 0:
        wrong.append(f'Unknown {row["unknown"]}')
    if row['no_async_reg'] != 0:
        wrong.append(f'No ASYNC_REG {row["no_async_reg"]}')
    if wrong:
        return f'route_cdc_summary.rpt {direction} : {", ".join(wrong)} : "{row["line"]}"'
    return ''


def bus_skew_rows(text):
    """route_bus_skew.rpt "Bus Skew Report Summary" 표의 행. 돌려주는 값 : [(줄, Slack 값 또는 None), …]

    표는 "Id  Position  From …  Slack(ns)" 머리줄과 "--" 구분 줄 다음부터 빈 줄까지다.
    행의 첫 칸은 Id 숫자이고 마지막 칸이 Slack(ns)다 (From·To 칸에 빈칸이 있음).
    """
    rows = []
    in_table = False
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.startswith('Id ') and 'Slack(ns)' in stripped:
            in_table = True
            continue
        if not in_table:
            continue
        if stripped.startswith('--'):
            continue
        if not stripped:
            break
        fields = stripped.split()
        if not fields[0].isdigit():
            continue
        try:
            slack = float(fields[-1])
        except ValueError:
            slack = None
        rows.append((' '.join(fields), slack))
    return rows


def cdc_rule_lines(text):
    """route_cdc.rpt 맨 앞 규칙 표의 줄. 돌려주는 값 : [(규칙 ID, 줄), …]

    표 모양 : ID     Severity  Count  Description
              CDC-6  Warning       2  Multi-bit synchronized with ASYNC_REG property
    줄 머리가 CDC-<번호>인 줄만 읽는다 (방향별 상세 행은 행 번호로 시작하므로 들지 않는다).
    """
    rules = []
    for line in text.splitlines():
        match = re.match(r'^(CDC-\d+)\s', line)
        if match is None:
            continue
        rules.append((match.group(1), ' '.join(line.split())))
    return rules


def cdc_detail_rows(text, source_clock, destination_clock):
    """route_cdc.rpt(report_cdc -details)에서 한 방향의 상세 행. 돌려주는 값 : [(규칙 ID, 보내는 핀, 받는 핀, 줄), …]

    방향 머리 : "Source Clock: wr_clk" 줄 다음 "Destination Clock: rd_clk" 줄
    행 모양   :   1  CDC-6  Warning  Multi-bit synchronized …  2  Max Delay Datapath Only  wr_ptr_gray_reg[3:0]/C  rd_side_sync/first_reg[3:0]/D
    행 번호로 시작하고, 끝의 두 칸이 보내는 핀(Source (From))과 받는 핀(Destination (To))이다
    (Description과 Exception 칸에 빈칸이 있으므로 끝에서부터 읽는다).
    """
    rows = []
    current_source = None
    current_destination = None
    for line in text.splitlines():
        stripped = line.strip()
        source = re.match(r'^Source Clock:\s*(\S+)', stripped)
        if source:
            current_source = source.group(1)
            current_destination = None
            continue
        destination = re.match(r'^Destination Clock:\s*(\S+)', stripped)
        if destination:
            current_destination = destination.group(1)
            continue
        if current_source != source_clock or current_destination != destination_clock:
            continue
        fields = stripped.split()
        if len(fields) < 4 or not fields[0].isdigit() or not fields[1].startswith('CDC-'):
            continue
        rows.append((fields[1], fields[-2], fields[-1], ' '.join(fields)))
    return rows


def pin_bits(pin):
    """핀 이름을 셀 이름과 비트 목록으로 나눈다. 돌려주는 값 : (셀 이름, [비트, …]), 모양이 다르면 None

    'wr_ptr_gray_reg[3:0]/C' → ('wr_ptr_gray_reg', [3, 2, 1, 0])
    'wr_ptr_gray_reg[3]/C'   → ('wr_ptr_gray_reg', [3])
    """
    match = re.fullmatch(r'(.+?)\[(\d+)(?::(\d+))?\]/[A-Z]+', pin)
    if match is None:
        return None
    high = int(match.group(2))
    if match.group(3) is None:
        low = high
    else:
        low = int(match.group(3))
    if high < low:
        return None
    return match.group(1), list(range(high, low - 1, -1))


def gray_cdc_problem(text, source_clock, destination_clock, side):
    """한 방향에서 CDC-6 행이 그레이 포인터 GRAY_BITS비트를 모두 덮고, 보내는 비트와 받는 첫 단 비트가 하나씩 짝인지.
    돌려주는 값 : 문제 글, 없으면 ''

    보내는 셀 : <side>_ptr_gray_reg (0-2 설계 문서 4.2절에서 고정한 이름에 Vivado가 _reg를 붙인 것)
    CDC-6 행마다 보내는 핀과 받는 핀의 비트 범위가 같아야 한다 (비트 i → 비트 i). 받는 셀 이름은 작업자가 정하므로 보지 않는다.
    그레이 비트 하나를 다른 레지스터(예 : 합쳐진 이진 포인터 맨 위 비트, 같은 값을 따로 만든 복사본)가 보내면
    그 비트는 CDC-3 행으로 빠져 CDC-6이 GRAY_BITS비트를 덮지 못한다.
    """
    direction = f'{source_clock} -> {destination_clock}'
    gray_cell = f'{side}_ptr_gray_reg'
    covered = []
    for rule, source_pin, destination_pin, line in cdc_detail_rows(text, source_clock, destination_clock):
        if rule != 'CDC-6':
            continue
        source = pin_bits(source_pin)
        destination = pin_bits(destination_pin)
        if source is None or destination is None:
            return f'route_cdc.rpt {direction} : cannot read the bits of a CDC-6 row : "{line}"'
        if source[0] != gray_cell:
            return f'route_cdc.rpt {direction} : CDC-6 source {source_pin} is not {gray_cell} : "{line}"'
        if source[1] != destination[1]:
            return (f'route_cdc.rpt {direction} : CDC-6 source {source_pin} and destination {destination_pin} '
                    f'do not pair bit to bit : "{line}"')
        covered += source[1]
    expected = list(range(GRAY_BITS))
    if sorted(covered) != expected:
        return (f'route_cdc.rpt {direction} : CDC-6 rows cover {gray_cell} bits {sorted(covered)}, '
                f'expected {expected}')
    return ''


def bus_skew_endpoints(text):
    """route_bus_skew.rpt "Bus Skew Report Per Constraint"에서 제약마다 Endpoints 수.
    돌려주는 값 : {'wr': 수, 'rd': 수} (읽은 것만)

    제약 머리 : set_bus_skew -from [get_cells wr_ptr_gray_reg*] -to [all_registers -clock rd_clk] 8.000
    그 다음에 나오는 "Endpoints: <수>" 줄이 그 제약이 묶은 끝점 수다.
    """
    endpoints = {}
    side = None
    for line in text.splitlines():
        stripped = line.strip()
        head = re.match(r'^set_bus_skew -from \[get_cells (wr|rd)_ptr_gray_reg\*\]', stripped)
        if head:
            side = head.group(1)
            continue
        count = re.match(r'^Endpoints:\s*(\d+)\s*$', stripped)
        if count and side is not None:
            endpoints[side] = int(count.group(1))
            side = None
    return endpoints


def async_fifo_report_error(out):
    """async_fifo 추가 기준을 읽을 수 없는 경우 (ERROR). 돌려주는 값 : 사유 글, 문제가 없으면 ''

    보고서 파일이 없음.
    route_cdc.rpt 규칙 표에서 CDC-<번호> 줄을 하나도 읽지 못함 : 두 클럭 사이 끝점이 있는 설계라 규칙 줄이
    반드시 있다. 보고서 형식이 바뀌어 하나도 못 읽으면 규칙 검사가 아무것도 보지 않고 통과하므로 ERROR로 한다.
    """
    missing = first_missing([out / 'route_cdc_summary.rpt', out / 'route_cdc.rpt',
                             out / 'route_bus_skew.rpt', out / 'route_methodology.rpt'])
    if missing:
        return f'report missing: {missing}'
    rules = cdc_rule_lines((out / 'route_cdc.rpt').read_text(encoding='utf-8', errors='replace'))
    if not rules:
        return 'route_cdc.rpt : no rule line (CDC-<n>) read, the report format may have changed'
    return ''


def async_fifo_problems(out, output):
    """async_fifo FPGA 추가 기준 (FPGA README 3절). 돌려주는 값 : 문제 글 목록

    1) route_cdc_summary.rpt : wr_clk → rd_clk, rd_clk → wr_clk 두 행이 있고, 행마다 Endpoints == Safe,
       Unsafe 0, Unknown 0, No ASYNC_REG 0
    2) route_cdc.rpt : 규칙 표(줄 머리 CDC-<번호>)에 CDC-3, CDC-6 말고 다른 ID가 없다
    3) route_bus_skew.rpt : "Bus Skew Report Summary" 표의 행이 2개이고 Slack(ns) 둘 다 유한한 수이며 0 이상
    4) route_methodology.rpt : TIMING-9(Unknown CDC Logic), TIMING-10(Missing property on synchronizer)이 없다
    5) 콘솔 : RESULT ASYNC_REG_cells 16 (2단 × (ADDR_W 3 + 1)비트 × 2방향)
    6) 콘솔 : RESULT gray_cells wr 4 rd 4 (set_bus_skew -from이 잡는 그레이 포인터 셀, 방향마다 ADDR_W + 1)
    7) route_bus_skew.rpt : 두 제약 모두 "Endpoints: 4"
    8) route_cdc.rpt : 방향마다 CDC-6 행이 <쪽>_ptr_gray_reg의 4비트를 모두 덮고, 보내는 비트와 받는 비트의 범위가 같다
    6 ~ 8은 그레이 포인터 비트 하나가 다른 레지스터에서 나가는 경우를 잡는다. 그때도 1 ~ 5는 모두 통과했다
    (Safe 4/4, 규칙 CDC-3·CDC-6, 2026-12-20 확인).
    """
    problems = []

    # 1) CDC 끝점 요약 : 두 방향
    summary = (out / 'route_cdc_summary.rpt').read_text(encoding='utf-8', errors='replace')
    write_to_read = cdc_row_problem(cdc_summary_row(summary, 'wr_clk', 'rd_clk'), 'wr_clk -> rd_clk')
    if write_to_read:
        problems.append(write_to_read)
    read_to_write = cdc_row_problem(cdc_summary_row(summary, 'rd_clk', 'wr_clk'), 'rd_clk -> wr_clk')
    if read_to_write:
        problems.append(read_to_write)

    # 2) CDC 규칙 표 : CDC-3, CDC-6만 (규칙 줄이 하나도 없는 경우는 async_fifo_report_error가 ERROR로 거른다)
    rules = cdc_rule_lines((out / 'route_cdc.rpt').read_text(encoding='utf-8', errors='replace'))
    for rule, line in rules:
        if rule not in ALLOWED_CDC_RULES:
            problems.append(f'route_cdc.rpt : rule {rule} : "{line}"')

    # 3) 버스 스큐 : 제약 두 개, Slack 0 이상
    skew_rows = bus_skew_rows((out / 'route_bus_skew.rpt').read_text(encoding='utf-8', errors='replace'))
    if len(skew_rows) != 2:
        problems.append(f'route_bus_skew.rpt : {len(skew_rows)} row(s) in Bus Skew Report Summary, expected 2')
    # float()는 nan·inf도 읽고, nan < 0은 거짓이라 음수 검사만으로는 NaN이 통과한다. 유한한 수만 받는다.
    for line, slack in skew_rows:
        if slack is None:
            problems.append(f'route_bus_skew.rpt : Slack(ns) is not a number : "{line}"')
        elif not math.isfinite(slack):
            problems.append(f'route_bus_skew.rpt : Slack(ns) {slack} is not a finite number : "{line}"')
        elif slack < 0:
            problems.append(f'route_bus_skew.rpt : Slack(ns) {slack} < 0 : "{line}"')

    # 4) 방법론 검사 : TIMING-9, TIMING-10이 없어야 한다
    methodology = (out / 'route_methodology.rpt').read_text(encoding='utf-8', errors='replace')
    timing_9 = re.search(r'^\|\s*TIMING-9\s*\|.*$', methodology, re.MULTILINE)
    if timing_9:
        problems.append(f'route_methodology.rpt : "{" ".join(timing_9.group(0).split())}"')
    timing_10 = re.search(r'^\|\s*TIMING-10\s*\|.*$', methodology, re.MULTILINE)
    if timing_10:
        problems.append(f'route_methodology.rpt : "{" ".join(timing_10.group(0).split())}"')

    # 5) ASYNC_REG가 붙은 셀 수
    async_reg = re.search(r'^RESULT ASYNC_REG_cells (\d+)', output, re.MULTILINE)
    if async_reg is None:
        problems.append('vivado.log : no "RESULT ASYNC_REG_cells" line')
    elif int(async_reg.group(1)) != ASYNC_REG_CELLS:
        problems.append(f'vivado.log : RESULT ASYNC_REG_cells {async_reg.group(1)}, expected {ASYNC_REG_CELLS}')

    # 6) set_bus_skew -from이 잡는 그레이 포인터 셀 수
    gray = re.search(r'^RESULT gray_cells wr (\d+) rd (\d+)\s*$', output, re.MULTILINE)
    if gray is None:
        problems.append('vivado.log : no "RESULT gray_cells wr <n> rd <n>" line')
    else:
        if int(gray.group(1)) != GRAY_BITS:
            problems.append(f'vivado.log : RESULT gray_cells wr {gray.group(1)}, expected {GRAY_BITS}')
        if int(gray.group(2)) != GRAY_BITS:
            problems.append(f'vivado.log : RESULT gray_cells rd {gray.group(2)}, expected {GRAY_BITS}')

    # 7) 버스 스큐 제약마다 묶은 끝점 수
    endpoints = bus_skew_endpoints((out / 'route_bus_skew.rpt').read_text(encoding='utf-8', errors='replace'))
    if endpoints.get('wr') != GRAY_BITS:
        problems.append(f'route_bus_skew.rpt : wr_ptr_gray_reg* constraint Endpoints {endpoints.get("wr")}, '
                        f'expected {GRAY_BITS}')
    if endpoints.get('rd') != GRAY_BITS:
        problems.append(f'route_bus_skew.rpt : rd_ptr_gray_reg* constraint Endpoints {endpoints.get("rd")}, '
                        f'expected {GRAY_BITS}')

    # 8) CDC 상세 행 : 그레이 비트가 모두 CDC-6으로 하나씩 짝지어 건넌다
    details = (out / 'route_cdc.rpt').read_text(encoding='utf-8', errors='replace')
    write_gray = gray_cdc_problem(details, 'wr_clk', 'rd_clk', 'wr')
    if write_gray:
        problems.append(write_gray)
    read_gray = gray_cdc_problem(details, 'rd_clk', 'wr_clk', 'rd')
    if read_gray:
        problems.append(read_gray)

    return problems


def read_used(text, site_type):
    """route_utilization.rpt 표에서 site_type 행의 Used 값. 처음 나오는 행(1절 Slice Logic, 4절 DSP)을 읽는다. 없으면 None."""
    match = re.search(r'^\|\s*' + re.escape(site_type) + r'\*?\s*\|\s*(\d+)\s*\|', text, re.MULTILINE)
    if match is None:
        return None
    return int(match.group(1))


def read_measurements(out, output):
    """FPGA 측정 기록 (기준이 아니라 기록). 못 읽은 값은 None.

    WNS_ns          : 콘솔 "RESULT WNS_ns <수>"
    slice_luts      : route_utilization.rpt Slice LUTs의 Used
    slice_registers : route_utilization.rpt Slice Registers의 Used
    lut_as_memory   : route_utilization.rpt LUT as Memory의 Used
    dsps            : route_utilization.rpt DSPs의 Used
    total_power_w   : route_power.rpt Total On-Chip Power (W)
    """
    wns = None
    wns_match = re.search(r'^RESULT WNS_ns (-?\d+(?:\.\d+)?)\s*$', output, re.MULTILINE)
    if wns_match:
        wns = float(wns_match.group(1))

    utilization = ''
    if (out / 'route_utilization.rpt').is_file():
        utilization = (out / 'route_utilization.rpt').read_text(encoding='utf-8', errors='replace')

    power = None
    if (out / 'route_power.rpt').is_file():
        power_text = (out / 'route_power.rpt').read_text(encoding='utf-8', errors='replace')
        power_match = re.search(r'^\|\s*Total On-Chip Power \(W\)\s*\|\s*(\d+(?:\.\d+)?)', power_text, re.MULTILINE)
        if power_match:
            power = float(power_match.group(1))

    return dict(WNS_ns=wns,
                slice_luts=read_used(utilization, 'Slice LUTs'),
                slice_registers=read_used(utilization, 'Slice Registers'),
                lut_as_memory=read_used(utilization, 'LUT as Memory'),
                dsps=read_used(utilization, 'DSPs'),
                total_power_w=power)


#------------------------------------------------------------
# A. lint : Verilator --lint-only -Wall
#------------------------------------------------------------
def run_lint_mac_pipe(folder, mul_stages):
    """lint_mac_pipe_ms<n> : mac_pipe.sv를 MUL_STAGES n으로 린트한다.

    명령 : verilator --lint-only -Wall -GMUL_STAGES=n --top-module mac_pipe mac_pipe.sv
    기준 : 종료 코드 0, %Warning·%Error 줄 0 (verilator_lint의 판정)
    """
    start = time.monotonic()
    folder.mkdir(parents=True)
    missing = first_missing([MAC_PIPE])
    if missing:
        return job_result(folder, start, 'ERROR', f'source missing: {missing}', [])

    status, reason = verilator_lint(folder, [f'-GMUL_STAGES={mul_stages}', '--top-module', 'mac_pipe'], [MAC_PIPE])
    return job_result(folder, start, status, reason, ['verilator_lint.log'])


def run_lint_async_fifo(folder):
    """lint_async_fifo : sync_2ff.sv와 async_fifo.sv를 기본 parameter로 린트한다.

    명령 : verilator --lint-only -Wall --top-module async_fifo sync_2ff.sv async_fifo.sv
    기준 : 종료 코드 0, %Warning·%Error 줄 0
    """
    start = time.monotonic()
    folder.mkdir(parents=True)
    missing = first_missing([SYNC_2FF, ASYNC_FIFO])
    if missing:
        return job_result(folder, start, 'ERROR', f'source missing: {missing}', [])

    status, reason = verilator_lint(folder, ['--top-module', 'async_fifo'], [SYNC_2FF, ASYNC_FIFO])
    return job_result(folder, start, status, reason, ['verilator_lint.log'])


def run_lint_formal_mac_pipe(folder):
    """lint_formal_mac_pipe : 형식 검증에 들어가는 파일 묶음(설계 + 검사 모듈 + bind)을 FORMAL로 린트한다.

    명령 : verilator --lint-only -Wall -DFORMAL --top-module mac_pipe mac_pipe.sv mac_pipe_checker.sv mac_pipe_bind.sv
    기준 : 종료 코드 0, %Warning·%Error 줄 0
    """
    start = time.monotonic()
    folder.mkdir(parents=True)
    missing = first_missing([MAC_PIPE, MAC_CHECKER, MAC_BIND])
    if missing:
        return job_result(folder, start, 'ERROR', f'source missing: {missing}', [])

    status, reason = verilator_lint(folder, ['-DFORMAL', '--top-module', 'mac_pipe'],
                                    [MAC_PIPE, MAC_CHECKER, MAC_BIND])
    return job_result(folder, start, status, reason, ['verilator_lint.log'])


def run_lint_formal_async_fifo(folder):
    """lint_formal_async_fifo : 형식 검증에 들어가는 파일 묶음(설계 + 검사 모듈 + bind)을 FORMAL로 린트한다.

    명령 : verilator --lint-only -Wall -DFORMAL --top-module async_fifo
           sync_2ff.sv async_fifo.sv async_fifo_checker.sv async_fifo_bind.sv
    기준 : 종료 코드 0, %Warning·%Error 줄 0
    """
    start = time.monotonic()
    folder.mkdir(parents=True)
    missing = first_missing([SYNC_2FF, ASYNC_FIFO, FIFO_CHECKER, FIFO_BIND])
    if missing:
        return job_result(folder, start, 'ERROR', f'source missing: {missing}', [])

    status, reason = verilator_lint(folder, ['-DFORMAL', '--top-module', 'async_fifo'],
                                    [SYNC_2FF, ASYNC_FIFO, FIFO_CHECKER, FIFO_BIND])
    return job_result(folder, start, status, reason, ['verilator_lint.log'])


#------------------------------------------------------------
# B. tb : 같은 TB를 xsim과 Verilator로
#------------------------------------------------------------
def run_tb_xsim_mac_pipe(folder, mul_stages):
    """tb_xsim_mac_pipe_ms<n> : mac_pipe.sv + tb_mac_pipe.sv를 MUL_STAGES n으로 xsim에서 돌린다.

    명령 : xvlog -sv --nolog mac_pipe.sv tb_mac_pipe.sv
           xelab --nolog --timescale 1ns/1ps tb_mac_pipe -generic_top "MUL_STAGES=n" -s tb_mac_pipe_ms<n>
           xsim tb_mac_pipe_ms<n> -runall --nolog
    기준 : sim_runner.judge_simulation(…, 'tb_mac_pipe') PASS ("TEST PASS tb_mac_pipe" 한 줄, 그 뒤 $finish),
           PASS 줄에 "MUL_STAGES n " (xsim_tb)
    """
    start = time.monotonic()
    folder.mkdir(parents=True)
    missing = first_missing([MAC_PIPE, TB_MAC_PIPE])
    if missing:
        return job_result(folder, start, 'ERROR', f'source missing: {missing}', [])

    status, reason, logs = xsim_tb(folder, [MAC_PIPE, TB_MAC_PIPE], 'tb_mac_pipe',
                                   ['-generic_top', f'MUL_STAGES={mul_stages}'], f'tb_mac_pipe_ms{mul_stages}',
                                   f'MUL_STAGES {mul_stages} ')
    return job_result(folder, start, status, reason, logs)


def run_tb_xsim_async_fifo(folder, wr_period, rd_period):
    """tb_xsim_async_fifo_<wr>_<rd> : sync_2ff.sv + async_fifo.sv + tb_async_fifo.sv를 클럭 주기 wr·rd ns로 xsim에서 돌린다.

    명령 : xvlog -sv --nolog sync_2ff.sv async_fifo.sv tb_async_fifo.sv
           xelab --nolog --timescale 1ns/1ps tb_async_fifo -generic_top "WR_PERIOD=wr" -generic_top "RD_PERIOD=rd" -s …
           xsim … -runall --nolog
    기준 : sim_runner.judge_simulation(…, 'tb_async_fifo') PASS, PASS 줄에 "WR_PERIOD wr ns RD_PERIOD rd ns" (xsim_tb)
    """
    start = time.monotonic()
    folder.mkdir(parents=True)
    missing = first_missing([SYNC_2FF, ASYNC_FIFO, TB_ASYNC_FIFO])
    if missing:
        return job_result(folder, start, 'ERROR', f'source missing: {missing}', [])

    status, reason, logs = xsim_tb(folder, [SYNC_2FF, ASYNC_FIFO, TB_ASYNC_FIFO], 'tb_async_fifo',
                                   ['-generic_top', f'WR_PERIOD={wr_period}', '-generic_top', f'RD_PERIOD={rd_period}'],
                                   f'tb_async_fifo_{wr_period}_{rd_period}',
                                   f'WR_PERIOD {wr_period} ns RD_PERIOD {rd_period} ns')
    return job_result(folder, start, status, reason, logs)


def run_tb_vl_mac_pipe(folder, mul_stages):
    """tb_vl_mac_pipe_ms<n> : mac_pipe.sv + tb_mac_pipe.sv를 MUL_STAGES n으로 Verilator에서 빌드해 돌린다.

    명령 : verilator --binary --timing --assert -GMUL_STAGES=n --top-module tb_mac_pipe --Mdir <작업 폴더>/obj_dir
           mac_pipe.sv tb_mac_pipe.sv 뒤 obj_dir/Vtb_mac_pipe
    기준 : verilator_tb의 판정 (실행 종료 코드 0, "TEST PASS tb_mac_pipe" 한 줄, %Error 없음, PASS 줄에 "MUL_STAGES n ")
    """
    start = time.monotonic()
    folder.mkdir(parents=True)
    missing = first_missing([MAC_PIPE, TB_MAC_PIPE])
    if missing:
        return job_result(folder, start, 'ERROR', f'source missing: {missing}', [])

    status, reason, logs = verilator_tb(folder, [MAC_PIPE, TB_MAC_PIPE], 'tb_mac_pipe',
                                        [f'-GMUL_STAGES={mul_stages}'], f'MUL_STAGES {mul_stages} ')
    return job_result(folder, start, status, reason, logs)


def run_tb_vl_async_fifo(folder, wr_period, rd_period):
    """tb_vl_async_fifo_<wr>_<rd> : sync_2ff.sv + async_fifo.sv + tb_async_fifo.sv를 Verilator에서 빌드해 돌린다.

    명령 : verilator --binary --timing --assert -GWR_PERIOD=wr -GRD_PERIOD=rd --top-module tb_async_fifo
           --Mdir <작업 폴더>/obj_dir
           sync_2ff.sv async_fifo.sv tb_async_fifo.sv 뒤 obj_dir/Vtb_async_fifo
    기준 : verilator_tb의 판정 (PASS 줄에 "WR_PERIOD wr ns RD_PERIOD rd ns")
    """
    start = time.monotonic()
    folder.mkdir(parents=True)
    missing = first_missing([SYNC_2FF, ASYNC_FIFO, TB_ASYNC_FIFO])
    if missing:
        return job_result(folder, start, 'ERROR', f'source missing: {missing}', [])

    status, reason, logs = verilator_tb(folder, [SYNC_2FF, ASYNC_FIFO, TB_ASYNC_FIFO], 'tb_async_fifo',
                                        [f'-GWR_PERIOD={wr_period}', f'-GRD_PERIOD={rd_period}'],
                                        f'WR_PERIOD {wr_period} ns RD_PERIOD {rd_period} ns')
    return job_result(folder, start, status, reason, logs)


#------------------------------------------------------------
# C. formal : sby (formal/*/README.md 3절)
#------------------------------------------------------------
def run_formal_mac_pipe(folder, mode):
    """formal_mac_pipe_<mode> : mac_pipe_<mode>.sby (mode는 prove 또는 cover)의 작업 m1 m2 m3를 한 번에 돌린다.

    명령 : cwd formal/mac_pipe, sby -f --prefix <작업 폴더>/mac_pipe_<mode> mac_pipe_<mode>.sby
           sby가 작업마다 <작업 폴더>/mac_pipe_<mode>_m1 ~ _m3 폴더를 만들고 세 작업을 나란히 돌린다.
    기준 : m1·m2·m3의 DONE 줄이 모두 PASS면 PASS.
           하나라도 FAIL(prove는 반례, cover는 닿지 못한 cover)이면 FAIL (사유에 failed assertion 줄).
           그 밖에 하나라도 PASS가 아니면 ERROR (DONE 줄 없음, ERROR, UNKNOWN, 시간 초과).
    로그 : sby 콘솔(sby.log)과, 있으면 작업마다 모델을 만든 Yosys 로그(<작업>/model/design.log).
           경고 줄 수는 Yosys 로그에서 센다 (sby 콘솔 줄은 "SBY"로 시작해 경고로 세지 않는다).
    """
    start = time.monotonic()
    folder.mkdir(parents=True)
    sby_file = FORMAL_MAC / f'mac_pipe_{mode}.sby'
    missing = first_missing([MAC_PIPE, MAC_CHECKER, MAC_BIND, sby_file])
    if missing:
        return job_result(folder, start, 'ERROR', f'source missing: {missing}', [])

    prefix = f'mac_pipe_{mode}'
    run = sim_runner.execute([OSS_BIN / 'sby', '-f', '--prefix', folder / prefix, sby_file.name],
                             FORMAL_MAC, folder / 'sby.log', SBY_MAC_S)
    logs = ['sby.log']
    logs += model_log(folder, f'{prefix}_m1')
    logs += model_log(folder, f'{prefix}_m2')
    logs += model_log(folder, f'{prefix}_m3')

    m1_word, m1_text = sby_task_outcome(run, f'{prefix}_m1')
    m2_word, m2_text = sby_task_outcome(run, f'{prefix}_m2')
    m3_word, m3_text = sby_task_outcome(run, f'{prefix}_m3')
    reason = f'{m1_text} / {m2_text} / {m3_text}'

    if m1_word == 'FAIL' or m2_word == 'FAIL' or m3_word == 'FAIL':
        status = 'FAIL'
    elif m1_word == 'PASS' and m2_word == 'PASS' and m3_word == 'PASS':
        status = 'PASS'
    else:
        status = 'ERROR'
    return job_result(folder, start, status, reason, logs)


def run_formal_async_fifo(folder, mode, limit):
    """formal_async_fifo_<mode> : async_fifo_<mode>.sby (mode는 prove 또는 cover)를 돌린다.

    명령 : cwd formal/async_fifo, sby -f -d <작업 폴더>/async_fifo_<mode> async_fifo_<mode>.sby
    limit : 벽시계 제한 (prove SBY_FIFO_PROVE_S, cover SBY_FIFO_COVER_S)
    기준 : DONE 줄이 PASS면 PASS, FAIL이면 FAIL (사유에 failed assertion 줄),
           그 밖(DONE 줄 없음, ERROR, UNKNOWN, 시간 초과)은 ERROR.
    """
    start = time.monotonic()
    folder.mkdir(parents=True)
    sby_file = FORMAL_FIFO / f'async_fifo_{mode}.sby'
    missing = first_missing([SYNC_2FF, ASYNC_FIFO, FIFO_CHECKER, FIFO_BIND, sby_file])
    if missing:
        return job_result(folder, start, 'ERROR', f'source missing: {missing}', [])

    task_dir = f'async_fifo_{mode}'
    run = sim_runner.execute([OSS_BIN / 'sby', '-f', '-d', folder / task_dir, sby_file.name],
                             FORMAL_FIFO, folder / 'sby.log', limit)
    logs = ['sby.log']
    logs += model_log(folder, task_dir)

    word, reason = sby_task_outcome(run, task_dir)
    if word == 'PASS':
        status = 'PASS'
    elif word == 'FAIL':
        status = 'FAIL'
    else:
        status = 'ERROR'
    return job_result(folder, start, status, reason, logs)


#------------------------------------------------------------
# D. fpga : Vivado 비프로젝트 흐름 (flow/fpga/README.md)
#------------------------------------------------------------
def run_fpga_mac_pipe(folder, mul_stages):
    """fpga_mac_pipe_ms<n> : mac_pipe를 MUL_STAGES n으로 out of context 합성 → 배치 → 배선 → 보고서.

    명령 : vivado -mode batch -nojournal -nolog -source run_fpga.tcl
           -tclargs mac_pipe <작업 폴더>/out MUL_STAGES=n mac_pipe.xdc mac_pipe.sv
    기준 (FPGA README 3절 공통) :
        ERROR : 시간 초과, 종료 코드가 0이 아님, "ERROR:" 줄, "RESULT WNS_ns" 줄 없음,
                합성 로그에 "Parameter MUL_STAGES bound to: n" 줄이 없음 (bound_parameter)
        FAIL  : "CRITICAL WARNING:" 줄, "RESULT WNS_ns" 줄에 숫자 없음
    measurements : WNS, LUT, FF, LUTRAM, DSP, 전력 (기준이 아니라 기록)
    넷리스트 <작업 폴더>/out/mac_pipe_funcsim.v는 같은 실행의 gls_mac_pipe_ms<n>이 쓴다.
    """
    start = time.monotonic()
    folder.mkdir(parents=True)
    missing = first_missing([MAC_PIPE, RUN_FPGA, MAC_XDC])
    if missing:
        return job_result(folder, start, 'ERROR', f'source missing: {missing}', [], read_measurements(folder / FPGA_OUT, ''))

    flow = vivado_flow(folder, 'mac_pipe', f'MUL_STAGES={mul_stages}', MAC_XDC, [MAC_PIPE])
    logs = ['vivado.log']
    measurements = read_measurements(folder / FPGA_OUT, flow['output'])

    error = vivado_error(flow)
    if error:
        return job_result(folder, start, 'ERROR', error, logs, measurements)
    # 합성이 요청한 MUL_STAGES로 돌았는지 : 이름이 틀리면 경고 하나만 남기고 기본값으로 합성한다
    bound = bound_parameter(flow['output'], 'MUL_STAGES')
    if bound != mul_stages:
        return job_result(folder, start, 'ERROR',
                          f'vivado.log : no "Parameter MUL_STAGES bound to: {mul_stages}" line (read {bound}), '
                          'synthesis did not take the requested generic', logs, measurements)

    problems = vivado_problems(flow['output'])
    if problems:
        return job_result(folder, start, 'FAIL', '; '.join(problems), logs, measurements)
    return job_result(folder, start, 'PASS',
                      f'vivado : MUL_STAGES bound to {mul_stages}, no ERROR, no CRITICAL WARNING, RESULT WNS_ns read',
                      logs, measurements)


def run_fpga_async_fifo(folder):
    """fpga_async_fifo : async_fifo를 기본 parameter로 out of context 합성 → 배치 → 배선 → 보고서.

    명령 : vivado -mode batch -nojournal -nolog -source run_fpga.tcl
           -tclargs async_fifo <작업 폴더>/out none async_fifo.xdc sync_2ff.sv async_fifo.sv
           (소스에 sync_2ff.sv가 있으므로 run_fpga.tcl이 sync_2ff.xdc를 모듈 범위로 읽는다)
    기준 : fpga_mac_pipe와 같은 공통 기준에, async_fifo_problems의 여덟 기준(CDC 두 방향, CDC 규칙,
           버스 스큐, 방법론 TIMING-9·10, ASYNC_REG 16셀, 그레이 셀 수, 버스 스큐 끝점 수, CDC-6 그레이 비트)을 더한다.
           보고서가 없거나 CDC 규칙 표를 한 줄도 읽지 못하면 ERROR (async_fifo_report_error).
    """
    start = time.monotonic()
    folder.mkdir(parents=True)
    missing = first_missing([SYNC_2FF, ASYNC_FIFO, RUN_FPGA, FIFO_XDC, SYNC_XDC])
    if missing:
        return job_result(folder, start, 'ERROR', f'source missing: {missing}', [], read_measurements(folder / FPGA_OUT, ''))

    flow = vivado_flow(folder, 'async_fifo', 'none', FIFO_XDC, [SYNC_2FF, ASYNC_FIFO])
    logs = ['vivado.log']
    out = folder / FPGA_OUT
    measurements = read_measurements(out, flow['output'])

    error = vivado_error(flow)
    if error:
        return job_result(folder, start, 'ERROR', error, logs, measurements)
    report_error = async_fifo_report_error(out)
    if report_error:
        return job_result(folder, start, 'ERROR', report_error, logs, measurements)

    problems = vivado_problems(flow['output'])
    problems += async_fifo_problems(out, flow['output'])
    if problems:
        return job_result(folder, start, 'FAIL', '; '.join(problems), logs, measurements)
    return job_result(folder, start, 'PASS',
                      'vivado : no ERROR, no CRITICAL WARNING; CDC both directions all Safe, rules CDC-3/CDC-6 only, '
                      f'bus skew slack >= 0, no TIMING-9/10, ASYNC_REG_cells {ASYNC_REG_CELLS}, '
                      f'gray_cells and bus skew Endpoints {GRAY_BITS} per side, CDC-6 covers all gray bits',
                      logs, measurements)


#------------------------------------------------------------
# E. gls : 같은 실행의 fpga 작업이 만든 funcsim 넷리스트 + 같은 TB (FPGA README 4절)
#------------------------------------------------------------
def run_gls_mac_pipe(folder, mul_stages):
    """gls_mac_pipe_ms<n> : fpga_mac_pipe_ms<n>의 넷리스트에 tb_mac_pipe.sv를 MUL_STAGES n으로 붙여 xsim에서 돌린다.

    넷리스트 : 같은 실행 폴더의 fpga_mac_pipe_ms<n>/out/mac_pipe_funcsim.v.
               없으면 ERROR (fpga 작업을 같은 실행에서 돌려야 한다).
    넷리스트를 만든 MUL_STAGES와 TB의 MUL_STAGES가 같아야 한다 (xsim_netlist의 --relax 설명).
    기준 : sim_runner.judge_simulation(…, 'tb_mac_pipe') PASS, PASS 줄에 "MUL_STAGES n " (xsim_netlist)
    """
    start = time.monotonic()
    folder.mkdir(parents=True)
    missing = first_missing([TB_MAC_PIPE])
    if missing:
        return job_result(folder, start, 'ERROR', f'source missing: {missing}', [])
    netlist = folder.parent / f'fpga_mac_pipe_ms{mul_stages}' / FPGA_OUT / 'mac_pipe_funcsim.v'
    if not netlist.is_file():
        return job_result(folder, start, 'ERROR',
                          f'netlist missing: {relative(netlist)} (fpga 작업을 같은 실행에서 돌려야 한다)', [])

    status, reason, logs = xsim_netlist(folder, netlist, TB_MAC_PIPE, 'tb_mac_pipe',
                                        ['-generic_top', f'MUL_STAGES={mul_stages}'], f'gls_mac_pipe_ms{mul_stages}',
                                        f'MUL_STAGES {mul_stages} ')
    return job_result(folder, start, status, reason, logs)


def run_gls_async_fifo(folder, wr_period, rd_period):
    """gls_async_fifo_<wr>_<rd> : fpga_async_fifo의 넷리스트에 tb_async_fifo.sv를 클럭 주기 wr·rd ns로 붙여 xsim에서 돌린다.

    넷리스트 : 같은 실행 폴더의 fpga_async_fifo/out/async_fifo_funcsim.v. 없으면 ERROR.
    넷리스트는 기본 parameter(DATA_W 8, ADDR_W 3)로 만들었고 TB 값도 같다.
    기준 : sim_runner.judge_simulation(…, 'tb_async_fifo') PASS, PASS 줄에 "WR_PERIOD wr ns RD_PERIOD rd ns" (xsim_netlist)
    """
    start = time.monotonic()
    folder.mkdir(parents=True)
    missing = first_missing([TB_ASYNC_FIFO])
    if missing:
        return job_result(folder, start, 'ERROR', f'source missing: {missing}', [])
    netlist = folder.parent / 'fpga_async_fifo' / FPGA_OUT / 'async_fifo_funcsim.v'
    if not netlist.is_file():
        return job_result(folder, start, 'ERROR',
                          f'netlist missing: {relative(netlist)} (fpga 작업을 같은 실행에서 돌려야 한다)', [])

    status, reason, logs = xsim_netlist(folder, netlist, TB_ASYNC_FIFO, 'tb_async_fifo',
                                        ['-generic_top', f'WR_PERIOD={wr_period}', '-generic_top', f'RD_PERIOD={rd_period}'],
                                        f'gls_async_fifo_{wr_period}_{rd_period}',
                                        f'WR_PERIOD {wr_period} ns RD_PERIOD {rd_period} ns')
    return job_result(folder, start, status, reason, logs)


#------------------------------------------------------------
# 실행 기록과 결과 출력
#------------------------------------------------------------
def git_state():
    """results.json의 git 칸 : HEAD와, rtl·tb·flow·formal·constraints 아래 커밋되지 않은 변경 (git status --porcelain 줄 목록).

    git이 없거나 저장소 루트가 Git 저장소가 아니면 {"error": "…"}를 돌려주고 실행은 이어 간다.
    """
    try:
        head = subprocess.run(['git', '-C', str(ROOT), 'rev-parse', 'HEAD'],
                              capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired) as exc:
        return {'error': f'git rev-parse HEAD : {exc}'}
    if head.returncode != 0:
        return {'error': f'git rev-parse HEAD : exit code {head.returncode}: {last_line(head.stderr)}'}

    try:
        status = subprocess.run(['git', '-C', str(ROOT), 'status', '--porcelain', '--', 'rtl', 'tb', 'flow', 'formal', 'constraints'],
                                capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired) as exc:
        return {'error': f'git status : {exc}'}
    if status.returncode != 0:
        return {'error': f'git status : exit code {status.returncode}: {last_line(status.stderr)}'}

    return {'head': head.stdout.strip(), 'dirty': status.stdout.splitlines()}


def source_hashes():
    """results.json의 sources 칸 : 입력 파일마다 저장소 기준 상대 경로 → sha256 (파일이 없으면 None)."""
    hashes = {}
    for path in SOURCES:
        if path.is_file():
            hashes[relative(path)] = sim_runner.sha256(path)
        else:
            hashes[relative(path)] = None
    return hashes


def changed_sources(before, after):
    """시작할 때와 끝날 때 잰 입력 파일 해시를 비교한다. 돌려주는 값 : 바뀐 파일의 저장소 기준 상대 경로 목록

    파일이 생기거나 없어진 것(None ↔ 해시)도 바뀐 것으로 센다.
    """
    changed = []
    for name in before:
        if before[name] != after.get(name):
            changed.append(name)
    for name in after:
        if name not in before:
            changed.append(name)
    return changed


def mark_sources_changed(jobs, changed):
    """실행 중에 입력 파일이 바뀌었으면 모든 작업을 ERROR로 바꾼다. 어느 작업이 어느 판을 읽었는지 알 수 없기 때문이다.

    사유 앞에 바뀐 파일을 적고, 원래 상태와 사유는 뒤에 남긴다.
    """
    for result in jobs.values():
        result['reason'] = (f'sources changed during the run ({", ".join(changed)}); '
                            f'was {result["status"]} : {result["reason"]}')
        result['status'] = 'ERROR'


def table_text(text):
    """마크다운 표 칸에 넣을 글 ('|'가 칸을 나누지 않게 바꾼다)."""
    return str(text).replace('|', '\\|')


def measurement_text(value):
    """측정 기록 칸 : 값이 없으면 '-'."""
    if value is None:
        return '-'
    return str(value)


def write_summary(run, args, git, jobs, changed):
    """summary.md : 작업 표, FPGA 측정 기록 표, 로그 위치, ASIC 한 줄. changed는 실행 중에 바뀐 입력 파일 목록이다."""
    module = args.module or '모두'
    only = args.only or '모두'
    if 'error' in git:
        git_text = f'Git 정보 없음 ({git["error"]})'
    else:
        git_text = f'HEAD {git["head"]}, rtl·tb·flow·formal·constraints 변경 {len(git["dirty"])}건'
    if changed:
        changed_text = f'실행 중에 바뀐 입력 파일 : {", ".join(changed)} (모든 작업을 ERROR로 바꿈)'
    else:
        changed_text = '실행 중에 바뀐 입력 파일 : 없음'

    lines = ['# v2 0-2 흐름 시험 실행 결과',
             '',
             f'- 실행 폴더 : {relative(run)}',
             f'- 고른 작업 : --module {module}, --only {only}',
             f'- {git_text}',
             f'- {changed_text}',
             '- 작업 목록과 기준 : flow/flow02/README.md',
             '',
             '## 작업',
             '',
             '| 작업 | 상태 | 걸린 초 | 사유 |',
             '|---|---|---|---|']
    for name, result in jobs.items():
        lines.append(f'| {name} | {result["status"]} | {result["wall_s"]} | {table_text(result["reason"])} |')

    fpga_rows = []
    for name, result in jobs.items():
        if 'measurements' not in result:
            continue
        values = result['measurements']
        fpga_rows.append(f'| {name} | {measurement_text(values["WNS_ns"])} | {measurement_text(values["slice_luts"])} '
                         f'| {measurement_text(values["slice_registers"])} | {measurement_text(values["lut_as_memory"])} '
                         f'| {measurement_text(values["dsps"])} | {measurement_text(values["total_power_w"])} |')
    lines += ['',
              '## FPGA 측정 기록',
              '']
    if fpga_rows:
        lines += ['기준이 아니라 기록이다. 읽지 못한 값은 "-"다.',
                  '',
                  '| 작업 | WNS (ns) | LUT | FF | LUTRAM | DSP | 전력 (W) |',
                  '|---|---|---|---|---|---|---|']
        lines += fpga_rows
    else:
        lines.append('이번 실행에는 fpga 작업이 없다.')

    lines += ['',
              '## 로그',
              '',
              '작업마다 실행 폴더 아래 <작업 이름>/ 에 있다. FPGA 보고서는 fpga_*/out/ 에 있다.',
              '']
    for name, result in jobs.items():
        logs = ', '.join(f'{name}/{log}' for log in result['logs']) or '없음'
        lines.append(f'- {name} : {logs}')

    lines += ['',
              '## ASIC',
              '',
              'ASIC 흐름 : 이 실행기에는 아직 없음. flow/asic/run_asic.py로 따로 돌린다 (flow/asic/README.md 7절)']
    (run / 'summary.md').write_text('\n'.join(lines) + '\n', encoding='utf-8')


def stage_wanted(args, stage):
    """--only가 없거나 stage와 같으면 True."""
    return args.only is None or args.only == stage


def wanted(args, module, stage):
    """--module과 --only 선택에 module·stage 작업이 들어가면 True."""
    if args.module is not None and args.module != module:
        return False
    return stage_wanted(args, stage)


def check_tools(args):
    """고른 단계가 부르는 도구 파일이 모두 있는지 본다. 하나라도 없으면 메시지를 찍고 종료 코드 2로 끝낸다."""
    needed = []
    programs = []
    if stage_wanted(args, 'lint'):
        needed += [OSS_BIN / 'verilator']
    if stage_wanted(args, 'tb'):
        needed += [VIVADO / 'xvlog', VIVADO / 'xelab', VIVADO / 'xsim', OSS_BIN / 'verilator']
        # verilator --binary는 C++ 빌드에 make와 g++를 쓴다
        programs += ['make', 'g++']
    if stage_wanted(args, 'formal'):
        needed += [OSS_BIN / 'sby', OSS_BIN / 'yosys']
    if stage_wanted(args, 'fpga'):
        needed += [VIVADO / 'vivado']
    if stage_wanted(args, 'gls'):
        needed += [VIVADO / 'xvlog', VIVADO / 'xelab', VIVADO / 'xsim', GLBL]

    missing = []
    for path in needed:
        if not path.is_file():
            missing.append(str(path))
    for program in programs:
        if shutil.which(program) is None:
            missing.append(program)
    if missing:
        print('Missing tool: ' + ', '.join(missing), file=sys.stderr)
        sys.exit(2)


#------------------------------------------------------------
# 실행 : 작업을 조합마다 한 줄씩 차례로 부른다
#------------------------------------------------------------
def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--module', choices=['mac_pipe', 'async_fifo'], help='이 모듈의 작업만 돌린다 (없으면 둘 다)')
    parser.add_argument('--only', choices=['lint', 'tb', 'formal', 'fpga', 'gls'], help='이 단계만 돌린다 (없으면 모두)')
    args = parser.parse_args()
    check_tools(args)

    run = sim_runner.new_run_folder('build/flow02')
    git = git_state()
    sources = source_hashes()
    jobs = {}

    # A. lint
    if wanted(args, 'mac_pipe', 'lint'):
        jobs['lint_mac_pipe_ms1'] = run_lint_mac_pipe(run / 'lint_mac_pipe_ms1', 1)
        jobs['lint_mac_pipe_ms2'] = run_lint_mac_pipe(run / 'lint_mac_pipe_ms2', 2)
        jobs['lint_mac_pipe_ms3'] = run_lint_mac_pipe(run / 'lint_mac_pipe_ms3', 3)
    if wanted(args, 'async_fifo', 'lint'):
        jobs['lint_async_fifo'] = run_lint_async_fifo(run / 'lint_async_fifo')
    if wanted(args, 'mac_pipe', 'lint'):
        jobs['lint_formal_mac_pipe'] = run_lint_formal_mac_pipe(run / 'lint_formal_mac_pipe')
    if wanted(args, 'async_fifo', 'lint'):
        jobs['lint_formal_async_fifo'] = run_lint_formal_async_fifo(run / 'lint_formal_async_fifo')

    # B. tb : xsim, 그 다음 Verilator
    if wanted(args, 'mac_pipe', 'tb'):
        jobs['tb_xsim_mac_pipe_ms1'] = run_tb_xsim_mac_pipe(run / 'tb_xsim_mac_pipe_ms1', 1)
        jobs['tb_xsim_mac_pipe_ms2'] = run_tb_xsim_mac_pipe(run / 'tb_xsim_mac_pipe_ms2', 2)
        jobs['tb_xsim_mac_pipe_ms3'] = run_tb_xsim_mac_pipe(run / 'tb_xsim_mac_pipe_ms3', 3)
    if wanted(args, 'async_fifo', 'tb'):
        jobs['tb_xsim_async_fifo_10_13'] = run_tb_xsim_async_fifo(run / 'tb_xsim_async_fifo_10_13', 10, 13)
        jobs['tb_xsim_async_fifo_13_10'] = run_tb_xsim_async_fifo(run / 'tb_xsim_async_fifo_13_10', 13, 10)
    if wanted(args, 'mac_pipe', 'tb'):
        jobs['tb_vl_mac_pipe_ms1'] = run_tb_vl_mac_pipe(run / 'tb_vl_mac_pipe_ms1', 1)
        jobs['tb_vl_mac_pipe_ms2'] = run_tb_vl_mac_pipe(run / 'tb_vl_mac_pipe_ms2', 2)
        jobs['tb_vl_mac_pipe_ms3'] = run_tb_vl_mac_pipe(run / 'tb_vl_mac_pipe_ms3', 3)
    if wanted(args, 'async_fifo', 'tb'):
        jobs['tb_vl_async_fifo_10_13'] = run_tb_vl_async_fifo(run / 'tb_vl_async_fifo_10_13', 10, 13)
        jobs['tb_vl_async_fifo_13_10'] = run_tb_vl_async_fifo(run / 'tb_vl_async_fifo_13_10', 13, 10)

    # C. formal : 오래 걸리는 async_fifo prove를 마지막에
    if wanted(args, 'mac_pipe', 'formal'):
        jobs['formal_mac_pipe_prove'] = run_formal_mac_pipe(run / 'formal_mac_pipe_prove', 'prove')
        jobs['formal_mac_pipe_cover'] = run_formal_mac_pipe(run / 'formal_mac_pipe_cover', 'cover')
    if wanted(args, 'async_fifo', 'formal'):
        jobs['formal_async_fifo_cover'] = run_formal_async_fifo(run / 'formal_async_fifo_cover', 'cover',
                                                                SBY_FIFO_COVER_S)
        jobs['formal_async_fifo_prove'] = run_formal_async_fifo(run / 'formal_async_fifo_prove', 'prove',
                                                                SBY_FIFO_PROVE_S)

    # D. fpga
    if wanted(args, 'mac_pipe', 'fpga'):
        jobs['fpga_mac_pipe_ms1'] = run_fpga_mac_pipe(run / 'fpga_mac_pipe_ms1', 1)
        jobs['fpga_mac_pipe_ms2'] = run_fpga_mac_pipe(run / 'fpga_mac_pipe_ms2', 2)
        jobs['fpga_mac_pipe_ms3'] = run_fpga_mac_pipe(run / 'fpga_mac_pipe_ms3', 3)
    if wanted(args, 'async_fifo', 'fpga'):
        jobs['fpga_async_fifo'] = run_fpga_async_fifo(run / 'fpga_async_fifo')

    # E. gls : 같은 실행의 fpga 작업 넷리스트를 쓴다
    if wanted(args, 'mac_pipe', 'gls'):
        jobs['gls_mac_pipe_ms1'] = run_gls_mac_pipe(run / 'gls_mac_pipe_ms1', 1)
        jobs['gls_mac_pipe_ms2'] = run_gls_mac_pipe(run / 'gls_mac_pipe_ms2', 2)
        jobs['gls_mac_pipe_ms3'] = run_gls_mac_pipe(run / 'gls_mac_pipe_ms3', 3)
    if wanted(args, 'async_fifo', 'gls'):
        jobs['gls_async_fifo_10_13'] = run_gls_async_fifo(run / 'gls_async_fifo_10_13', 10, 13)
        jobs['gls_async_fifo_13_10'] = run_gls_async_fifo(run / 'gls_async_fifo_13_10', 13, 10)

    # 입력 파일이 실행 중에 바뀌었는지 : 끝날 때 해시를 다시 잰다 (시작할 때만 재면 중간에 바뀐 것을 모른다)
    sources_end = source_hashes()
    changed = changed_sources(sources, sources_end)
    if changed:
        mark_sources_changed(jobs, changed)

    # 결과 파일
    report = dict(git=git, sources=sources, sources_changed=changed, jobs=jobs)
    (run / 'results.json').write_text(json.dumps(report, indent=2, ensure_ascii=False) + '\n', encoding='utf-8')
    write_summary(run, args, git, jobs, changed)

    passed = 0
    for result in jobs.values():
        if result['status'] == 'PASS':
            passed += 1
    print(f'PASS {passed} / {len(jobs)}. 결과 : {run / "results.json"}, {run / "summary.md"}')
    if passed == len(jobs):
        return 0
    return 1


if __name__ == '__main__':
    sys.exit(main())

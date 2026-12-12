#!/usr/bin/env python3
"""sim_runner.py 자체 시험 : 판정 함수, 실행기 흐름, verify, 실제 회귀를 한 번에 다시 확인한다.

실행 : python3 tools/selftest/selftest_sim_runner.py <작업 폴더> [A|B|C|D]   (생략하면 전부)
       작업 폴더는 저장소 밖이어야 한다 (D가 저장소 사본을 그 안에 만든다). 전부 약 11분.

   A : 판정 규칙을 만들 때 쓴 실험 TB(tb_xexp) 35경우, 도구 오류 6경우, 판정 순서 8경우
   B : 판정 규칙을 만든 뒤에 쓴 새 사례(tb_selftest) 17경우와 실행 중 xsimk 강제 종료
   C : run_tests → make_report → finish 흐름 6경우
   D : 실제 트리 전체 회귀, verify 변조 17경우, 사본 트리 결함 4경우 (실제 트리는 고치지 않는다)

기대값은 docs/evidence/f2_stage1_2026-12-11/selftest_output.txt에 기록된 최종 판정이다.
실행 중 오류를 TB 실패보다 먼저 보는 판정 순서는 A3에서,
verify의 compile log·counts·setup·problems 검사는 D1의 m~p에서 따로 확인한다.
sim_runner.py를 고치면 이 시험을 다시 돌린다.
"""
import json
import os
import shutil
import signal
import subprocess
import sys
import threading
import time
import types
from pathlib import Path

# 이 파일은 <저장소>/tools/selftest/ 에 있다
PROJECT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(PROJECT / 'tools'))
import sim_runner  # noqa: E402

VIVADO = sim_runner.VIVADO_BIN
EXPERIMENT_TB = PROJECT / 'docs/evidence/f2_runner_design_2026-12-11'
SELFTEST_TB = PROJECT / 'tools/selftest'
WORK = Path(sys.argv[1]).resolve()
PART = sys.argv[2] if len(sys.argv) > 2 else 'all'

# 합성 콘솔의 마지막 줄 : xsim이 정상으로 끝날 때 찍는 줄
EXIT_LINE = 'INFO: [Common 17-206] Exiting xsim at Sat Dec 12 00:00:00 2026...'

ok_count = 0
bad_list = []


# ---------------------------------------------------------------------------
# 확인 함수
# ---------------------------------------------------------------------------
def expect(label, actual, expected, detail=''):
    """actual이 expected와 같으면 OK, 다르면 BAD를 찍고 BAD 목록에 넣는다."""
    global ok_count
    if actual == expected:
        ok_count += 1
        print(f'  OK  {label} : {actual}   {detail}'[:300], flush=True)
    else:
        bad_list.append(label)
        print(f'  BAD {label} : 기대 {expected}, 결과 {actual}   {detail}'[:600], flush=True)


# ---------------------------------------------------------------------------
# 도구 실행 보조 함수 (sim_runner.execute로 실행하고 sim_runner의 판정 함수로 판정한다)
# ---------------------------------------------------------------------------
def make_empty_folder(path):
    if path.exists():
        shutil.rmtree(path)
    path.mkdir(parents=True)
    return path


def compile_vhdl(folder, source, log):
    result = sim_runner.execute([VIVADO / 'xvhdl', '--2008', '--work', 'xil_defaultlib', source],
                                folder, folder / log, 60)
    status, reason = sim_runner.judge_tool(result, 'COMPILE_ERROR')
    return status, reason


def compile_sv(folder, source, log, define=None):
    command = [VIVADO / 'xvlog', '-sv', '--work', 'xil_defaultlib']
    if define:
        command += ['-d', define]
    command += [source]
    result = sim_runner.execute(command, folder, folder / log, 60)
    status, reason = sim_runner.judge_tool(result, 'COMPILE_ERROR')
    return status, reason


def elaborate(folder, top, snapshot, generic=None):
    command = [VIVADO / 'xelab', 'xil_defaultlib.' + top, '-s', snapshot]
    if generic:
        command += ['-generic_top', generic]
    result = sim_runner.execute(command, folder, folder / f'{snapshot}_elab.log', 60)
    status, reason = sim_runner.judge_tool(result, 'ELAB_ERROR')
    return status, reason


def simulate(folder, snapshot, pass_name, log_name, limit, plusarg=None):
    command = [VIVADO / 'xsim', snapshot, '-runall', '-log', f'{log_name}_xsim.log']
    if plusarg:
        command += ['-testplusarg', plusarg]
    result = sim_runner.execute(command, folder, folder / f'{log_name}_console.log', limit)
    status, reason = sim_runner.judge_simulation(result, pass_name)
    return status, reason, result


def xsimk_left(folder):
    """folder 아래에서 아직 돌고 있는 xsimk 프로세스 번호."""
    found = []
    for entry in Path('/proc').iterdir():
        if not entry.name.isdigit():
            continue
        try:
            name = (entry / 'comm').read_text().strip()
            cwd = os.readlink(entry / 'cwd')
        except OSError:
            continue
        if name == 'xsimk' and cwd.startswith(str(folder)):
            found.append(entry.name)
    return found


# ---------------------------------------------------------------------------
# A. 판정 규칙을 만들 때 쓴 실험 TB(tb_xexp)를 현재 판정 함수로 다시 판정
# ---------------------------------------------------------------------------
def expect_xexp_vhdl(folder, case_id, expected, what, limit=20):
    """tb_xexp_vhdl을 CASE_ID 하나로 엘라보레이션하고 실행해 판정한다."""
    snapshot = f'xexp_v{case_id}'
    status, reason = elaborate(folder, 'tb_xexp_vhdl', snapshot, generic=f'CASE_ID={case_id}')
    if status is None:
        status, reason, _ = simulate(folder, snapshot, 'tb_xexp_vhdl', snapshot, limit)
    expect(f'V{case_id:02d} {what}', status, expected, reason)


def expect_xexp_sv(folder, case_id, expected, what, limit=20):
    """이미 만든 tb_xexp_sv 스냅숏을 +CASE=n으로 실행해 판정한다."""
    status, reason, _ = simulate(folder, 'xexp_sv', 'tb_xexp_sv', f'xexp_s{case_id}', limit,
                                 plusarg=f'CASE={case_id}')
    expect(f'S{case_id:02d} {what}', status, expected, reason)


def expect_console(what, lines, expected):
    """xsim을 돌리지 않고, 정한 콘솔 줄만으로 judge_simulation을 확인한다."""
    result = dict(returncode=0, output='\n'.join(lines) + '\n', timed_out=False, left=False,
                  limit_s=1, wall_s=0)
    status, reason = sim_runner.judge_simulation(result, 'tb_t')
    expect(what, status, expected, reason)


def part_a():
    folder = make_empty_folder(WORK / 'A')

    print('A1. tb_xexp_vhdl 18경우', flush=True)
    status, reason = compile_vhdl(folder, EXPERIMENT_TB / 'tb_xexp_vhdl.vhd', 'xvhdl.log')
    expect('tb_xexp_vhdl 컴파일', status, None, reason)
    expect_xexp_vhdl(folder, 1, 'PASS', 'PASS 뒤 stop')
    expect_xexp_vhdl(folder, 2, 'PASS', 'PASS 뒤 finish')
    expect_xexp_vhdl(folder, 3, 'PASS', 'PASS 뒤 finish(1)')
    expect_xexp_vhdl(folder, 4, 'PASS', 'PASS 뒤 stop(1)')
    expect_xexp_vhdl(folder, 5, 'INCOMPLETE', 'PASS 뒤 stop 없이 자연 종료')
    expect_xexp_vhdl(folder, 6, 'PASS', 'severity note 뒤 PASS')
    expect_xexp_vhdl(folder, 7, 'PASS', 'severity warning 뒤 PASS')
    expect_xexp_vhdl(folder, 8, 'FAIL', 'severity error 뒤 PASS')
    expect_xexp_vhdl(folder, 9, 'FAIL', 'severity failure')
    expect_xexp_vhdl(folder, 10, 'FAIL', 'PASS 뒤 severity error')
    expect_xexp_vhdl(folder, 11, 'FAIL', 'PASS 뒤 severity failure')
    expect_xexp_vhdl(folder, 12, 'INCOMPLETE', '판정 문구 없음')
    expect_xexp_vhdl(folder, 13, 'FAIL', 'TEST FAIL 뒤 TEST PASS')
    expect_xexp_vhdl(folder, 14, 'TIMEOUT', '끝나지 않는 클럭 (제한 8초)', limit=8)
    expect_xexp_vhdl(folder, 15, 'FAIL', 'TB 내부 시간 초과 failure')
    expect_xexp_vhdl(folder, 16, 'SIM_ERROR', '배열 범위 밖 첨자')
    expect_xexp_vhdl(folder, 17, 'FAIL', '메시지 없는 severity error')
    expect_xexp_vhdl(folder, 18, 'FAIL', '메시지 없는 severity failure')

    print('A1. tb_xexp_sv 17경우', flush=True)
    status, reason = compile_sv(folder, EXPERIMENT_TB / 'tb_xexp_sv.sv', 'xvlog.log')
    expect('tb_xexp_sv 컴파일', status, None, reason)
    status, reason = elaborate(folder, 'tb_xexp_sv', 'xexp_sv')
    expect('tb_xexp_sv 엘라보레이션', status, None, reason)
    expect_xexp_sv(folder, 1, 'PASS', 'PASS 뒤 $finish')
    expect_xexp_sv(folder, 2, 'PASS', 'PASS 뒤 $stop')
    expect_xexp_sv(folder, 3, 'FAIL', '$fatal')
    expect_xexp_sv(folder, 4, 'FAIL', '$error 뒤 PASS')
    expect_xexp_sv(folder, 5, 'PASS', '$warning 뒤 PASS')
    expect_xexp_sv(folder, 6, 'PASS', '$info 뒤 PASS')
    expect_xexp_sv(folder, 7, 'FAIL', '동작 없는 즉시 assert 실패')
    expect_xexp_sv(folder, 8, 'FAIL', 'assert else $error')
    expect_xexp_sv(folder, 9, 'FAIL', 'PASS 뒤 $error')
    expect_xexp_sv(folder, 10, 'INCOMPLETE', '판정 문구 없음')
    expect_xexp_sv(folder, 11, 'FAIL', 'TEST FAIL 뒤 TEST PASS')
    expect_xexp_sv(folder, 12, 'TIMEOUT', '끝나지 않는 클럭 (제한 8초)', limit=8)
    expect_xexp_sv(folder, 13, 'FAIL', 'TB 내부 시간 초과 TEST FAIL')
    expect_xexp_sv(folder, 14, 'INCOMPLETE', 'PASS 뒤 $finish 없이 자연 종료')
    expect_xexp_sv(folder, 15, 'FAIL', '동시 assertion 실패')
    expect_xexp_sv(folder, 16, 'SIM_ERROR', '없는 $readmemh 파일')
    expect_xexp_sv(folder, 17, 'FAIL', 'PASS 뒤 $fatal')

    print('A2. 엘라보레이션·스냅숏·컴파일 오류', flush=True)
    status, reason = elaborate(folder, 'tb_xexp_elab_vhdl', 'elab_vhdl')
    expect('VHDL 최상위 generic에 값 없음', status, 'ELAB_ERROR', reason)

    status, reason = elaborate(folder, 'tb_xexp_elab_sv', 'elab_sv')
    expect('SV 없는 모듈 인스턴스', status, 'ELAB_ERROR', reason)

    status, reason = elaborate(folder, 'no_such_top', 'elab_missing')
    expect('없는 최상위', status, 'ELAB_ERROR', reason)

    status, reason, _ = simulate(folder, 'no_such_snapshot', 'tb_t', 'no_snapshot', 20)
    expect('없는 스냅숏 실행', status, 'SIM_ERROR', reason)

    # 구문 오류 컴파일은 라이브러리를 건드릴 수 있으므로 위의 확인이 끝난 뒤에 한다.
    broken_vhdl = folder / 'tb_xexp_vhdl_broken.vhd'
    text = (EXPERIMENT_TB / 'tb_xexp_vhdl.vhd').read_text(encoding='utf-8')
    broken_vhdl.write_text(text.replace('end architecture sim;', 'end architecture sim', 1), encoding='utf-8')
    status, reason = compile_vhdl(folder, broken_vhdl, 'broken_xvhdl.log')
    expect('VHDL 구문 오류 (end architecture 뒤 ; 삭제)', status, 'COMPILE_ERROR', reason)

    status, reason = compile_sv(folder, EXPERIMENT_TB / 'tb_xexp_sv.sv', 'broken_xvlog.log',
                                define='XEXP_SYNTAX_ERROR')
    expect('SV 구문 오류 (XEXP_SYNTAX_ERROR 정의)', status, 'COMPILE_ERROR', reason)

    print('A3. 판정 순서 (정한 콘솔 줄로 확인)', flush=True)
    expect_console('TB 실패 뒤 실행 중 ERROR → 실행 오류가 먼저', [
        'Error: TC1 FAIL : expected 1 actual 0',
        'ERROR: Index 4 out of bound 0 to 3',
        '$finish called at time : 20 ns',
        EXIT_LINE,
    ], 'SIM_ERROR')
    expect_console('Failure 뒤 FATAL_ERROR 반복 한도 → 실행 오류가 먼저', [
        'Failure: TC2 FAIL : expected 1 actual 0',
        'FATAL_ERROR: Iteration limit 10000 is reached.',
        EXIT_LINE,
    ], 'SIM_ERROR')
    expect_console('동시 assertion 실패만 → FAIL', [
        'ERROR: Assertion failed.',
        'TEST PASS tb_t',
        '$finish called at time : 60 ns',
        EXIT_LINE,
    ], 'FAIL')
    expect_console('동시 assertion 실패와 실행 중 ERROR → 실행 오류가 먼저', [
        'ERROR: Assertion failed.',
        'ERROR: Index 4 out of bound 0 to 3',
        EXIT_LINE,
    ], 'SIM_ERROR')
    expect_console('입력 파일 경고 → SIM_ERROR', [
        'WARNING: File w0.mem referenced on tb_t.sv at line 10 cannot be opened for reading.',
        'TEST PASS tb_t',
        '$finish called at time : 20 ns',
        EXIT_LINE,
    ], 'SIM_ERROR')
    expect_console('정상', [
        'TEST PASS tb_t',
        '$finish called at time : 20 ns',
        EXIT_LINE,
    ], 'PASS')
    expect_console('이름이 앞부분만 같은 PASS (tb_t2)', [
        'TEST PASS tb_t2',
        '$finish called at time : 20 ns',
        EXIT_LINE,
    ], 'INCOMPLETE')
    expect_console('Exiting xsim 줄 없음', [
        'TEST PASS tb_t',
        '$finish called at time : 20 ns',
    ], 'SIM_ERROR')


# ---------------------------------------------------------------------------
# B. 판정 규칙을 만든 뒤에 쓴 새 사례(tools/selftest)
# ---------------------------------------------------------------------------
def expect_selftest_vhdl(folder, case_id, expected, what, limit=20):
    snapshot = f'self_v{case_id}'
    status, reason = elaborate(folder, 'tb_selftest_vhdl', snapshot, generic=f'CASE_ID={case_id}')
    if status is None:
        status, reason, _ = simulate(folder, snapshot, 'tb_selftest_vhdl', snapshot, limit)
    expect(f'v{case_id} {what}', status, expected, reason)


def expect_selftest_sv(folder, case_id, expected, what):
    status, reason, _ = simulate(folder, 'self_sv', 'tb_selftest_sv', f'self_s{case_id}', 20,
                                 plusarg=f'CASE={case_id}')
    expect(f's{case_id} {what}', status, expected, reason)


def kill_xsimk_after(folder, seconds):
    """seconds초 뒤에 folder 아래 xsimk를 SIGKILL로 끝내는 타이머를 건다."""
    def kill():
        for pid in xsimk_left(folder):
            os.kill(int(pid), signal.SIGKILL)
    timer = threading.Timer(seconds, kill)
    timer.start()
    return timer


def part_b():
    folder = make_empty_folder(WORK / 'B')
    # s22·s23이 읽는 입력 파일 : 단어 수가 모자란 파일, 16진이 아닌 문자가 든 파일
    (folder / 'few_words.mem').write_text('11\n22\n', encoding='utf-8')
    (folder / 'bad_chars.mem').write_text('00\nzz\n00\n00\n', encoding='utf-8')

    print('B. tb_selftest_vhdl 10경우', flush=True)
    status, reason = compile_vhdl(folder, SELFTEST_TB / 'tb_selftest_vhdl.vhd', 'xvhdl.log')
    expect('tb_selftest_vhdl 컴파일', status, None, reason)
    expect_selftest_vhdl(folder, 1, 'PASS', '정상')
    expect_selftest_vhdl(folder, 2, 'SIM_ERROR', '0 지연 되먹임 (델타 반복 한도)')
    expect_selftest_vhdl(folder, 3, 'PASS', 'file_open 실패를 TB가 처리 (판정 함수 수준)')
    expect_selftest_vhdl(folder, 4, 'INCOMPLETE', 'PASS 문구 두 번')
    expect_selftest_vhdl(folder, 5, 'INCOMPLETE', '다른 TB 이름의 PASS')
    expect_selftest_vhdl(folder, 6, 'FAIL', 'PASS 뒤 severity error')
    expect_selftest_vhdl(folder, 7, 'SIM_ERROR', '실행 중 0으로 나눔')
    expect_selftest_vhdl(folder, 8, 'INCOMPLETE', 'PASS 전에 finish')
    expect_selftest_vhdl(folder, 9, 'FAIL', 'PASS 뒤 다른 프로세스의 늦은 failure')
    expect_selftest_vhdl(folder, 10, 'TIMEOUT', '오래 걸리는 시뮬레이션 (제한 8초)', limit=8)

    print('B. v10 실행 중 xsimk 강제 종료', flush=True)
    timer = kill_xsimk_after(folder, 7)
    status, reason, result = simulate(folder, 'self_v10', 'tb_selftest_vhdl', 'self_v10_kill7', 40)
    timer.cancel()
    expect('v10 7초에 xsimk 종료', status, 'SIM_ERROR', f'{reason} | exit {result["returncode"]}')
    expect('v10 7초 종료 뒤 남은 xsimk', xsimk_left(folder), [])

    timer = kill_xsimk_after(folder, 12)
    status, reason, result = simulate(folder, 'self_v10', 'tb_selftest_vhdl', 'self_v10_kill12', 40)
    timer.cancel()
    expect('v10 12초에 xsimk 종료', status, 'SIM_ERROR', f'{reason} | exit {result["returncode"]}')
    expect('v10 12초 종료 뒤 남은 xsimk', xsimk_left(folder), [])

    print('B. tb_selftest_sv 7경우', flush=True)
    status, reason = compile_sv(folder, SELFTEST_TB / 'tb_selftest_sv.sv', 'xvlog.log')
    expect('tb_selftest_sv 컴파일', status, None, reason)
    status, reason = elaborate(folder, 'tb_selftest_sv', 'self_sv')
    expect('tb_selftest_sv 엘라보레이션', status, None, reason)
    expect_selftest_sv(folder, 21, 'PASS', '정상')
    expect_selftest_sv(folder, 22, 'PASS', '단어 수가 모자란 $readmemh 파일 (판정 함수 수준)')
    expect_selftest_sv(folder, 23, 'PASS', '16진이 아닌 문자가 든 $readmemh 파일 (판정 함수 수준)')
    expect_selftest_sv(folder, 24, 'FAIL', '$finish 뒤 final에서 $error')
    expect_selftest_sv(folder, 25, 'FAIL', 'PASS 뒤 늦은 $fatal')
    expect_selftest_sv(folder, 26, 'FAIL', '"Error:"로 시작하는 $display')
    expect_selftest_sv(folder, 27, 'INCOMPLETE', '줄바꿈 없는 $write PASS')

    print('B. 실행 전 입력 파일 검사', flush=True)
    missing = sim_runner.missing_data_files([SELFTEST_TB / 'tb_selftest_vhdl.vhd',
                                             SELFTEST_TB / 'tb_selftest_sv.sv'], folder)
    expect('v3이 여는 없는 파일을 실행 전에 찾음', missing, ['no_such_input.txt'])


# ---------------------------------------------------------------------------
# C. 실행기 수준 : run_tests → make_report → finish 전체 흐름
# ---------------------------------------------------------------------------
# verify가 runner 이름으로 TESTS를 읽으므로(registered_tests), 시험용 TESTS를
# 'selftest_runner'라는 모듈 이름으로 등록해 둔다.
SELFTEST_TESTS = {
    'tb_selftest_vhdl': sim_runner.Test('tools/selftest/tb_selftest_vhdl.vhd', 60, 60),
    'tb_selftest_fail_vhdl': sim_runner.Test('tools/selftest/tb_selftest_vhdl.vhd', 60, 60),
    'tb_selftest_missing': sim_runner.Test('tools/selftest/tb_selftest_vhdl.vhd', 60, 60),
    'tb_selftest_sv': sim_runner.Test('tools/selftest/tb_selftest_sv.sv', 60, 60),
    'tb_selftest_hang_vhdl': sim_runner.Test('tools/selftest/tb_selftest_vhdl.vhd', 60, 8),
}
selftest_runner = types.ModuleType('selftest_runner')
selftest_runner.TESTS = SELFTEST_TESTS
sys.modules['selftest_runner'] = selftest_runner

SELFTEST_INPUTS = [SELFTEST_TB / 'tb_selftest_vhdl.vhd', SELFTEST_TB / 'tb_selftest_sv.sv',
                   PROJECT / 'tools/sim_runner.py']


def run_selftest_runner(folder, selected=None, fail_fast=False, compile_define=None):
    """run_vhdl_validation.py의 main과 같은 순서로 시험용 TB 5개를 돌린다."""
    before = sim_runner.hash_inputs(SELFTEST_INPUTS)
    sv_compile = [VIVADO / 'xvlog', '-sv', '--work', 'xil_defaultlib']
    if compile_define:
        sv_compile += ['-d', compile_define]
    sv_compile += [SELFTEST_TB / 'tb_selftest_sv.sv']
    setup_status, setup_reason, compile_logs = sim_runner.compile_sources([
        ([VIVADO / 'xvhdl', '--2008', '--work', 'xil_defaultlib', SELFTEST_TB / 'tb_selftest_vhdl.vhd'],
         'xvhdl.log'),
        (sv_compile, 'xvlog.log'),
    ], folder)
    if setup_status:
        results = sim_runner.skip_all(SELFTEST_TESTS, f'not run: {setup_reason}')
    else:
        results = sim_runner.run_tests(SELFTEST_TESTS, selected or list(SELFTEST_TESTS), folder, '_self',
                                       fail_fast)
    after = sim_runner.hash_inputs(SELFTEST_INPUTS)
    report = sim_runner.make_report('selftest_runner.py', results, before, after, setup_status,
                                    setup_reason, compile_logs, folder)
    exit_code = sim_runner.finish(folder, report, 'selftest')
    return report, exit_code


def status_of(report, name):
    return report['results'][name]['status']


def part_c():
    print('C1. 컴파일 오류 (SELFTEST_COMPILE_ERROR 정의)', flush=True)
    folder = make_empty_folder(WORK / 'C1')
    report, exit_code = run_selftest_runner(folder, compile_define='SELFTEST_COMPILE_ERROR')
    expect('실행 상태', report['status'], 'COMPILE_ERROR')
    expect('종료 코드', exit_code, 1)
    expect('시험별 상태 수', report['counts'], {'SKIP': 5})
    expect('validation.json 있음', (folder / 'validation.json').is_file(), True)
    expect('xvlog.log 있음', (folder / 'xvlog.log').is_file(), True)

    print('C2. 다섯 시험을 끝까지 실행', flush=True)
    folder = make_empty_folder(WORK / 'C2')
    report, exit_code = run_selftest_runner(folder)
    expect('tb_selftest_vhdl', status_of(report, 'tb_selftest_vhdl'), 'PASS')
    expect('tb_selftest_fail_vhdl', status_of(report, 'tb_selftest_fail_vhdl'), 'FAIL')
    expect('tb_selftest_missing', status_of(report, 'tb_selftest_missing'), 'ELAB_ERROR')
    expect('tb_selftest_sv', status_of(report, 'tb_selftest_sv'), 'PASS')
    expect('tb_selftest_hang_vhdl', status_of(report, 'tb_selftest_hang_vhdl'), 'TIMEOUT')
    expect('실행 상태 (ELAB_ERROR가 가장 앞 순위)', report['status'], 'ELAB_ERROR')
    expect('종료 코드', exit_code, 1)
    expect('tests에 든 PASS 수', len(report['tests']), 2)
    expect('problems 수 (FAIL, ELAB_ERROR, TIMEOUT)', len(report['problems']), 3, str(report['problems']))
    expect('FAIL 시험의 콘솔 해시 기록', 'console' in report['results']['tb_selftest_fail_vhdl']['logs'], True)
    expect('시간 초과 뒤 남은 xsimk', xsimk_left(folder), [])
    expect('verify가 이 실행을 거부', len(sim_runner.verify(folder / 'validation.json')) > 0, True)

    print('C3. --fail-fast', flush=True)
    folder = make_empty_folder(WORK / 'C3')
    report, exit_code = run_selftest_runner(folder, fail_fast=True)
    expect('실행 상태', report['status'], 'FAIL')
    expect('시험별 상태 수', report['counts'], {'PASS': 1, 'FAIL': 1, 'SKIP': 3})
    expect('건너뛴 이유가 problems에 있음',
           'SKIP 3: --fail-fast after tb_selftest_fail_vhdl' in report['problems'], True, str(report['problems']))

    print('C4. 이전 실행 파일이 남은 폴더', flush=True)
    folder = make_empty_folder(WORK / 'C4')
    old_console = folder / 'tb_selftest_missing_console.log'
    old_console.write_text('TEST PASS tb_selftest_missing\n$finish called at time : 1 ns\n' + EXIT_LINE + '\n',
                           encoding='utf-8')
    (folder / 'validation.json').write_text('{"status": "PASS"}\n', encoding='utf-8')
    report, exit_code = run_selftest_runner(folder, selected=['tb_selftest_missing'])
    saved = json.loads((folder / 'validation.json').read_text(encoding='utf-8'))
    expect('tb_selftest_missing (이전 PASS 콘솔을 쓰지 않음)', status_of(report, 'tb_selftest_missing'), 'ELAB_ERROR')
    expect('이전 콘솔 삭제', old_console.exists(), False)
    expect('validation.json 교체', saved['status'], 'ELAB_ERROR')
    expect('validation.json.partial 없음', (folder / 'validation.json.partial').exists(), False)

    print('C5. 일부만 선택', flush=True)
    folder = make_empty_folder(WORK / 'C5')
    report, exit_code = run_selftest_runner(folder, selected=['tb_selftest_vhdl'])
    expect('실행 상태', report['status'], 'INCOMPLETE')
    expect('selection', report['selection'], 'partial')
    expect('건너뛴 이유가 problems에 있음', 'SKIP 4: not selected' in report['problems'], True)
    expect('종료 코드', exit_code, 1)

    print('C6. 실행 중 입력이 바뀐 경우 (make_report만 호출)', flush=True)
    results = {'tb_a': dict(status='PASS', reason='TEST PASS tb_a')}
    report = sim_runner.make_report('selftest_runner.py', results, {'a.vhd': 'hash1'}, {'a.vhd': 'hash2'},
                                    None, '', {}, WORK)
    expect('실행 상태', report['status'], 'INCOMPLETE')
    expect('problems', report['problems'], ['inputs changed while the run was in progress: a.vhd'])


# ---------------------------------------------------------------------------
# D. 실제 저장소 트리 : 정상 회귀, verify 변조, 사본 트리 결함 4가지
# ---------------------------------------------------------------------------
def run_validation(tree, extra_args=()):
    """tree에서 tools/run_vhdl_validation.py를 돌리고 (종료 코드, 보고서, 보고서 경로)를 돌려준다."""
    start = time.monotonic()
    process = subprocess.run(['python3', 'tools/run_vhdl_validation.py', *extra_args], cwd=tree,
                             text=True, capture_output=True)
    console = process.stdout + process.stderr
    print(console.strip()[-1200:], flush=True)
    print(f'  종료 코드 {process.returncode}, {round(time.monotonic() - start, 1)} s', flush=True)
    report_path = None
    for line in console.splitlines():
        if 'Evidence: ' in line:
            report_path = Path(line.split('Evidence: ')[1].strip())
    report = json.loads(report_path.read_text(encoding='utf-8'))
    return process.returncode, report, report_path


def run_verify_command(report_path):
    process = subprocess.run(['python3', 'tools/sim_runner.py', 'verify', str(report_path)], cwd=PROJECT,
                             text=True, capture_output=True)
    last_line = (process.stdout + process.stderr).strip().splitlines()[-1]
    return process.returncode, last_line


def copy_run_folder(run_folder, name):
    """실행 폴더의 파일을 변조용 새 폴더로 복사한다."""
    folder = make_empty_folder(WORK / 'D1' / name)
    for item in run_folder.iterdir():
        if item.is_file():
            shutil.copy2(item, folder / item.name)
    return folder


def read_report(folder):
    return json.loads((folder / 'validation.json').read_text(encoding='utf-8'))


def save_report(folder, report):
    (folder / 'validation.json').write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')


def expect_verify_finds(label, folder, text):
    """verify가 text를 담은 문제를 하나 이상 찾아야 한다."""
    problems = sim_runner.verify(folder / 'validation.json')
    found = any(text in problem for problem in problems)
    expect(label, found, True, str(problems)[:250])


def copy_tree(name):
    """build·.git·__pycache__를 뺀 저장소 사본을 만든다."""
    tree = WORK / 'D_trees' / name
    if tree.exists():
        shutil.rmtree(tree)
    tree.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(['rsync', '-a', '--exclude', 'build', '--exclude', '.git', '--exclude', '__pycache__',
                    f'{PROJECT}/', f'{tree}/'], check=True)
    return tree


def replace_once(path, old, new):
    text = path.read_text(encoding='utf-8')
    if text.count(old) != 1:
        raise SystemExit(f'{path}: "{old}"가 정확히 한 번 있어야 함')
    path.write_text(text.replace(old, new), encoding='utf-8')


def part_d():
    print('D0. 실제 트리 전체 회귀', flush=True)
    exit_code, report, report_path = run_validation(PROJECT)
    expect('종료 코드', exit_code, 0)
    expect('실행 상태', report['status'], 'PASS')
    expect('PASS 수', len(report['tests']), 13)
    # run_iv9sk2hc : 2026-12-11 1단계 최종 실행. build/는 Git에 없으므로 그 PC에서만 비교한다.
    earlier_path = PROJECT / 'build/vhdl_validation/run_iv9sk2hc/validation.json'
    if earlier_path.is_file():
        earlier = json.loads(earlier_path.read_text(encoding='utf-8'))
        expect('PASS 문구 13개가 이전 최종 실행 run_iv9sk2hc와 같음', report['tests'] == earlier['tests'], True)
    else:
        print('  --  run_iv9sk2hc 폴더가 없어 PASS 문구 비교를 건너뜀', flush=True)
    verify_exit, verify_line = run_verify_command(report_path)
    expect('verify 명령 종료 코드', verify_exit, 0, verify_line)

    print('D1. verify 변조 (실행 폴더 사본에서)', flush=True)
    run_folder = report_path.parent

    folder = copy_run_folder(run_folder, 'a_original')
    expect('a 원본 사본', sim_runner.verify(folder / 'validation.json'), [])

    folder = copy_run_folder(run_folder, 'b_truncated')
    text = (folder / 'validation.json').read_text(encoding='utf-8')
    (folder / 'validation.json').write_text(text[:500], encoding='utf-8')
    expect_verify_finds('b 중간에서 잘린 validation.json', folder, 'cannot read')

    folder = copy_run_folder(run_folder, 'c_source_hash')
    report = read_report(folder)
    report['source_sha256']['tools/run_vhdl_validation.py'] = '0' * 64
    save_report(folder, report)
    expect_verify_finds('c 소스 해시 하나 변경', folder, 'tools/run_vhdl_validation.py: changed since the run')
    source_hash_folder = folder

    folder = copy_run_folder(run_folder, 'd_result_removed')
    report = read_report(folder)
    del report['results']['tb_axi']
    save_report(folder, report)
    expect_verify_finds('d tb_axi 결과 삭제', folder, 'tb_axi: no result')

    folder = copy_run_folder(run_folder, 'e_console_changed')
    with open(folder / 'tb_mac_console.log', 'a', encoding='utf-8') as console:
        console.write('extra line\n')
    expect_verify_finds('e tb_mac 콘솔에 한 줄 추가', folder, 'tb_mac: tb_mac_console.log differs from the run')

    folder = copy_run_folder(run_folder, 'f_skip_in_pass')
    report = read_report(folder)
    report['results']['tb_spi']['status'] = 'SKIP'
    save_report(folder, report)
    expect_verify_finds('f tb_spi 상태만 SKIP으로 변경', folder, '"tests" does not list exactly the passed tests')

    folder = copy_run_folder(run_folder, 'g_log_deleted')
    (folder / 'tb_core_elab.log').unlink()
    expect_verify_finds('g tb_core 엘라보레이션 로그 삭제', folder, 'tb_core: tb_core_elab.log missing')

    folder = copy_run_folder(run_folder, 'h_old_format')
    report = read_report(folder)
    del report['results']
    save_report(folder, report)
    expect_verify_finds('h 시험별 결과 없는 이전 형식', folder, 'has no per-test results')

    folder = copy_run_folder(run_folder, 'i_unregistered')
    report = read_report(folder)
    report['results']['tb_removed'] = report['results']['tb_mac']
    report['tests']['tb_removed'] = report['tests']['tb_mac']
    report['counts']['PASS'] = 14
    save_report(folder, report)
    expect_verify_finds('i 등록되지 않은 시험 결과 추가', folder,
                        'tb_removed: result for a test the runner no longer registers')

    folder = copy_run_folder(run_folder, 'j_partial_only')
    os.replace(folder / 'validation.json', folder / 'validation.json.partial')
    expect_verify_finds('j validation.json.partial만 있음', folder, 'cannot read')

    folder = copy_run_folder(run_folder, 'k_status_fail')
    report = read_report(folder)
    report['status'] = 'FAIL'
    save_report(folder, report)
    expect_verify_finds('k 실행 상태 FAIL', folder, 'run status is FAIL')

    folder = copy_run_folder(run_folder, 'l_partial_selection')
    report = read_report(folder)
    report['selection'] = 'partial'
    save_report(folder, report)
    expect_verify_finds('l selection partial', folder, 'not every registered test was selected')

    folder = copy_run_folder(run_folder, 'm_compile_log_changed')
    with open(folder / 'xvhdl.log', 'a', encoding='utf-8') as log:
        log.write('extra line\n')
    expect_verify_finds('m (새 검사) 컴파일 로그에 한 줄 추가', folder, 'setup: xvhdl.log differs from the run')

    folder = copy_run_folder(run_folder, 'n_counts')
    report = read_report(folder)
    report['counts']['PASS'] = 12
    save_report(folder, report)
    expect_verify_finds('n (새 검사) counts만 12로 변경', folder, 'counts does not match the per-test results')

    folder = copy_run_folder(run_folder, 'o_setup_status')
    report = read_report(folder)
    report['setup']['status'] = 'COMPILE_ERROR'
    save_report(folder, report)
    expect_verify_finds('o (새 검사) setup 상태만 COMPILE_ERROR', folder,
                        'setup status is COMPILE_ERROR but the run status is PASS')

    folder = copy_run_folder(run_folder, 'p_empty_problems')
    report = read_report(folder)
    report['status'] = 'INCOMPLETE'
    report['problems'] = []
    save_report(folder, report)
    expect_verify_finds('p (새 검사) 실패 상태인데 problems 비어 있음', folder, 'run did not pass but problems is empty')

    folder = copy_run_folder(run_folder, 'q_run_folder')
    report = read_report(folder)
    report['run_folder'] = 'somewhere/else'
    save_report(folder, report)
    expect('q run_folder 값 변경 (verify가 보지 않는 항목)', sim_runner.verify(folder / 'validation.json'), [])

    verify_exit, verify_line = run_verify_command(source_hash_folder / 'validation.json')
    expect('verify 명령에 c 변조본', verify_exit, 1, verify_line)

    print('D2. 사본 트리 : mac_pe 누산 + 를 - 로', flush=True)
    tree = copy_tree('mac_pe_minus')
    replace_once(tree / 'fourier/vhdl/mac_pe_rtl.vhd', 'signed(acc) + resize(product, 32)',
                 'signed(acc) - resize(product, 32)')
    exit_code, report, report_path = run_validation(tree)
    failed = sorted(name for name, record in report['results'].items() if record['status'] != 'PASS')
    expect('종료 코드', exit_code, 1)
    expect('실행 상태', report['status'], 'FAIL')
    expect('시험별 상태 수', report['counts'], {'FAIL': 7, 'PASS': 6})
    expect('FAIL 시험 목록 (12-11 기록과 비교)', failed,
           ['tb_axi', 'tb_core', 'tb_core_equivalence', 'tb_fft_npu_native_vhdl', 'tb_fft_npu_vhdl', 'tb_mac',
            'tb_mac_pe_vhdl'])

    print('D3. 사본 트리 : data/w0.mem 삭제', flush=True)
    tree = copy_tree('no_w0_mem')
    (tree / 'data/w0.mem').unlink()
    exit_code, report, report_path = run_validation(tree)
    expect('종료 코드', exit_code, 1)
    expect('실행 상태', report['status'], 'SIM_ERROR')
    expect('시험별 상태 수', report['counts'], {'SKIP': 13})
    expect('problems에 w0.mem', any('w0.mem' in problem for problem in report['problems']), True)

    print('D4. 사본 트리 : mac_pe_rtl.vhd 구문 오류', flush=True)
    tree = copy_tree('mac_pe_syntax')
    replace_once(tree / 'fourier/vhdl/mac_pe_rtl.vhd', 'end process mac_accumulate_proc;',
                 'end process mac_accumulate_proc')
    exit_code, report, report_path = run_validation(tree)
    expect('종료 코드', exit_code, 1)
    expect('실행 상태', report['status'], 'COMPILE_ERROR')
    expect('시험별 상태 수', report['counts'], {'SKIP': 13})

    print('D5. 사본 트리 : tb_mac의 xsim 제한을 2초로, tb_mac만 실행', flush=True)
    tree = copy_tree('tb_mac_2s')
    replace_once(tree / 'tools/run_vhdl_validation.py',
                 "'tb_mac': Test('fourier/tb_vhdl/tb_mac.sv', 60, 60)",
                 "'tb_mac': Test('fourier/tb_vhdl/tb_mac.sv', 60, 2)")
    exit_code, report, report_path = run_validation(tree, ['--test', 'tb_mac'])
    expect('종료 코드', exit_code, 1)
    expect('tb_mac', report['results']['tb_mac']['status'], 'TIMEOUT')
    expect('실행 상태 (TIMEOUT이 SKIP보다 앞 순위)', report['status'], 'TIMEOUT')
    expect('남은 xsimk', xsimk_left(tree), [])


# ---------------------------------------------------------------------------
if __name__ == '__main__':
    if WORK == PROJECT or PROJECT in WORK.parents:
        raise SystemExit(f'작업 폴더는 저장소 밖이어야 한다: {WORK}')
    WORK.mkdir(parents=True, exist_ok=True)
    started = time.monotonic()
    if PART in ('all', 'A'):
        part_a()
    if PART in ('all', 'B'):
        part_b()
    if PART in ('all', 'C'):
        part_c()
    if PART in ('all', 'D'):
        part_d()
    print('=' * 70)
    print(f'OK {ok_count}, BAD {len(bad_list)}, {round(time.monotonic() - started)} s')
    for label in bad_list:
        print('  BAD ' + label)
    sys.exit(1 if bad_list else 0)

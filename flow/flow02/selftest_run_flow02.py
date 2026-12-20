#!/usr/bin/env python3
"""run_flow02.py 판정 자체 시험 : Vivado 보고서 모양의 가짜 입력을 판정 함수에 직접 넣는다.

실행 : python3 flow/flow02/selftest_run_flow02.py   (저장소 루트에서, 도구 없이 몇 초)

Vivado·xsim·Verilator·sby를 부르지 않는다. 가짜 보고서는 임시 폴더에 쓰고 끝나면 지운다.
사례마다 "준비 → 실행 → 기대값 비교"가 한 블록으로 읽히게 풀어 썼다. 기준 번호는 README.md 2절의 CDC 기준이다.
    A : CDC 규칙 표 (기준 2, 규칙 줄을 하나도 못 읽으면 ERROR)
    B : 버스 스큐 여유 (기준 3, NaN·inf는 문제)
    C : 실행 중에 바뀐 입력 파일 (시작과 끝의 해시 비교)
    D : 그레이 포인터 비트 (기준 6 ~ 8, 셀 수·버스 스큐 끝점 수·CDC-6이 덮는 비트)
run_flow02.py의 판정 함수나 보고서 읽는 방식을 고치면 이 시험을 다시 돌린다. 모두 맞으면 종료 코드 0이다.
"""
import sys
import tempfile
from pathlib import Path

# 이 파일은 run_flow02.py와 같은 폴더(<저장소>/flow/flow02/)에 있다
sys.path.insert(0, str(Path(__file__).resolve().parent))
import run_flow02  # noqa: E402

ok_count = 0
bad_list = []


# ---------------------------------------------------------------------------
# 확인 함수와 가짜 보고서
# ---------------------------------------------------------------------------
def expect(label, actual, expected):
    """actual이 expected와 같으면 OK, 다르면 BAD를 찍고 BAD 목록에 넣는다."""
    global ok_count
    if actual == expected:
        ok_count += 1
        print(f'OK   {label} : {actual!r}')
    else:
        bad_list.append(label)
        print(f'BAD  {label} : expected {expected!r}, got {actual!r}')


# route_cdc_summary.rpt : 두 방향 모두 Endpoints 4 = Safe 4
GOOD_CDC_SUMMARY = '''CDC Report

Severity  Source Clock  Destination Clock  CDC Type                 Exceptions               Endpoints  Safe  Unsafe  Unknown  No ASYNC_REG
--------  ------------  -----------------  -----------------------  -----------------------  ---------  ----  ------  -------  ------------
Warning   wr_clk        rd_clk             No Common Primary Clock  Max Delay Datapath Only          4     4       0        0             0
Warning   rd_clk        wr_clk             No Common Primary Clock  Max Delay Datapath Only          4     4       0        0             0
'''

# route_cdc.rpt : 규칙 표에 CDC-6 한 줄, 방향마다 그레이 포인터 4비트가 첫 단 4비트로
GOOD_CDC_DETAILS = '''CDC Report

ID     Severity  Count  Description
-----  --------  -----  ----------------------------------------------
CDC-6  Warning       2  Multi-bit synchronized with ASYNC_REG property

Source Clock: wr_clk
Destination Clock: rd_clk
CDC Type: No Common Primary Clock

Row  ID     Severity  Description                                     Depth  Exception                Source (From)           Destination (To)
---  -----  --------  ----------------------------------------------  -----  -----------------------  ----------------------  -------------------------------
  1  CDC-6  Warning   Multi-bit synchronized with ASYNC_REG property      2  Max Delay Datapath Only  wr_ptr_gray_reg[3:0]/C  rd_side_sync/first_reg[3:0]/D

Source Clock: rd_clk
Destination Clock: wr_clk
CDC Type: No Common Primary Clock

Row  ID     Severity  Description                                     Depth  Exception                Source (From)           Destination (To)
---  -----  --------  ----------------------------------------------  -----  -----------------------  ----------------------  -------------------------------
  1  CDC-6  Warning   Multi-bit synchronized with ASYNC_REG property      2  Max Delay Datapath Only  rd_ptr_gray_reg[3:0]/C  wr_side_sync/first_reg[3:0]/D
'''

# route_methodology.rpt : TIMING-9·10 없음
GOOD_METHODOLOGY = '''Report Methodology

+-----------+----------+-----------------------------+--------+
| Rule      | Severity | Description                 | Checks |
+-----------+----------+-----------------------------+--------+
| TIMING-18 | Warning  | Missing input or output delay | 1    |
+-----------+----------+-----------------------------+--------+
'''

# 콘솔 : run_fpga.tcl의 RESULT 줄
GOOD_OUTPUT = '''RESULT WNS_ns 1.000
RESULT ASYNC_REG_cells 16
RESULT gray_cells wr 4 rd 4
'''

# route_cdc.rpt : Vivado가 그레이 맨 위 비트를 이진 맨 위 비트와 합친 경우 (-keep_equivalent_registers 없이 합성,
# 2026-12-20 확인용 구현에서 나온 모양). 그레이 3비트만 CDC-6이고 맨 위 비트는 이진 레지스터에서 CDC-3으로 건넌다.
MERGED_CDC_DETAILS = '''CDC Report

ID     Severity  Count  Description
-----  --------  -----  ----------------------------------------------
CDC-3  Info          2  1-bit synchronized with ASYNC_REG property
CDC-6  Warning       2  Multi-bit synchronized with ASYNC_REG property

Source Clock: wr_clk
Destination Clock: rd_clk
CDC Type: No Common Primary Clock

Row  ID     Severity  Description                                     Depth  Exception                Source (From)           Destination (To)
---  -----  --------  ----------------------------------------------  -----  -----------------------  ----------------------  -------------------------------
  1  CDC-6  Warning   Multi-bit synchronized with ASYNC_REG property      2  Max Delay Datapath Only  wr_ptr_gray_reg[2:0]/C  rd_side_sync/first_reg[2:0]/D
  2  CDC-3  Info      1-bit synchronized with ASYNC_REG property          2  Max Delay Datapath Only  wr_ptr_binary_reg[3]/C  rd_side_sync/first_reg[3]/D

Source Clock: rd_clk
Destination Clock: wr_clk
CDC Type: No Common Primary Clock

Row  ID     Severity  Description                                     Depth  Exception                Source (From)           Destination (To)
---  -----  --------  ----------------------------------------------  -----  -----------------------  ----------------------  -------------------------------
  1  CDC-6  Warning   Multi-bit synchronized with ASYNC_REG property      2  Max Delay Datapath Only  rd_ptr_gray_reg[2:0]/C  wr_side_sync/first_reg[2:0]/D
  2  CDC-3  Info      1-bit synchronized with ASYNC_REG property          2  Max Delay Datapath Only  rd_ptr_binary_reg[3]/C  wr_side_sync/first_reg[3]/D
'''


def bus_skew_report(slack_1, slack_2, endpoints_1=4, endpoints_2=4):
    """route_bus_skew.rpt 모양의 글. 두 제약의 Slack(ns) 칸에 넣을 글과 제약마다 Endpoints 수를 받는다."""
    return f'''Bus Skew Report

1. Bus Skew Report Summary
--------------------------

Id  Position  From                            To                              Corner  Requirement(ns)  Actual(ns)  Slack(ns)
--  --------  ------------------------------  ------------------------------  ------  ---------------  ----------  ---------
1   5         [get_cells wr_ptr_gray_reg*]    [all_registers -clock rd_clk]   Slow              8.000       0.700  {slack_1}
2   6         [get_cells rd_ptr_gray_reg*]    [all_registers -clock wr_clk]   Slow              8.000       0.700  {slack_2}


2. Bus Skew Report Per Constraint
---------------------------------

Id: 1
set_bus_skew -from [get_cells wr_ptr_gray_reg*] -to [all_registers -clock rd_clk] 8.000
Requirement: 8.000ns
Endpoints: {endpoints_1}

Id: 2
set_bus_skew -from [get_cells rd_ptr_gray_reg*] -to [all_registers -clock wr_clk] 8.000
Requirement: 8.000ns
Endpoints: {endpoints_2}
'''


def write_reports(folder, cdc_summary, cdc_details, bus_skew, methodology):
    """가짜 보고서 네 개를 folder에 쓴다 (run_fpga.tcl의 출력 폴더와 같은 이름)."""
    folder.mkdir(parents=True)
    (folder / 'route_cdc_summary.rpt').write_text(cdc_summary, encoding='utf-8')
    (folder / 'route_cdc.rpt').write_text(cdc_details, encoding='utf-8')
    (folder / 'route_bus_skew.rpt').write_text(bus_skew, encoding='utf-8')
    (folder / 'route_methodology.rpt').write_text(methodology, encoding='utf-8')


# ---------------------------------------------------------------------------
# A : CDC 규칙 표 (기준 2)
# ---------------------------------------------------------------------------
def part_a(work):
    print('--- A : CDC rule table (criterion 2)')

    # A1 : 정상 보고서 → 판정에 쓸 수 있고 문제 없음
    out = work / 'a1'
    write_reports(out, GOOD_CDC_SUMMARY, GOOD_CDC_DETAILS, bus_skew_report('7.300', '7.300'), GOOD_METHODOLOGY)
    expect('A1 normal, report error', run_flow02.async_fifo_report_error(out), '')
    expect('A1 normal, problems', run_flow02.async_fifo_problems(out, GOOD_OUTPUT), [])

    # A2 : 규칙 표가 없는 보고서 (형식이 바뀐 경우). 전에는 규칙 검사가 아무것도 보지 않고 통과했다
    out = work / 'a2'
    write_reports(out, GOOD_CDC_SUMMARY, 'CDC Report\n\nNo CDC paths found.\n',
                  bus_skew_report('7.300', '7.300'), GOOD_METHODOLOGY)
    result = run_flow02.async_fifo_report_error(out)
    expect('A2 no rule line, report error', result.startswith('route_cdc.rpt : no rule line'), True)

    # A3 : 규칙 ID가 줄 머리가 아닌 곳에만 있음 (표 앞에 공백이 붙은 형식)
    out = work / 'a3'
    write_reports(out, GOOD_CDC_SUMMARY, 'CDC Report\n\n  CDC-6  Warning  2  Multi-bit synchronized\n',
                  bus_skew_report('7.300', '7.300'), GOOD_METHODOLOGY)
    result = run_flow02.async_fifo_report_error(out)
    expect('A3 indented rule line, report error', result.startswith('route_cdc.rpt : no rule line'), True)

    # A4 : 허용하지 않는 규칙 CDC-1 (동기화기 없음)
    out = work / 'a4'
    details = GOOD_CDC_DETAILS.replace(
        'CDC-6  Warning       2  Multi-bit synchronized with ASYNC_REG property\n',
        'CDC-6  Warning       2  Multi-bit synchronized with ASYNC_REG property\n'
        'CDC-1  Critical      4  1-bit unknown CDC circuitry\n')
    write_reports(out, GOOD_CDC_SUMMARY, details, bus_skew_report('7.300', '7.300'), GOOD_METHODOLOGY)
    expect('A4 rule CDC-1, report error', run_flow02.async_fifo_report_error(out), '')
    problems = run_flow02.async_fifo_problems(out, GOOD_OUTPUT)
    expect('A4 rule CDC-1, problem', any('rule CDC-1' in problem for problem in problems), True)

    # A5 : 보고서 파일 하나가 없음
    out = work / 'a5'
    write_reports(out, GOOD_CDC_SUMMARY, GOOD_CDC_DETAILS, bus_skew_report('7.300', '7.300'), GOOD_METHODOLOGY)
    (out / 'route_bus_skew.rpt').unlink()
    result = run_flow02.async_fifo_report_error(out)
    expect('A5 report missing', result.startswith('report missing:'), True)


# ---------------------------------------------------------------------------
# B : 버스 스큐 여유 (기준 3)
# ---------------------------------------------------------------------------
def part_b(work):
    print('--- B : bus skew slack (criterion 3)')

    # B1 : 슬랙 nan (float()가 읽고 nan < 0은 거짓이라 전에는 통과했다)
    out = work / 'b1'
    write_reports(out, GOOD_CDC_SUMMARY, GOOD_CDC_DETAILS, bus_skew_report('nan', '7.300'), GOOD_METHODOLOGY)
    problems = run_flow02.async_fifo_problems(out, GOOD_OUTPUT)
    expect('B1 slack nan, problem', any('is not a finite number' in problem for problem in problems), True)

    # B2 : 슬랙 inf
    out = work / 'b2'
    write_reports(out, GOOD_CDC_SUMMARY, GOOD_CDC_DETAILS, bus_skew_report('7.300', 'inf'), GOOD_METHODOLOGY)
    problems = run_flow02.async_fifo_problems(out, GOOD_OUTPUT)
    expect('B2 slack inf, problem', any('is not a finite number' in problem for problem in problems), True)

    # B3 : 슬랙 음수
    out = work / 'b3'
    write_reports(out, GOOD_CDC_SUMMARY, GOOD_CDC_DETAILS, bus_skew_report('-0.100', '7.300'), GOOD_METHODOLOGY)
    problems = run_flow02.async_fifo_problems(out, GOOD_OUTPUT)
    expect('B3 slack negative, problem', any('< 0' in problem for problem in problems), True)

    # B4 : 슬랙이 숫자가 아님
    out = work / 'b4'
    write_reports(out, GOOD_CDC_SUMMARY, GOOD_CDC_DETAILS, bus_skew_report('7.300', 'n/a'), GOOD_METHODOLOGY)
    problems = run_flow02.async_fifo_problems(out, GOOD_OUTPUT)
    expect('B4 slack not a number, problem', any('is not a number' in problem for problem in problems), True)


# ---------------------------------------------------------------------------
# C : 실행 중에 바뀐 입력 파일
# ---------------------------------------------------------------------------
def part_c():
    print('--- C : sources changed during the run')

    # C1 : 바뀐 파일 없음
    before = {'tb/tb_async_fifo.sv': 'aaa', 'rtl/common/async_fifo.sv': 'bbb'}
    after = {'tb/tb_async_fifo.sv': 'aaa', 'rtl/common/async_fifo.sv': 'bbb'}
    expect('C1 nothing changed', run_flow02.changed_sources(before, after), [])

    # C2 : RTL 하나가 실행 중에 바뀜
    before = {'tb/tb_async_fifo.sv': 'aaa', 'rtl/common/async_fifo.sv': 'bbb'}
    after = {'tb/tb_async_fifo.sv': 'aaa', 'rtl/common/async_fifo.sv': 'ccc'}
    expect('C2 one source changed', run_flow02.changed_sources(before, after), ['rtl/common/async_fifo.sv'])

    # C3 : 시작할 때 없던 파일이 실행 중에 생김 (None → 해시)
    before = {'rtl/core/mac_pipe.sv': None}
    after = {'rtl/core/mac_pipe.sv': 'ddd'}
    expect('C3 file appeared', run_flow02.changed_sources(before, after), ['rtl/core/mac_pipe.sv'])

    # C4 : 바뀐 파일이 있으면 PASS·FAIL 작업 모두 ERROR, 사유에 원래 상태가 남음
    jobs = {'tb_xsim_async_fifo_10_13': dict(status='PASS', reason='xsim PASS : TEST PASS tb_async_fifo'),
            'lint_async_fifo': dict(status='FAIL', reason='verilator : 1 %Warning line(s)')}
    run_flow02.mark_sources_changed(jobs, ['rtl/common/async_fifo.sv'])
    expect('C4 PASS job, status', jobs['tb_xsim_async_fifo_10_13']['status'], 'ERROR')
    expect('C4 PASS job, reason',
           jobs['tb_xsim_async_fifo_10_13']['reason'],
           'sources changed during the run (rtl/common/async_fifo.sv); was PASS : xsim PASS : TEST PASS tb_async_fifo')
    expect('C4 FAIL job, status', jobs['lint_async_fifo']['status'], 'ERROR')


# ---------------------------------------------------------------------------
# D : 그레이 포인터 비트 (기준 6 ~ 8)
# ---------------------------------------------------------------------------
def part_d(work):
    print('--- D : gray pointer bits (criteria 6 to 8)')

    # D1 : 맨 위 비트가 이진 레지스터와 합쳐짐. 기준 1 ~ 5는 모두 통과하던 모양이다
    out = work / 'd1'
    details = MERGED_CDC_DETAILS
    write_reports(out, GOOD_CDC_SUMMARY, details, bus_skew_report('7.300', '7.300', 3, 3), GOOD_METHODOLOGY)
    output = GOOD_OUTPUT.replace('RESULT gray_cells wr 4 rd 4', 'RESULT gray_cells wr 3 rd 3')
    problems = run_flow02.async_fifo_problems(out, output)
    expect('D1 merged, gray_cells wr', 'vivado.log : RESULT gray_cells wr 3, expected 4' in problems, True)
    expect('D1 merged, gray_cells rd', 'vivado.log : RESULT gray_cells rd 3, expected 4' in problems, True)
    expect('D1 merged, bus skew wr Endpoints',
           'route_bus_skew.rpt : wr_ptr_gray_reg* constraint Endpoints 3, expected 4' in problems, True)
    expect('D1 merged, bus skew rd Endpoints',
           'route_bus_skew.rpt : rd_ptr_gray_reg* constraint Endpoints 3, expected 4' in problems, True)
    expect('D1 merged, CDC-6 wr bits',
           'route_cdc.rpt wr_clk -> rd_clk : CDC-6 rows cover wr_ptr_gray_reg bits [0, 1, 2], expected [0, 1, 2, 3]'
           in problems, True)
    expect('D1 merged, CDC-6 rd bits',
           'route_cdc.rpt rd_clk -> wr_clk : CDC-6 rows cover rd_ptr_gray_reg bits [0, 1, 2], expected [0, 1, 2, 3]'
           in problems, True)
    expect('D1 merged, problem count', len(problems), 6)

    # D2 : 쓰기 쪽 그레이 맨 위 비트를 같은 값의 다른 레지스터가 보냄 (셀 수와 끝점 수는 4로 둔 경우)
    out = work / 'd2'
    details = GOOD_CDC_DETAILS.replace(
        '  1  CDC-6  Warning   Multi-bit synchronized with ASYNC_REG property      2  Max Delay Datapath Only  '
        'wr_ptr_gray_reg[3:0]/C  rd_side_sync/first_reg[3:0]/D\n',
        '  1  CDC-6  Warning   Multi-bit synchronized with ASYNC_REG property      2  Max Delay Datapath Only  '
        'wr_ptr_gray_reg[2:0]/C  rd_side_sync/first_reg[2:0]/D\n'
        '  2  CDC-3  Info      1-bit synchronized with ASYNC_REG property          2  Max Delay Datapath Only  '
        'wr_top_copy_reg/C       rd_side_sync/first_reg[3]/D\n')
    write_reports(out, GOOD_CDC_SUMMARY, details, bus_skew_report('7.300', '7.300'), GOOD_METHODOLOGY)
    problems = run_flow02.async_fifo_problems(out, GOOD_OUTPUT)
    expect('D2 copy register, problems',
           problems,
           ['route_cdc.rpt wr_clk -> rd_clk : CDC-6 rows cover wr_ptr_gray_reg bits [0, 1, 2], expected [0, 1, 2, 3]'])

    # D3 : 보내는 비트와 받는 비트의 범위가 다름 (하나씩 짝이 아님)
    out = work / 'd3'
    details = GOOD_CDC_DETAILS.replace('rd_side_sync/first_reg[3:0]/D', 'rd_side_sync/first_reg[4:1]/D')
    write_reports(out, GOOD_CDC_SUMMARY, details, bus_skew_report('7.300', '7.300'), GOOD_METHODOLOGY)
    problems = run_flow02.async_fifo_problems(out, GOOD_OUTPUT)
    expect('D3 bits not paired, problem', any('do not pair bit to bit' in problem for problem in problems), True)

    # D4 : CDC-6을 그레이가 아닌 레지스터가 보냄
    out = work / 'd4'
    details = GOOD_CDC_DETAILS.replace('rd_ptr_gray_reg[3:0]/C', 'rd_ptr_binary_reg[3:0]/C')
    write_reports(out, GOOD_CDC_SUMMARY, details, bus_skew_report('7.300', '7.300'), GOOD_METHODOLOGY)
    problems = run_flow02.async_fifo_problems(out, GOOD_OUTPUT)
    expect('D4 source not gray, problem', any('is not rd_ptr_gray_reg' in problem for problem in problems), True)

    # D5 : 콘솔에 gray_cells 줄이 없음 (run_fpga.tcl이 옛 판)
    out = work / 'd5'
    write_reports(out, GOOD_CDC_SUMMARY, GOOD_CDC_DETAILS, bus_skew_report('7.300', '7.300'), GOOD_METHODOLOGY)
    output = GOOD_OUTPUT.replace('RESULT gray_cells wr 4 rd 4\n', '')
    problems = run_flow02.async_fifo_problems(out, output)
    expect('D5 no gray_cells line, problems', problems, ['vivado.log : no "RESULT gray_cells wr <n> rd <n>" line'])

    # D6 : CDC-6 행이 비트마다 따로 나옴 (같은 비트끼리 짝이면 문제 없음)
    out = work / 'd6'
    details = GOOD_CDC_DETAILS.replace(
        '  1  CDC-6  Warning   Multi-bit synchronized with ASYNC_REG property      2  Max Delay Datapath Only  '
        'wr_ptr_gray_reg[3:0]/C  rd_side_sync/first_reg[3:0]/D\n',
        '  1  CDC-6  Warning   Multi-bit synchronized with ASYNC_REG property      2  Max Delay Datapath Only  '
        'wr_ptr_gray_reg[3]/C  rd_side_sync/first_reg[3]/D\n'
        '  2  CDC-6  Warning   Multi-bit synchronized with ASYNC_REG property      2  Max Delay Datapath Only  '
        'wr_ptr_gray_reg[2]/C  rd_side_sync/first_reg[2]/D\n'
        '  3  CDC-6  Warning   Multi-bit synchronized with ASYNC_REG property      2  Max Delay Datapath Only  '
        'wr_ptr_gray_reg[1:0]/C  rd_side_sync/first_reg[1:0]/D\n')
    write_reports(out, GOOD_CDC_SUMMARY, details, bus_skew_report('7.300', '7.300'), GOOD_METHODOLOGY)
    expect('D6 CDC-6 rows per bit, problems', run_flow02.async_fifo_problems(out, GOOD_OUTPUT), [])


# ---------------------------------------------------------------------------
def main():
    with tempfile.TemporaryDirectory(prefix='selftest_run_flow02_') as temporary:
        work = Path(temporary)
        part_a(work)
        part_b(work)
        part_c()
        part_d(work)
    print()
    print(f'{ok_count} OK, {len(bad_list)} BAD')
    if bad_list:
        print('BAD : ' + ', '.join(bad_list))
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())

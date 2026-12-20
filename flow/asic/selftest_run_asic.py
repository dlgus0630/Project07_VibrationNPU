#!/usr/bin/env python3
"""run_asic.py 판정 자체 시험 : STA 점검 출력·지표 JSON·DRC 보고서 모양의 가짜 입력을 판정 함수에 직접 넣는다.

실행 : python3 flow/asic/selftest_run_asic.py   (저장소 루트에서, 도구 없이 몇 초)

ORFS·OpenROAD를 부르지 않는다. 가짜 보고서는 임시 폴더에 쓰고 끝나면 지운다.
사례마다 "준비 → 실행 → 기대값 비교"가 한 블록으로 읽히게 풀어 썼다. 기준 번호는 README.md 7.4절이다.
    A : 같은 클럭 hold (기준 7)
    B : 두 클럭 사이 여유와 같은 RESULT 줄 (기준 6)
    C : 동기화기 첫 단 → 둘째 단 hold (기준 8)
    D : 줄 앞 공백 (기준 4 상세 배선 DRC, 기준 5 check_setup)
    E : 상태 묶기 (ERROR가 FAIL보다 앞선다)
    F : 실행 중에 바뀐 입력 파일 (시작과 끝의 해시 비교)
run_asic.py의 판정 함수나 STA 점검 줄 모양을 고치면 이 시험을 다시 돌린다. 모두 맞으면 종료 코드 0이다.
"""
import json
import sys
import tempfile
from pathlib import Path

# 이 파일은 run_asic.py와 같은 폴더(<저장소>/flow/asic/)에 있다
sys.path.insert(0, str(Path(__file__).resolve().parent))
import run_asic  # noqa: E402

ok_count = 0
bad_list = []


# ---------------------------------------------------------------------------
# 확인 함수와 가짜 입력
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


def mac_output(hold_lines):
    """mac_pipe STA 점검 출력 모양의 글. hold_lines는 same_clock_hold 구역 안에 넣을 줄 목록이다."""
    lines = ['RESULT check_setup begin',
             'RESULT check_setup end',
             'RESULT same_clock_hold begin']
    lines += hold_lines
    lines += ['RESULT same_clock_hold end',
              'RESULT end']
    return '\n'.join(lines) + '\n'


def fifo_output(cross_lines, sync_lines):
    """async_fifo STA 점검 출력 모양의 글. 같은 클럭 hold 줄은 두 클럭 모두 통과하는 값으로 둔다."""
    lines = ['RESULT check_setup begin',
             'RESULT check_setup end',
             'RESULT same_clock_hold begin',
             'RESULT same_clock_hold wr_clk clock_found 1 endpoints 20 violating_endpoints 0 worst_slack_ns 0.4',
             'RESULT same_clock_hold rd_clk clock_found 1 endpoints 10 violating_endpoints 0 worst_slack_ns 0.4',
             'RESULT same_clock_hold end']
    lines += cross_lines
    lines += ['RESULT sync_hold begin']
    lines += sync_lines
    lines += ['RESULT sync_hold end',
              'RESULT end']
    return '\n'.join(lines) + '\n'


def fake_mac_job(folder):
    """가짜 실행 폴더(mac_pipe, MUL_STAGES 1)와 ORFS의 logs·reports 폴더를 만든다."""
    job = run_asic.mac_pipe_job(folder, 1)
    job.folders.logs.mkdir(parents=True)
    job.folders.reports.mkdir(parents=True)
    return job


GOOD_MAC_HOLD = 'RESULT same_clock_hold clk clock_found 1 endpoints 20 violating_endpoints 0 worst_slack_ns 0.3'
GOOD_W2R_MAX = ('RESULT cross_max wr_clk rd_clk register_endpoints 4 port_endpoints 8 other_endpoints 0 '
                'worst_slack_ns 6.0')
GOOD_R2W_MAX = ('RESULT cross_max rd_clk wr_clk register_endpoints 4 port_endpoints 0 other_endpoints 0 '
                'worst_slack_ns 7.0')
GOOD_W2R_MIN = 'RESULT cross_min wr_clk rd_clk hold_endpoints 0'
GOOD_R2W_MIN = 'RESULT cross_min rd_clk wr_clk hold_endpoints 0'
GOOD_WR_SYNC = 'RESULT sync_hold wr_clk clock_found 1 paths 4 violating_paths 0 worst_slack_ns 0.4'
GOOD_RD_SYNC = 'RESULT sync_hold rd_clk clock_found 1 paths 4 violating_paths 0 worst_slack_ns 0.4'


# ---------------------------------------------------------------------------
# A : 같은 클럭 hold (기준 7)
# ---------------------------------------------------------------------------
def part_a(work):
    print('--- A : same-clock hold (criterion 7)')

    # A1 : 최악 여유가 음수
    output = mac_output(['RESULT same_clock_hold clk clock_found 1 endpoints 20 violating_endpoints 2 '
                         'worst_slack_ns -0.012'])
    result = run_asic.check_same_clock_hold(output, {}, 'clk')
    expect('A1 hold negative', result['status'], 'FAIL')

    # A2 : 최악 여유가 정확히 0 (음의 허용 오차는 없고, 0은 위반이 아니다)
    output = mac_output(['RESULT same_clock_hold clk clock_found 1 endpoints 20 violating_endpoints 0 '
                         'worst_slack_ns 0'])
    result = run_asic.check_same_clock_hold(output, {}, 'clk')
    expect('A2 hold exactly 0', result['status'], 'PASS')

    # A3 : 같은 클럭 레지스터 사이 min 경로가 0개
    output = mac_output(['RESULT same_clock_hold clk clock_found 1 endpoints 0 violating_endpoints 0 '
                         'worst_slack_ns none'])
    result = run_asic.check_same_clock_hold(output, {}, 'clk')
    expect('A3 no register path', result['status'], 'ERROR')

    # A4 : 경로 0개이고 지표 JSON은 위반 0건과 1e+39 (지표만 보면 통과로 보이는 경우)
    output = mac_output(['RESULT same_clock_hold clk clock_found 1 endpoints 0 violating_endpoints 0 '
                         'worst_slack_ns none'])
    metrics = {'finish__timing__hold__ws': 1e+39, 'finish__timing__hold__tns': 0,
               'finish__timing__drv__hold_violation_count': 0}
    result = run_asic.check_same_clock_hold(output, metrics, 'clk')
    expect('A4 no path, metric 1e+39', result['status'], 'ERROR')

    # A5 : STA 점검 줄의 여유가 1e+39 (값 없음 표시)
    output = mac_output(['RESULT same_clock_hold clk clock_found 1 endpoints 20 violating_endpoints 0 '
                         'worst_slack_ns 1e+39'])
    result = run_asic.check_same_clock_hold(output, {}, 'clk')
    expect('A5 slack 1e+39', result['status'], 'ERROR')

    # A6 : 여유 NaN (PASS가 아니어야 한다)
    output = mac_output(['RESULT same_clock_hold clk clock_found 1 endpoints 20 violating_endpoints 0 '
                         'worst_slack_ns NaN'])
    result = run_asic.check_same_clock_hold(output, {}, 'clk')
    expect('A6 slack NaN', result['status'], 'ERROR')

    # A7 : 여유 INF
    output = mac_output(['RESULT same_clock_hold clk clock_found 1 endpoints 20 violating_endpoints 0 '
                         'worst_slack_ns INF'])
    result = run_asic.check_same_clock_hold(output, {}, 'clk')
    expect('A7 slack INF', result['status'], 'ERROR')

    # A8 : 여유 unconstrained. 사유에 읽지 못한 글이 들어간다
    output = mac_output(['RESULT same_clock_hold clk clock_found 1 endpoints 20 violating_endpoints 0 '
                         'worst_slack_ns unconstrained'])
    result = run_asic.check_same_clock_hold(output, {}, 'clk')
    expect('A8 slack unconstrained', result['status'], 'ERROR')
    expect('A8 reason names the token', '"unconstrained"' in result['detail'], True)

    # A9 : 클럭이 없음
    output = mac_output(['RESULT same_clock_hold clk clock_found 0 endpoints 0 violating_endpoints 0 '
                         'worst_slack_ns none'])
    result = run_asic.check_same_clock_hold(output, {}, 'clk')
    expect('A9 clock not found', result['status'], 'ERROR')

    # A10 : 같은 클럭 hold 줄이 두 번 (값이 같아도)
    output = mac_output([GOOD_MAC_HOLD, GOOD_MAC_HOLD])
    result = run_asic.check_same_clock_hold(output, {}, 'clk')
    expect('A10 same RESULT line twice', result['status'], 'ERROR')

    # A11 : 전역 지표만 음수이고 내부는 통과 → PASS, 사유에 전역 지표가 음수라고 적힌다
    output = mac_output([GOOD_MAC_HOLD])
    metrics = {'finish__timing__hold__ws': -0.2}
    result = run_asic.check_same_clock_hold(output, metrics, 'clk')
    expect('A11 global metric negative, internal pass', result['status'], 'PASS')
    expect('A11 reason mentions global metric', 'finish__timing__hold__ws' in result['detail'], True)

    # A12 : 지표 JSON 파일에 hold 키가 없음 → 판정은 내부 경로로, 기록은 None
    job = fake_mac_job(work / 'a12')
    (job.folders.logs / '6_report.json').write_text(json.dumps({'finish__timing__setup__ws': 1.0}),
                                                     encoding='utf-8')
    result = run_asic.check_same_clock_hold(mac_output([GOOD_MAC_HOLD]), run_asic.report_metrics(job), 'clk')
    expect('A12 no hold key, criterion', result['status'], 'PASS')
    values = run_asic.read_measurements(job, mac_output([GOOD_MAC_HOLD]))
    expect('A12 no hold key, record', values['global_hold_ws_ns'], None)


# ---------------------------------------------------------------------------
# B : 두 클럭 사이 여유와 같은 RESULT 줄 (기준 6)
# ---------------------------------------------------------------------------
def part_b():
    print('--- B : cross-clock slack and repeated RESULT lines (criterion 6)')

    # B1 : 정상
    output = fifo_output([GOOD_W2R_MAX, GOOD_R2W_MAX, GOOD_W2R_MIN, GOOD_R2W_MIN], [GOOD_WR_SYNC, GOOD_RD_SYNC])
    result = run_asic.check_cross_clock_max(output, 'wr_clk', 'rd_clk')
    expect('B1 normal', result['status'], 'PASS')

    # B2 : 슬랙 NaN (PASS가 아니어야 한다. 전에는 음수 비교가 참이 되지 않아 PASS였다)
    output = fifo_output(['RESULT cross_max wr_clk rd_clk register_endpoints 4 port_endpoints 8 other_endpoints 0 '
                          'worst_slack_ns NaN', GOOD_R2W_MAX, GOOD_W2R_MIN, GOOD_R2W_MIN],
                         [GOOD_WR_SYNC, GOOD_RD_SYNC])
    result = run_asic.check_cross_clock_max(output, 'wr_clk', 'rd_clk')
    expect('B2 slack NaN', result['status'], 'ERROR')
    expect('B2 reason names direction and token',
           'wr_clk -> rd_clk' in result['detail'] and '"NaN"' in result['detail'], True)

    # B3 : 슬랙 INF
    output = fifo_output([GOOD_W2R_MAX,
                          'RESULT cross_max rd_clk wr_clk register_endpoints 4 port_endpoints 0 other_endpoints 0 '
                          'worst_slack_ns INF', GOOD_W2R_MIN, GOOD_R2W_MIN],
                         [GOOD_WR_SYNC, GOOD_RD_SYNC])
    result = run_asic.check_cross_clock_max(output, 'rd_clk', 'wr_clk')
    expect('B3 slack INF', result['status'], 'ERROR')

    # B4 : 슬랙 none (경로 없음. 전에는 여유 검사를 건너뛰었다)
    output = fifo_output([GOOD_W2R_MAX,
                          'RESULT cross_max rd_clk wr_clk register_endpoints 0 port_endpoints 0 other_endpoints 0 '
                          'worst_slack_ns none', GOOD_W2R_MIN, GOOD_R2W_MIN],
                         [GOOD_WR_SYNC, GOOD_RD_SYNC])
    result = run_asic.check_cross_clock_max(output, 'rd_clk', 'wr_clk')
    expect('B4 slack none', result['status'], 'ERROR')

    # B5 : 슬랙 unconstrained (전에는 실행기가 float 변환 예외로 멈췄다)
    output = fifo_output(['RESULT cross_max wr_clk rd_clk register_endpoints 4 port_endpoints 8 other_endpoints 0 '
                          'worst_slack_ns unconstrained', GOOD_R2W_MAX, GOOD_W2R_MIN, GOOD_R2W_MIN],
                         [GOOD_WR_SYNC, GOOD_RD_SYNC])
    result = run_asic.check_cross_clock_max(output, 'wr_clk', 'rd_clk')
    expect('B5 slack unconstrained', result['status'], 'ERROR')

    # B6 : 슬랙 음수
    output = fifo_output(['RESULT cross_max wr_clk rd_clk register_endpoints 4 port_endpoints 8 other_endpoints 0 '
                          'worst_slack_ns -0.3', GOOD_R2W_MAX, GOOD_W2R_MIN, GOOD_R2W_MIN],
                         [GOOD_WR_SYNC, GOOD_RD_SYNC])
    result = run_asic.check_cross_clock_max(output, 'wr_clk', 'rd_clk')
    expect('B6 slack negative', result['status'], 'FAIL')

    # B7 : 같은 cross_max 줄이 두 번 (PASS가 아니어야 한다. 전에는 첫 줄만 썼다)
    output = fifo_output([GOOD_W2R_MAX, GOOD_W2R_MAX, GOOD_R2W_MAX, GOOD_W2R_MIN, GOOD_R2W_MIN],
                         [GOOD_WR_SYNC, GOOD_RD_SYNC])
    result = run_asic.check_cross_clock_max(output, 'wr_clk', 'rd_clk')
    expect('B7 same cross_max line twice', result['status'], 'ERROR')

    # B8 : 첫 줄은 통과, 둘째 줄은 음수 (첫 줄만 쓰면 PASS가 되던 경우)
    output = fifo_output([GOOD_W2R_MAX,
                          'RESULT cross_max wr_clk rd_clk register_endpoints 4 port_endpoints 8 other_endpoints 0 '
                          'worst_slack_ns -5.0', GOOD_R2W_MAX, GOOD_W2R_MIN, GOOD_R2W_MIN],
                         [GOOD_WR_SYNC, GOOD_RD_SYNC])
    result = run_asic.check_cross_clock_max(output, 'wr_clk', 'rd_clk')
    expect('B8 second cross_max line differs', result['status'], 'ERROR')

    # B9 : 같은 cross_min 줄이 두 번
    output = fifo_output([GOOD_W2R_MAX, GOOD_R2W_MAX, GOOD_W2R_MIN, GOOD_R2W_MIN, GOOD_R2W_MIN],
                         [GOOD_WR_SYNC, GOOD_RD_SYNC])
    result = run_asic.check_cross_clock_hold(output)
    expect('B9 same cross_min line twice', result['status'], 'ERROR')

    # B10 : 두 클럭 사이 hold 끝점이 남음 (set_false_path -hold가 걸리지 않음)
    output = fifo_output([GOOD_W2R_MAX, GOOD_R2W_MAX, 'RESULT cross_min wr_clk rd_clk hold_endpoints 4',
                          GOOD_R2W_MIN], [GOOD_WR_SYNC, GOOD_RD_SYNC])
    result = run_asic.check_cross_clock_hold(output)
    expect('B10 cross-clock hold endpoints left', result['status'], 'FAIL')


# ---------------------------------------------------------------------------
# C : 동기화기 첫 단 → 둘째 단 hold (기준 8)
# ---------------------------------------------------------------------------
def part_c():
    print('--- C : synchronizer first -> second stage hold (criterion 8)')

    # C1 : 정상
    output = fifo_output([GOOD_W2R_MAX, GOOD_R2W_MAX, GOOD_W2R_MIN, GOOD_R2W_MIN], [GOOD_WR_SYNC, GOOD_RD_SYNC])
    result = run_asic.check_synchronizer_hold(output, 'wr_clk')
    expect('C1 normal', result['status'], 'PASS')

    # C2 : 동기화기 경로가 사라짐 (교차 hold 제약이 같은 클럭 경로까지 지운 경우)
    output = fifo_output([GOOD_W2R_MAX, GOOD_R2W_MAX, GOOD_W2R_MIN, GOOD_R2W_MIN],
                         ['RESULT sync_hold wr_clk clock_found 1 paths 0 violating_paths 0 worst_slack_ns none',
                          GOOD_RD_SYNC])
    result = run_asic.check_synchronizer_hold(output, 'wr_clk')
    expect('C2 synchronizer path gone', result['status'], 'FAIL')

    # C3 : 동기화기 경로 hold 음수
    output = fifo_output([GOOD_W2R_MAX, GOOD_R2W_MAX, GOOD_W2R_MIN, GOOD_R2W_MIN],
                         [GOOD_WR_SYNC,
                          'RESULT sync_hold rd_clk clock_found 1 paths 4 violating_paths 1 worst_slack_ns -0.01'])
    result = run_asic.check_synchronizer_hold(output, 'rd_clk')
    expect('C3 synchronizer hold negative', result['status'], 'FAIL')

    # C4 : 같은 sync_hold 줄이 두 번
    output = fifo_output([GOOD_W2R_MAX, GOOD_R2W_MAX, GOOD_W2R_MIN, GOOD_R2W_MIN],
                         [GOOD_WR_SYNC, GOOD_RD_SYNC, GOOD_WR_SYNC])
    result = run_asic.check_synchronizer_hold(output, 'wr_clk')
    expect('C4 same sync_hold line twice', result['status'], 'ERROR')

    # C5 : 동기화기 여유 NaN
    output = fifo_output([GOOD_W2R_MAX, GOOD_R2W_MAX, GOOD_W2R_MIN, GOOD_R2W_MIN],
                         ['RESULT sync_hold wr_clk clock_found 1 paths 4 violating_paths 0 worst_slack_ns NaN',
                          GOOD_RD_SYNC])
    result = run_asic.check_synchronizer_hold(output, 'wr_clk')
    expect('C5 synchronizer slack NaN', result['status'], 'ERROR')


# ---------------------------------------------------------------------------
# D : 줄 앞 공백 (기준 4 상세 배선 DRC, 기준 5 check_setup)
# ---------------------------------------------------------------------------
def part_d(work):
    print('--- D : leading spaces (criteria 4 and 5)')

    # D1 : 상세 배선 DRC 보고서, 열 0의 violation type 한 줄 (지금 OpenROAD 판의 모양)
    job = fake_mac_job(work / 'd1')
    (job.folders.reports / '5_route_drc.rpt').write_text('violation type: Short\n'
                                                          '\tsrcs: net1 net2\n'
                                                          '\tbbox = ( 1.0, 2.0 ) - ( 1.1, 2.1 ) on Layer met1\n',
                                                          encoding='utf-8')
    expect('D1 DRC count, column 0', run_asic.route_drc_count(job), 1)

    # D2 : 앞에 빈칸 두 개가 있는 줄과 탭이 있는 줄 (ORFS util/viewDrc.py의 " *violation type:" 모양)
    job = fake_mac_job(work / 'd2')
    (job.folders.reports / '5_route_drc.rpt').write_text('  violation type: Short\n'
                                                          '    srcs: net1 net2\n'
                                                          '\tviolation type: Metal Spacing\n'
                                                          '    srcs: net3 net4\n', encoding='utf-8')
    expect('D2 DRC count, leading space', run_asic.route_drc_count(job), 2)
    expect('D2 DRC criterion', run_asic.check_route_drc(job)['status'], 'FAIL')

    # D3 : 빈 보고서
    job = fake_mac_job(work / 'd3')
    (job.folders.reports / '5_route_drc.rpt').write_text('', encoding='utf-8')
    expect('D3 DRC count, empty report', run_asic.route_drc_count(job), 0)
    expect('D3 DRC criterion', run_asic.check_route_drc(job)['status'], 'PASS')

    # D4 : check_setup 구역의 앞 공백이 있는 Warning (전에는 세지 않아 PASS였다)
    output = ('RESULT check_setup begin\n'
              '  Warning: There are 2 unconstrained endpoints.\n'
              '    acc_out[0]\n'
              '    acc_out[1]\n'
              'RESULT check_setup end\n')
    expect('D4 check_setup Warning with leading space', run_asic.check_setup_clean(output)['status'], 'FAIL')

    # D5 : check_setup 구역에 경고 없음 (핀 이름처럼 들여 쓴 줄만 있어도 경고가 아니다)
    output = ('RESULT check_setup begin\n'
              'RESULT check_setup end\n')
    expect('D5 check_setup empty', run_asic.check_setup_clean(output)['status'], 'PASS')


# ---------------------------------------------------------------------------
# E : 상태 묶기
# ---------------------------------------------------------------------------
def part_e():
    print('--- E : run status from criteria')

    # E1 : 모두 PASS
    criteria = [run_asic.criterion('a', 'PASS', 'x'), run_asic.criterion('b', 'PASS', 'y')]
    expect('E1 all PASS', run_asic.judge_criteria(criteria)[0], 'PASS')

    # E2 : FAIL 하나
    criteria = [run_asic.criterion('a', 'PASS', 'x'), run_asic.criterion('b', 'FAIL', 'y')]
    expect('E2 one FAIL', run_asic.judge_criteria(criteria)[0], 'FAIL')

    # E3 : FAIL과 ERROR가 함께 → ERROR, 사유에는 ERROR인 기준만
    criteria = [run_asic.criterion('a', 'FAIL', 'x'), run_asic.criterion('b', 'ERROR', 'y')]
    status, reason = run_asic.judge_criteria(criteria)
    expect('E3 FAIL and ERROR, status', status, 'ERROR')
    expect('E3 FAIL and ERROR, reason', reason, 'b : y')


# ---------------------------------------------------------------------------
# F : 실행 중에 바뀐 입력 파일 (시작과 끝의 해시 비교)
# ---------------------------------------------------------------------------
def part_f():
    print('--- F : sources changed during the run')

    # F1 : 바뀐 파일 없음
    before = {'rtl/core/mac_pipe.sv': 'aaa', 'constraints/asic/mac_pipe.sdc': 'bbb'}
    after = {'rtl/core/mac_pipe.sv': 'aaa', 'constraints/asic/mac_pipe.sdc': 'bbb'}
    expect('F1 nothing changed', run_asic.changed_sources(before, after), [])

    # F2 : RTL 하나가 실행 중에 바뀜
    before = {'rtl/core/mac_pipe.sv': 'aaa', 'constraints/asic/mac_pipe.sdc': 'bbb'}
    after = {'rtl/core/mac_pipe.sv': 'ccc', 'constraints/asic/mac_pipe.sdc': 'bbb'}
    expect('F2 one source changed', run_asic.changed_sources(before, after), ['rtl/core/mac_pipe.sv'])

    # F3 : 시작할 때 없던 파일이 실행 중에 생김 (None → 해시)
    before = {'rtl/common/sync_2ff.sv': None}
    after = {'rtl/common/sync_2ff.sv': 'ddd'}
    expect('F3 file appeared', run_asic.changed_sources(before, after), ['rtl/common/sync_2ff.sv'])


# ---------------------------------------------------------------------------
def main():
    with tempfile.TemporaryDirectory(prefix='selftest_run_asic_') as temporary:
        work = Path(temporary)
        part_a(work)
        part_b()
        part_c()
        part_d(work)
        part_e()
        part_f()
    print()
    print(f'{ok_count} OK, {len(bad_list)} BAD')
    if bad_list:
        print('BAD : ' + ', '.join(bad_list))
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())

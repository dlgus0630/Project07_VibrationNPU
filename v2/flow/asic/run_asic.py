#!/usr/bin/env python3
"""v2 0-2 ASIC 흐름 실행기 (ORFS + sky130hd, mac_pipe·async_fifo).

    python3 v2/flow/asic/run_asic.py --design mac_pipe --mul-stages 1|2|3
    python3 v2/flow/asic/run_asic.py --design async_fifo

저장소 루트에서 부른다. 실행마다 새 폴더 build/asic/run_*/ 를 만들고 ORFS의 WORK_HOME으로 쓴다 (build/는 Git 제외).
ORFS 작업 사본(<도구 폴더>/OpenROAD-flow-scripts)에는 아무것도 쓰지 않는다.
단계 : 흐름(make, 합성 → GDS) → DRC(make drc) → LVS(보정 CDL로 결합 CDL을 다시 만들고 보정 lylvs로 KLayout)
       → STA 점검(make run, 배선 뒤 설계를 읽어 check_setup, 두 클럭 사이 경로, 최소 주기).
설정, 기준, 결정의 까닭은 같은 폴더의 README.md 7절이다.

상태 (실행기가 정함) :
    PASS   기준을 모두 채움
    FAIL   끝까지 돌았지만 기준을 못 채움 (합성 경고, SDC 경고, DRC·LVS, 제약 없는 끝점, 두 클럭 사이 경로)
    ERROR  끝까지 돌지 못함 (소스 없음, make 실패, 시간 초과, 결과 파일 없음)
목표 클럭에서의 WNS·TNS, 면적, 전력, 최소 주기는 기록이고 기준이 아니다.

종료 코드 : PASS면 0, 아니면 1, 도구 실행 파일이 없으면 2.
"""
from pathlib import Path
from typing import NamedTuple
import argparse
import json
import re
import shutil
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / 'tools'))
import sim_runner  # noqa: E402  도구 실행(execute), 실행 폴더, sha256을 같이 쓴다

# 도구 위치 : 저장소 밖 ~/tools (설치 기록 ~/tools/INSTALLED.txt, README.md 2절). PATH에 없으므로 전체 경로로 부른다.
TOOLS = Path.home() / 'tools'
ORFS_FLOW = TOOLS / 'OpenROAD-flow-scripts/flow'
OPENROAD = TOOLS / 'openroad-26Q2-1164/bin/openroad'
OPENSTA = TOOLS / 'openroad-26Q2-1164/bin/sta'
YOSYS = TOOLS / 'oss-cad-suite-20261211/oss-cad-suite/bin/yosys'
SLANG_PLUGIN = TOOLS / 'oss-cad-suite-20261211/oss-cad-suite/share/yosys/plugins/slang.so'
KLAYOUT = TOOLS / 'klayout-0.30.7/bin/klayout'
# sky130hd LVS 보정 (README.md 5절) : ORFS 커밋 5eebdc0d의 두 파일
LVS_PATCH = TOOLS / 'orfs-local-patches/sky130hd-lvs-5eebdc0d'
LVS_CDL = LVS_PATCH / 'sky130hd.cdl'
LVS_RULES = LVS_PATCH / 'sky130hd.lylvs'

# 도구 한 번의 벽시계 제한 (초). 넘으면 sim_runner.execute가 프로세스 묶음을 끝내고 실행은 ERROR가 된다.
FLOW_S = 3600       # make (합성 → 배치 → CTS → 배선 → GDS)
DRC_S = 900         # make drc (KLayout DRC)
LVS_CDL_S = 600     # make <결합 CDL> (6_final.cdl을 만들고 보정 CDL과 잇는다)
LVS_S = 900         # klayout LVS
STA_S = 600         # make run (STA 점검 스크립트)

# 설계 설정과 작업자 RTL (아직 저장소에 없을 수 있다. 시작할 때 있는지 본다)
ASIC_DIR = ROOT / 'v2/flow/asic'
MAC_CONFIG = ASIC_DIR / 'mac_pipe/config.mk'
MAC_SDC = ASIC_DIR / 'mac_pipe/constraint.sdc'
FIFO_CONFIG = ASIC_DIR / 'async_fifo/config.mk'
FIFO_SDC = ASIC_DIR / 'async_fifo/constraint.sdc'
MAC_PIPE = ROOT / 'v2/rtl/core/mac_pipe.sv'
SYNC_2FF = ROOT / 'v2/rtl/common/sync_2ff.sv'
ASYNC_FIFO = ROOT / 'v2/rtl/common/async_fifo.sv'

# results.json의 sources 칸에 해시를 적는 입력 파일 (없으면 null)
SOURCES = [MAC_PIPE, SYNC_2FF, ASYNC_FIFO, MAC_CONFIG, MAC_SDC, FIFO_CONFIG, FIFO_SDC, LVS_CDL, LVS_RULES]

PLATFORM = 'sky130hd'
STA_SCRIPT = 'sta_check.tcl'   # 실행 폴더에 쓰는 STA 점검 스크립트

# STA 점검 스크립트 (모든 설계). ORFS final_report.tcl처럼 배선 뒤 설계를 읽고 추출한 기생 성분을 붙인다.
STA_CHECK_TCL = '''\
# run_asic.py가 실행 폴더에 쓰는 STA 점검 스크립트. ORFS의 make run RUN_SCRIPT=<이 파일>로 부른다.
# ORFS final_report.tcl처럼 6_final.odb와 6_final.sdc를 읽고, 추출한 기생 성분 6_final.spef를 붙인다.
source $::env(SCRIPTS_DIR)/load.tcl
load_design 6_final.odb 6_final.sdc
set_propagated_clock [all_clocks]
read_spef $::env(RESULTS_DIR)/6_final.spef

# 기준 5 : check_setup의 모든 검사 (입력 지연 없음, 출력 지연 없음, 클럭 없음, 여러 클럭, 루프, 생성 클럭, 제약 없는 끝점)
puts "RESULT check_setup begin"
check_setup -verbose
puts "RESULT check_setup end"

# 기록 : 클럭마다 최소 주기. 입출력 포트 경로를 뺀 값과 넣은 값
puts "RESULT min_period begin"
report_clock_min_period
puts "RESULT min_period end"
puts "RESULT min_period_ports begin"
report_clock_min_period -include_port_paths
puts "RESULT min_period_ports end"
'''

# STA 점검 스크립트 덧붙임 (async_fifo). 두 클럭 사이 경로를 방향마다 센다.
STA_CROSS_CLOCK_TCL = '''\
# 기준 6 : 두 클럭 사이 setup 쪽 끝점(끝점마다 경로 하나)을 센다.
#   set_max_delay 경로(is_path_delay)는 끝점이 레지스터인 것(동기화기 첫 단 등)과 출력 포트인 것(rd_data 등)으로 나누고,
#   set_max_delay가 아닌 경로는 따로 센다. 최악 여유는 set_max_delay 경로 전체에서 본다.
proc report_cross_clock_max { from_clock to_clock } {
  set register_endpoints 0
  set port_endpoints 0
  set other_endpoints 0
  set worst_slack none
  foreach path_end [find_timing_paths -from [get_clocks $from_clock] -to [get_clocks $to_clock] \\
                      -path_delay max -group_path_count 100000 -endpoint_path_count 1] {
    if { [$path_end is_path_delay] } {
      if { [[$path_end pin] is_top_level_port] } {
        incr port_endpoints
      } else {
        incr register_endpoints
      }
      set slack [sta::time_sta_ui [$path_end slack]]
      if { $worst_slack == "none" || $slack < $worst_slack } {
        set worst_slack $slack
      }
    } else {
      incr other_endpoints
    }
  }
  puts "RESULT cross_max $from_clock $to_clock register_endpoints $register_endpoints port_endpoints $port_endpoints other_endpoints $other_endpoints worst_slack_ns $worst_slack"
}

# 기준 6 : 두 클럭 사이 hold 쪽 끝점 수 (set_false_path -hold로 0이어야 한다)
proc report_cross_clock_min { from_clock to_clock } {
  set hold_endpoints 0
  foreach path_end [find_timing_paths -from [get_clocks $from_clock] -to [get_clocks $to_clock] \\
                      -path_delay min -group_path_count 100000 -endpoint_path_count 1] {
    incr hold_endpoints
  }
  puts "RESULT cross_min $from_clock $to_clock hold_endpoints $hold_endpoints"
}

report_cross_clock_max wr_clk rd_clk
report_cross_clock_max rd_clk wr_clk
report_cross_clock_min wr_clk rd_clk
report_cross_clock_min rd_clk wr_clk
'''

# STA 점검 스크립트 끝 줄. 이 줄이 없으면 스크립트가 끝까지 돌지 못한 것이다.
STA_END_TCL = 'puts "RESULT end"\n'


class Folders(NamedTuple):
    """ORFS가 WORK_HOME 아래에 만드는 네 폴더 : <WORK_HOME>/<종류>/sky130hd/<설계>/<FLOW_VARIANT> (variables.mk)."""
    logs: Path
    objects: Path
    reports: Path
    results: Path


class Job(NamedTuple):
    """실행 하나 : 설계 이름, MUL_STAGES(async_fifo는 None), FLOW_VARIANT, 설정 파일, 필요한 입력, 실행 폴더, ORFS 폴더."""
    design: str
    mul_stages: object
    variant: str
    config: Path
    inputs: list
    run: Path
    folders: Folders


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


def read_text(path):
    """파일 글. 없으면 빈 글."""
    if not path.is_file():
        return ''
    return path.read_text(encoding='utf-8', errors='replace')


def last_line(output):
    """출력의 마지막 빈칸 아닌 줄. 출력이 없으면 'no output'."""
    lines = [line.strip() for line in output.splitlines() if line.strip()]
    return lines[-1] if lines else 'no output'


def first_error_line(output):
    """make 출력에서 사유로 적을 줄.

    도구 오류 줄([ERROR …], ERROR:, Error:)이 있으면 그 첫 줄, 없으면 make의 '***' 줄, 둘 다 없으면 마지막 줄.
    """
    lines = [line.strip() for line in output.splitlines() if line.strip()]
    for line in lines:
        if '[ERROR' in line or 'ERROR:' in line or 'Error:' in line:
            return line
    for line in lines:
        if line.startswith('make') and '***' in line:
            return line
    return last_line(output)


def tool_error(result, log_name):
    """도구 한 번이 끝까지 돌지 못한 사유 (ERROR). 문제가 없으면 ''

    시간 초과, 종료 코드가 0이 아님.
    """
    if result['timed_out']:
        return f'{log_name} : wall-clock limit {result["limit_s"]} s passed'
    if result['returncode'] != 0:
        return f'{log_name} : exit code {result["returncode"]}: {first_error_line(result["output"])}'
    return ''


def step_record(result, log_name):
    """results.json의 steps 칸 하나 (콘솔 출력은 로그 파일에 있으므로 빼고 적는다). 끝난 단계를 콘솔에 한 줄로 찍는다."""
    print(f'{log_name} : exit code {result["returncode"]}, {result["wall_s"]} s', flush=True)
    return dict(log=log_name, returncode=result['returncode'], timed_out=result['timed_out'],
                processes_left=result['left'], limit_s=result['limit_s'], wall_s=result['wall_s'])


def criterion(name, status, detail):
    """기준 하나의 결과 (name, status PASS·FAIL, detail)."""
    return dict(name=name, status=status, detail=detail)


def section(output, name):
    """STA 점검 출력에서 'RESULT <name> begin'과 'RESULT <name> end' 사이 줄. 구역이 없으면 None."""
    lines = output.splitlines()
    begin = f'RESULT {name} begin'
    end = f'RESULT {name} end'
    if begin not in lines or end not in lines:
        return None
    return lines[lines.index(begin) + 1:lines.index(end)]


#------------------------------------------------------------
# 실행 준비
#------------------------------------------------------------
def orfs_folders(run, design, variant):
    """WORK_HOME = run일 때 ORFS가 쓰는 폴더들."""
    return Folders(logs=run / 'logs' / PLATFORM / design / variant,
                   objects=run / 'objects' / PLATFORM / design / variant,
                   reports=run / 'reports' / PLATFORM / design / variant,
                   results=run / 'results' / PLATFORM / design / variant)


def mac_pipe_job(run, mul_stages):
    """mac_pipe 실행 : FLOW_VARIANT ms<n> (config.mk가 MUL_STAGES에서 정한다), 입력 = RTL + 설정 + SDC."""
    variant = f'ms{mul_stages}'
    return Job(design='mac_pipe', mul_stages=mul_stages, variant=variant, config=MAC_CONFIG,
               inputs=[MAC_PIPE, MAC_CONFIG, MAC_SDC], run=run,
               folders=orfs_folders(run, 'mac_pipe', variant))


def async_fifo_job(run):
    """async_fifo 실행 : FLOW_VARIANT 기본값 base, 입력 = RTL 두 개 + 설정 + SDC."""
    return Job(design='async_fifo', mul_stages=None, variant='base', config=FIFO_CONFIG,
               inputs=[SYNC_2FF, ASYNC_FIFO, FIFO_CONFIG, FIFO_SDC], run=run,
               folders=orfs_folders(run, 'async_fifo', 'base'))


def make_command(job):
    """ORFS make 명령의 앞부분. 도구 위치와 작업 폴더를 여기서 넘긴다 (config.mk에는 적지 않는다).

    make -C <ORFS flow> DESIGN_CONFIG=<설정> WORK_HOME=<실행 폴더> OPENROAD_EXE=… OPENSTA_EXE=… YOSYS_EXE=…
         KLAYOUT_CMD=… SLANG_PLUGIN_PATH=… [MUL_STAGES=n]
    """
    command = ['make', '-C', ORFS_FLOW,
               f'DESIGN_CONFIG={job.config}',
               f'WORK_HOME={job.run}',
               f'OPENROAD_EXE={OPENROAD}',
               f'OPENSTA_EXE={OPENSTA}',
               f'YOSYS_EXE={YOSYS}',
               f'KLAYOUT_CMD={KLAYOUT}',
               f'SLANG_PLUGIN_PATH={SLANG_PLUGIN}']
    if job.mul_stages is not None:
        command.append(f'MUL_STAGES={job.mul_stages}')
    return command


def flow_outputs(job):
    """흐름이 끝나면 있어야 하는 파일 : 최종 결과, 기준이 읽는 로그와 보고서."""
    return [job.folders.results / '6_final.gds',
            job.folders.results / '6_final.v',
            job.folders.results / '6_final.odb',
            job.folders.results / '6_final.sdc',
            job.folders.results / '6_final.spef',
            job.folders.logs / '1_1_yosys_canonicalize.log',
            job.folders.logs / '1_2_yosys.log',
            job.folders.logs / '1_synth.log',
            job.folders.logs / '6_report.json',
            job.folders.reports / '5_route_drc.rpt']


#------------------------------------------------------------
# 단계 : ORFS 흐름, DRC, LVS, STA 점검
#------------------------------------------------------------
def run_flow(job):
    """흐름 : make (기본 목표 all = 합성 → 평면 배치 → 배치 → CTS → 배선 → GDS). 로그 flow.log"""
    return sim_runner.execute(make_command(job), job.run, job.run / 'flow.log', FLOW_S)


def run_drc(job):
    """DRC : make drc (KLayout, 플랫폼의 sky130hd.lydrc). 결과 reports/…/6_drc_count.rpt. 로그 drc.log"""
    return sim_runner.execute(make_command(job) + ['drc'], job.run, job.run / 'drc.log', DRC_S)


def run_lvs_cdl(job):
    """LVS 1단계 (README.md 5절) : 보정 CDL(CDL_FILE)로 결합 CDL objects/…/6_final_concat.cdl을 만든다. 로그 lvs_cdl.log

    새 실행 폴더라 결합 CDL은 아직 없지만, 있으면 지우고 만든다 (예전 CDL로 만든 파일을 쓰지 않게).
    """
    concat = job.folders.objects / '6_final_concat.cdl'
    if concat.is_file():
        concat.unlink()
    return sim_runner.execute(make_command(job) + [f'CDL_FILE={LVS_CDL}', str(concat)],
                              job.run, job.run / 'lvs_cdl.log', LVS_CDL_S)


def run_lvs(job):
    """LVS 2단계 (README.md 5절) : KLayout을 보정 lylvs로 직접 부른다 (top_cell은 고른 ORFS 커밋의 make lvs가 넘기지 않는다).

    klayout -b -rd in_gds=<6_final.gds> -rd cdl_file=<6_final_concat.cdl> -rd top_cell=<설계>
            -rd report_file=<6_lvs.lvsdb> -r <보정 폴더>/sky130hd.lylvs
    로그 lvs.log
    """
    command = [KLAYOUT, '-b',
               '-rd', f'in_gds={job.folders.results / "6_final.gds"}',
               '-rd', f'cdl_file={job.folders.objects / "6_final_concat.cdl"}',
               '-rd', f'top_cell={job.design}',
               '-rd', f'report_file={job.folders.results / "6_lvs.lvsdb"}',
               '-r', LVS_RULES]
    return sim_runner.execute(command, job.run, job.run / 'lvs.log', LVS_S)


def run_sta_check(job):
    """STA 점검 : 실행 폴더에 sta_check.tcl을 쓰고 make run RUN_SCRIPT=<그 파일>로 부른다. 로그 sta_check.log

    make run은 ORFS 환경(SCRIPTS_DIR, RESULTS_DIR, LIB_FILES 등)을 그대로 준다.
    async_fifo는 두 클럭 사이 경로 점검(STA_CROSS_CLOCK_TCL)을 덧붙인다.
    """
    script = job.run / STA_SCRIPT
    text = STA_CHECK_TCL
    if job.design == 'async_fifo':
        text += STA_CROSS_CLOCK_TCL
    text += STA_END_TCL
    script.write_text(text, encoding='utf-8')
    return sim_runner.execute(make_command(job) + ['run', f'RUN_SCRIPT={script}', 'RUN_LOG_NAME_STEM=7_sta_check'],
                              job.run, job.run / 'sta_check.log', STA_S)


#------------------------------------------------------------
# 기준 (README.md 7절). 기준마다 함수 하나, 돌려주는 값은 criterion(…)
#------------------------------------------------------------
def check_slang(job):
    """기준 1 : SV 앞단이 slang이다. RTL을 읽는 1_1_yosys_canonicalize.log에 'Executing SLANG frontend.' 줄이 있다."""
    text = read_text(job.folders.logs / '1_1_yosys_canonicalize.log')
    if 'Executing SLANG frontend.' in text:
        return criterion('1 slang front end', 'PASS', '1_1_yosys_canonicalize.log : "Executing SLANG frontend."')
    return criterion('1 slang front end', 'FAIL', '1_1_yosys_canonicalize.log : no "Executing SLANG frontend." line')


def check_synth_warnings(job):
    """기준 2 : 합성 경고 0 (0-2 설계 문서 1절).

    1_1_yosys_canonicalize.log(slang이 RTL을 읽는 단계)와 1_2_yosys.log(합성)에서 'Warning:'이 든 줄을 센다.
    slang 진단은 '<파일>:<줄>: Warning: …', Yosys 경고는 'Warning: …' 모양이다.
    끝의 요약 줄 'Warnings: N unique messages, M total'은 'Warning:'을 담지 않아 세지 않는다.
    """
    warnings = []
    for name in ('1_1_yosys_canonicalize.log', '1_2_yosys.log'):
        for line in read_text(job.folders.logs / name).splitlines():
            if 'Warning:' in line:
                warnings.append(f'{name} : {line.strip()}')
    if warnings:
        return criterion('2 synthesis warnings', 'FAIL', f'{len(warnings)} Warning line(s), first: {warnings[0]}')
    return criterion('2 synthesis warnings', 'PASS', 'no Warning line in 1_1_yosys_canonicalize.log, 1_2_yosys.log')


def check_sdc_read(job):
    """기준 3 : SDC를 경고·오류 없이 받아들인다.

    사용자 SDC를 처음 읽는 곳은 1_synth.log다 (ORFS synth_odb.tcl : 합성 넷리스트와 SDC 사본 1_2_yosys.sdc를
    read_sdc로 읽고, OpenSTA가 다시 쓴 1_synth.sdc를 뒤 단계가 읽는다). 이 로그에서 '[WARNING', '[ERROR',
    'Warning:', 'Error:'가 든 줄을 센다.
    """
    problems = []
    for line in read_text(job.folders.logs / '1_synth.log').splitlines():
        if '[WARNING' in line or '[ERROR' in line or 'Warning:' in line or 'Error:' in line:
            problems.append(line.strip())
    if problems:
        return criterion('3 SDC read', 'FAIL', f'1_synth.log : {len(problems)} warning/error line(s), first: {problems[0]}')
    return criterion('3 SDC read', 'PASS', '1_synth.log : no warning or error line')


def route_drc_count(job):
    """상세 배선 DRC 위반 수 : reports/…/5_route_drc.rpt의 'violation type:' 줄 수. 보고서가 없으면 None."""
    report = job.folders.reports / '5_route_drc.rpt'
    if not report.is_file():
        return None
    count = 0
    for line in read_text(report).splitlines():
        if line.startswith('violation type:'):
            count += 1
    return count


def klayout_drc_count(job):
    """KLayout DRC 위반 수 : reports/…/6_drc_count.rpt의 수 (ORFS make drc가 lyrdb의 <value> 수를 적는다). 읽지 못하면 None."""
    text = read_text(job.folders.reports / '6_drc_count.rpt').strip()
    if not text.isdigit():
        return None
    return int(text)


def check_route_drc(job):
    """기준 4 (상세 배선) : 5_route_drc.rpt의 위반 0."""
    count = route_drc_count(job)
    if count == 0:
        return criterion('4 route DRC', 'PASS', '5_route_drc.rpt : 0 violations')
    return criterion('4 route DRC', 'FAIL', f'5_route_drc.rpt : {count} violation(s)')


def check_klayout_drc(job):
    """기준 4 (KLayout DRC) : 6_drc_count.rpt = 0."""
    count = klayout_drc_count(job)
    if count == 0:
        return criterion('4 KLayout DRC', 'PASS', '6_drc_count.rpt : 0')
    return criterion('4 KLayout DRC', 'FAIL', f'6_drc_count.rpt : {count}')


def check_lvs(lvs_output):
    """기준 4 (LVS) : KLayout 출력에 'Netlists match.' 줄이 있고 "Netlists don't match" 줄이 없다."""
    if "Netlists don't match" in lvs_output:
        return criterion('4 LVS', 'FAIL', "lvs.log : ERROR : Netlists don't match")
    return criterion('4 LVS', 'PASS', 'lvs.log : INFO : Congratulations! Netlists match.')


def check_setup_clean(sta_output):
    """기준 5 : check_setup -verbose가 경고를 내지 않는다 (제약 없는 끝점, 입출력 지연 없음, 클럭 없음 등).

    경고 줄은 'Warning: There are N …' 모양이고, 그 아래 들여 쓴 줄이 해당 핀·포트 이름이다.
    """
    lines = section(sta_output, 'check_setup')
    warnings = []
    for line in lines:
        if line.startswith('Warning:'):
            warnings.append(line.strip())
    if warnings:
        return criterion('5 check_setup', 'FAIL', 'sta_check.log : ' + '; '.join(warnings))
    return criterion('5 check_setup', 'PASS', 'sta_check.log : check_setup -verbose printed no warning')


def cross_max_line(sta_output, from_clock, to_clock):
    """STA 점검의 'RESULT cross_max <from> <to> register_endpoints R port_endpoints P other_endpoints O worst_slack_ns S'
    줄. 없으면 None.

    돌려주는 값 : dict(register_endpoints, port_endpoints, other_endpoints, worst_slack_ns(없으면 None))
    """
    pattern = re.compile(r'^RESULT cross_max ' + re.escape(from_clock) + ' ' + re.escape(to_clock)
                         + r' register_endpoints (\d+) port_endpoints (\d+) other_endpoints (\d+) worst_slack_ns (\S+)$',
                         re.MULTILINE)
    match = pattern.search(sta_output)
    if match is None:
        return None
    worst = None
    if match.group(4) != 'none':
        worst = float(match.group(4))
    return dict(register_endpoints=int(match.group(1)), port_endpoints=int(match.group(2)),
                other_endpoints=int(match.group(3)), worst_slack_ns=worst)


def cross_min_line(sta_output, from_clock, to_clock):
    """STA 점검의 'RESULT cross_min <from> <to> hold_endpoints N' 줄의 N. 없으면 None."""
    pattern = re.compile(r'^RESULT cross_min ' + re.escape(from_clock) + ' ' + re.escape(to_clock)
                         + r' hold_endpoints (\d+)$', re.MULTILINE)
    match = pattern.search(sta_output)
    if match is None:
        return None
    return int(match.group(1))


def check_cross_clock_max(sta_output, from_clock, to_clock):
    """기준 6 (async_fifo, 한 방향) : from → to에 끝점이 레지스터인 set_max_delay 경로(그레이 포인터 → 동기화기 첫 단)가 있고,
    set_max_delay가 아닌 경로가 없으며, set_max_delay 경로 전체의 최악 여유 ≥ 0.

    set_clock_groups에 -allow_paths가 없으면 레지스터 사이 경로는 set_max_delay가 있어도 남지 않는다.
    출력 포트 끝점(메모리 → rd_data)은 그때도 남으므로 레지스터 끝점 수로 판정한다 (README.md 7절).
    """
    name = f'6 {from_clock} -> {to_clock} max_delay'
    values = cross_max_line(sta_output, from_clock, to_clock)
    if values is None:
        return criterion(name, 'FAIL', f'sta_check.log : no "RESULT cross_max {from_clock} {to_clock}" line')
    wrong = []
    if values['register_endpoints'] == 0:
        wrong.append(f'no max_delay-constrained register endpoint ({values["port_endpoints"]} port endpoint(s))')
    if values['other_endpoints'] != 0:
        wrong.append(f'{values["other_endpoints"]} endpoint(s) checked without max_delay')
    if values['worst_slack_ns'] is not None and values['worst_slack_ns'] < 0:
        wrong.append('worst max_delay slack < 0')
    if wrong:
        return criterion(name, 'FAIL', 'sta_check.log : ' + ', '.join(wrong))
    return criterion(name, 'PASS', f'sta_check.log : max_delay endpoints {values["register_endpoints"]} register(s), '
                                   f'{values["port_endpoints"]} port(s), worst slack >= 0')


def check_cross_clock_hold(sta_output):
    """기준 6 (async_fifo, hold) : 두 방향 모두 두 클럭 사이 hold 쪽 끝점이 0 (set_false_path -hold)."""
    write_to_read = cross_min_line(sta_output, 'wr_clk', 'rd_clk')
    read_to_write = cross_min_line(sta_output, 'rd_clk', 'wr_clk')
    if write_to_read is None or read_to_write is None:
        return criterion('6 cross-clock hold', 'FAIL', 'sta_check.log : no "RESULT cross_min" line for both directions')
    if write_to_read != 0 or read_to_write != 0:
        return criterion('6 cross-clock hold', 'FAIL',
                         f'sta_check.log : hold endpoints wr_clk -> rd_clk {write_to_read}, rd_clk -> wr_clk {read_to_write}')
    return criterion('6 cross-clock hold', 'PASS', 'sta_check.log : no cross-clock hold endpoint')


#------------------------------------------------------------
# 측정 기록 (기준이 아니라 기록)
#------------------------------------------------------------
def min_periods(sta_output, name):
    """STA 점검의 report_clock_min_period 구역('<클럭> period_min = <ns> fmax = <MHz>' 줄)에서 클럭마다 최소 주기(ns)."""
    lines = section(sta_output, name)
    periods = {}
    if lines is None:
        return periods
    for line in lines:
        match = re.match(r'^(\S+) period_min = (\S+) fmax = (\S+)', line.strip())
        if match is None:
            continue
        try:
            periods[match.group(1)] = float(match.group(2))
        except ValueError:
            periods[match.group(1)] = None
    return periods


def read_measurements(job, sta_output):
    """측정 기록. 못 읽은 값은 None.

    6_report.json (ORFS 마지막 보고 단계의 지표) :
        stdcell_area_um2   finish__design__instance__area__stdcell
        core_area_um2      finish__design__core__area
        utilization        finish__design__instance__utilization__stdcell (0 ~ 1)
        wns_ns             finish__timing__setup__ws (최악 setup 여유, 양수면 목표 클럭을 채움)
        tns_ns             finish__timing__setup__tns
        total_power_w      finish__power__total
    STA 점검 : min_period_ns (포트 경로 뺌), min_period_ports_ns (-include_port_paths), 클럭마다
    DRC : route_drc_count (5_route_drc.rpt), klayout_drc_count (6_drc_count.rpt)
    두 클럭 사이 (async_fifo, STA 점검) : cross_clock_write_to_read, cross_clock_read_to_write
        = dict(register_endpoints, port_endpoints, other_endpoints, worst_slack_ns). mac_pipe는 None
    """
    write_to_read = None
    read_to_write = None
    if job.design == 'async_fifo':
        write_to_read = cross_max_line(sta_output, 'wr_clk', 'rd_clk')
        read_to_write = cross_max_line(sta_output, 'rd_clk', 'wr_clk')
    metrics = {}
    report = job.folders.logs / '6_report.json'
    if report.is_file():
        try:
            metrics = json.loads(read_text(report))
        except json.JSONDecodeError:
            metrics = {}
    return dict(stdcell_area_um2=metrics.get('finish__design__instance__area__stdcell'),
                core_area_um2=metrics.get('finish__design__core__area'),
                utilization=metrics.get('finish__design__instance__utilization__stdcell'),
                wns_ns=metrics.get('finish__timing__setup__ws'),
                tns_ns=metrics.get('finish__timing__setup__tns'),
                total_power_w=metrics.get('finish__power__total'),
                min_period_ns=min_periods(sta_output, 'min_period'),
                min_period_ports_ns=min_periods(sta_output, 'min_period_ports'),
                route_drc_count=route_drc_count(job),
                klayout_drc_count=klayout_drc_count(job),
                cross_clock_write_to_read=write_to_read,
                cross_clock_read_to_write=read_to_write)


#------------------------------------------------------------
# 실행 : 단계를 차례로 부르고 판정한다
#------------------------------------------------------------
def run_asic(job, steps):
    """단계를 차례로 부른다. 돌려주는 값 : (상태, 사유, 기준 목록, STA 점검 출력)

    끝까지 돌지 못하면 그 자리에서 ERROR로 멈춘다. 끝까지 돌면 기준을 모두 보고 못 채운 것을 사유에 모두 적는다.
    """
    missing = first_missing(job.inputs)
    if missing:
        return 'ERROR', f'source missing: {missing}', [], ''

    # 흐름 : 합성 → GDS
    flow = run_flow(job)
    steps['flow'] = step_record(flow, 'flow.log')
    error = tool_error(flow, 'flow.log')
    if error:
        return 'ERROR', error, [], ''
    missing = first_missing(flow_outputs(job))
    if missing:
        return 'ERROR', f'output missing: {missing}', [], ''

    # DRC
    drc = run_drc(job)
    steps['drc'] = step_record(drc, 'drc.log')
    error = tool_error(drc, 'drc.log')
    if error:
        return 'ERROR', error, [], ''
    if klayout_drc_count(job) is None:
        return 'ERROR', f'output missing: {relative(job.folders.reports / "6_drc_count.rpt")}', [], ''

    # LVS : 결합 CDL을 다시 만들고 KLayout
    lvs_cdl = run_lvs_cdl(job)
    steps['lvs_cdl'] = step_record(lvs_cdl, 'lvs_cdl.log')
    error = tool_error(lvs_cdl, 'lvs_cdl.log')
    if error:
        return 'ERROR', error, [], ''
    lvs = run_lvs(job)
    steps['lvs'] = step_record(lvs, 'lvs.log')
    error = tool_error(lvs, 'lvs.log')
    if error:
        return 'ERROR', error, [], ''
    if 'Netlists match.' not in lvs['output'] and "Netlists don't match" not in lvs['output']:
        return 'ERROR', 'lvs.log : no "Netlists match" or "Netlists don\'t match" line', [], ''

    # STA 점검
    sta = run_sta_check(job)
    steps['sta_check'] = step_record(sta, 'sta_check.log')
    error = tool_error(sta, 'sta_check.log')
    if error:
        return 'ERROR', error, [], sta['output']
    if not re.search(r'^RESULT end$', sta['output'], re.MULTILINE) or section(sta['output'], 'check_setup') is None:
        return 'ERROR', 'sta_check.log : no "RESULT end" line (script did not reach the end)', [], sta['output']

    # 기준
    criteria = [check_slang(job),
                check_synth_warnings(job),
                check_sdc_read(job),
                check_route_drc(job),
                check_klayout_drc(job),
                check_lvs(lvs['output']),
                check_setup_clean(sta['output'])]
    if job.design == 'async_fifo':
        criteria.append(check_cross_clock_max(sta['output'], 'wr_clk', 'rd_clk'))
        criteria.append(check_cross_clock_max(sta['output'], 'rd_clk', 'wr_clk'))
        criteria.append(check_cross_clock_hold(sta['output']))

    problems = []
    for result in criteria:
        if result['status'] != 'PASS':
            problems.append(f'{result["name"]} : {result["detail"]}')
    if problems:
        return 'FAIL', '; '.join(problems), criteria, sta['output']
    return 'PASS', f'all {len(criteria)} criteria met', criteria, sta['output']


#------------------------------------------------------------
# 실행 기록과 결과 출력
#------------------------------------------------------------
def git_state():
    """results.json의 git 칸 : HEAD와, v2/rtl·v2/flow/asic 아래 커밋되지 않은 변경 (git status --porcelain 줄 목록).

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
        status = subprocess.run(['git', '-C', str(ROOT), 'status', '--porcelain', '--', 'v2/rtl', 'v2/flow/asic'],
                                capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired) as exc:
        return {'error': f'git status : {exc}'}
    if status.returncode != 0:
        return {'error': f'git status : exit code {status.returncode}: {last_line(status.stderr)}'}

    return {'head': head.stdout.strip(), 'dirty': status.stdout.splitlines()}


def source_hashes():
    """results.json의 sources 칸 : 입력 파일마다 경로 → sha256 (파일이 없으면 None)."""
    hashes = {}
    for path in SOURCES:
        if path.is_file():
            hashes[relative(path)] = sim_runner.sha256(path)
        else:
            hashes[relative(path)] = None
    return hashes


def table_text(text):
    """마크다운 표 칸에 넣을 글 ('|'가 칸을 나누지 않게 바꾼다)."""
    return str(text).replace('|', '\\|')


def measurement_text(value):
    """측정 기록 칸 : 값이 없으면 '-'."""
    if value is None:
        return '-'
    return str(value)


def period_text(periods):
    """클럭마다 최소 주기 칸 : 'clk 8.37' 꼴, 없으면 '-'."""
    if not periods:
        return '-'
    return ', '.join(f'{clock} {measurement_text(value)}' for clock, value in periods.items())


def cross_clock_text(values):
    """두 클럭 사이 칸 : set_max_delay 끝점 수(레지스터, 포트)와 최악 여유(ns). 값이 없으면 '-' (mac_pipe)."""
    if values is None:
        return '-'
    return (f'레지스터 끝점 {values["register_endpoints"]}, 포트 끝점 {values["port_endpoints"]}, '
            f'max_delay 아닌 끝점 {values["other_endpoints"]}, 최악 여유 {measurement_text(values["worst_slack_ns"])}')


def write_summary(job, git, report):
    """summary.md : 상태, 단계 표, 기준 표, 측정 기록 표."""
    if job.mul_stages is None:
        design_text = f'{job.design} (FLOW_VARIANT {job.variant})'
    else:
        design_text = f'{job.design}, MUL_STAGES {job.mul_stages} (FLOW_VARIANT {job.variant})'
    if 'error' in git:
        git_text = f'Git 정보 없음 ({git["error"]})'
    else:
        git_text = f'HEAD {git["head"]}, v2/rtl·v2/flow/asic 변경 {len(git["dirty"])}건'

    lines = ['# v2 0-2 ASIC 흐름 실행 결과',
             '',
             f'- 실행 폴더 : {relative(job.run)}',
             f'- 설계 : {design_text}',
             f'- {git_text}',
             f'- 상태 : **{report["status"]}**, 걸린 초 {report["wall_s"]}',
             f'- 사유 : {report["reason"]}',
             '- 설정과 기준 : v2/flow/asic/README.md 7절',
             '',
             '## 단계',
             '',
             '| 단계 | 종료 코드 | 걸린 초 | 로그 |',
             '|---|---|---|---|']
    for name, step in report['steps'].items():
        lines.append(f'| {name} | {step["returncode"]} | {step["wall_s"]} | {step["log"]} |')
    if not report['steps']:
        lines.append('| (돌린 단계 없음) | - | - | - |')

    lines += ['',
              '## 기준',
              '',
              '| 기준 | 결과 | 내용 |',
              '|---|---|---|']
    for result in report['criteria']:
        lines.append(f'| {result["name"]} | {result["status"]} | {table_text(result["detail"])} |')
    if not report['criteria']:
        lines.append('| (판정 전에 멈춤) | - | - |')

    values = report['measurements']
    lines += ['',
              '## 측정 기록',
              '',
              '기준이 아니라 기록이다. 읽지 못한 값은 "-"다.',
              '',
              '| 항목 | 값 |',
              '|---|---|',
              f'| 표준 셀 면적 (µm²) | {measurement_text(values["stdcell_area_um2"])} |',
              f'| 코어 면적 (µm²) | {measurement_text(values["core_area_um2"])} |',
              f'| 이용률 (0 ~ 1) | {measurement_text(values["utilization"])} |',
              f'| WNS, 최악 setup 여유 (ns) | {measurement_text(values["wns_ns"])} |',
              f'| TNS (ns) | {measurement_text(values["tns_ns"])} |',
              f'| 전력 합계 (W) | {measurement_text(values["total_power_w"])} |',
              f'| 최소 주기, 포트 경로 뺌 (ns) | {period_text(values["min_period_ns"])} |',
              f'| 최소 주기, 포트 경로 넣음 (ns) | {period_text(values["min_period_ports_ns"])} |',
              f'| 상세 배선 DRC 위반 | {measurement_text(values["route_drc_count"])} |',
              f'| KLayout DRC 위반 | {measurement_text(values["klayout_drc_count"])} |',
              f'| 두 클럭 사이 wr_clk → rd_clk | {cross_clock_text(values["cross_clock_write_to_read"])} |',
              f'| 두 클럭 사이 rd_clk → wr_clk | {cross_clock_text(values["cross_clock_read_to_write"])} |',
              '',
              '## 로그',
              '',
              '실행 폴더의 flow.log, drc.log, lvs_cdl.log, lvs.log, sta_check.log. ORFS 단계별 로그·보고서·결과는 '
              f'logs/, reports/, results/ 아래 {PLATFORM}/{job.design}/{job.variant}/ 에 있다.']
    (job.run / 'summary.md').write_text('\n'.join(lines) + '\n', encoding='utf-8')


def check_tools():
    """부르는 도구 파일과 make가 모두 있는지 본다. 하나라도 없으면 메시지를 찍고 종료 코드 2로 끝낸다."""
    needed = [ORFS_FLOW / 'Makefile', OPENROAD, OPENSTA, YOSYS, SLANG_PLUGIN, KLAYOUT, LVS_CDL, LVS_RULES]
    missing = []
    for path in needed:
        if not path.is_file():
            missing.append(str(path))
    if shutil.which('make') is None:
        missing.append('make')
    if missing:
        print('Missing tool: ' + ', '.join(missing), file=sys.stderr)
        sys.exit(2)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--design', choices=['mac_pipe', 'async_fifo'], required=True, help='돌릴 설계')
    parser.add_argument('--mul-stages', type=int, choices=[1, 2, 3], help='mac_pipe의 MUL_STAGES (mac_pipe에서만, 꼭 준다)')
    args = parser.parse_args()
    if args.design == 'mac_pipe' and args.mul_stages is None:
        parser.error('--design mac_pipe needs --mul-stages 1, 2 or 3')
    if args.design == 'async_fifo' and args.mul_stages is not None:
        parser.error('--mul-stages is only for --design mac_pipe')
    check_tools()

    run = sim_runner.new_run_folder('build/asic')
    if args.design == 'mac_pipe':
        job = mac_pipe_job(run, args.mul_stages)
    else:
        job = async_fifo_job(run)
    git = git_state()
    sources = source_hashes()

    start = time.monotonic()
    steps = {}
    status, reason, criteria, sta_output = run_asic(job, steps)
    measurements = read_measurements(job, sta_output)

    tools = dict(orfs_flow=str(ORFS_FLOW), openroad=str(OPENROAD), opensta=str(OPENSTA), yosys=str(YOSYS),
                 slang_plugin=str(SLANG_PLUGIN), klayout=str(KLAYOUT), lvs_cdl=str(LVS_CDL), lvs_rules=str(LVS_RULES))
    report = dict(design=job.design, mul_stages=job.mul_stages, flow_variant=job.variant,
                  status=status, reason=reason, wall_s=round(time.monotonic() - start, 1),
                  git=git, sources=sources, tools=tools, steps=steps, criteria=criteria, measurements=measurements)
    (run / 'results.json').write_text(json.dumps(report, indent=2, ensure_ascii=False) + '\n', encoding='utf-8')
    write_summary(job, git, report)

    print(f'{status} : {reason[:200]}')
    print(f'결과 : {run / "results.json"}, {run / "summary.md"}')
    if status == 'PASS':
        return 0
    return 1


if __name__ == '__main__':
    sys.exit(main())

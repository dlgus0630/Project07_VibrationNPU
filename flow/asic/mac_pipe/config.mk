#------------------------------------------------------------
# mac_pipe : ORFS 설계 설정 (sky130hd)
#------------------------------------------------------------
# 부르는 법과 결정의 까닭 : ../README.md 7절. 보통은 ../run_asic.py가 부른다.
# 도구 위치(OPENROAD_EXE, OPENSTA_EXE, YOSYS_EXE, KLAYOUT_CMD, SLANG_PLUGIN_PATH)와
# 작업 폴더(WORK_HOME)는 여기에 적지 않고 부르는 쪽이 make 인수로 넘긴다.
# DESIGN_CONFIG에는 이 파일의 절대 경로를 준다 (ORFS는 make -C <ORFS flow 폴더>로 돈다).
#------------------------------------------------------------

# 저장소 루트 : 이 파일 자리(flow/asic/mac_pipe/)에서 세 단계 위.
# ORFS Makefile이 이 파일을 include하는 순간의 MAKEFILE_LIST 마지막 이름이 이 파일이므로 := 로 바로 정한다.
MAC_PIPE_CONFIG_DIR := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))
MAC_PIPE_REPO_ROOT  := $(abspath $(MAC_PIPE_CONFIG_DIR)/../../..)

export DESIGN_NAME = mac_pipe
export PLATFORM    = sky130hd

# SV 앞단 : slang (0-1 결정 C, ../README.md 4절)
export SYNTH_HDL_FRONTEND = slang
export VERILOG_FILES      = $(MAC_PIPE_REPO_ROOT)/rtl/core/mac_pipe.sv
export SDC_FILE           = $(MAC_PIPE_REPO_ROOT)/constraints/asic/mac_pipe.sdc

# 곱셈 경로 단수 (0-2 설계 문서 3.2절, 1 ~ 3). make 인수 MUL_STAGES=2처럼 바꾼다.
# 결과 폴더는 단수마다 따로 둔다 (FLOW_VARIANT ms1·ms2·ms3, flow02 작업 이름과 같은 이름).
MUL_STAGES ?= 1
export VERILOG_TOP_PARAMS = MUL_STAGES $(MUL_STAGES)
export FLOW_VARIANT       = ms$(MUL_STAGES)

# 다이 크기 : 이용률 40 % (R15 slang 확인과 같은 값).
export CORE_UTILIZATION = 40
# 코어와 다이 테두리 사이 : 2 µm (기본 1 µm). 기본값이면 사이트 격자에 맞추면서 오른쪽 여백이 1 µm보다 좁아져,
# 오른쪽 변의 met3 핀(안쪽으로 0.8 µm)과 코어 끝 전원 비아의 met3 보강 형상이 KLayout DRC m3.2(간격 0.3 µm)에 걸릴 수 있다
# (async_fifo 확인용 구현에서 실제로 걸렸다).
# 핀과 전원 형상이 모두 고정이라 상세 배선은 이 위반을 세지 않는다 (../README.md 7절). ORFS sky130hd 예제 aes와 같은 값.
# 나머지(PLACE_DENSITY, 핀 배치 등)는 sky130hd 기본값.
export CORE_MARGIN = 2

# Yosys abc의 -D는 ps 단위다. 비워 두면 ORFS가 SDC의 -period 값(ns)을 단위 바꿈 없이 가져가므로 ps로 적는다.
# 클럭 clk 10 ns = 10000 ps
export ABC_CLOCK_PERIOD_IN_PS = 10000

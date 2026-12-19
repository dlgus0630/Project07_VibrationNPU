#------------------------------------------------------------
# async_fifo : ORFS 설계 설정 (sky130hd)
#------------------------------------------------------------
# 부르는 법과 결정의 까닭 : ../README.md 7절. 보통은 ../run_asic.py가 부른다.
# 도구 위치(OPENROAD_EXE, OPENSTA_EXE, YOSYS_EXE, KLAYOUT_CMD, SLANG_PLUGIN_PATH)와
# 작업 폴더(WORK_HOME)는 여기에 적지 않고 부르는 쪽이 make 인수로 넘긴다.
# DESIGN_CONFIG에는 이 파일의 절대 경로를 준다 (ORFS는 make -C <ORFS flow 폴더>로 돈다).
#------------------------------------------------------------

# 저장소 루트 : 이 파일 자리(flow/asic/async_fifo/)에서 세 단계 위.
# ORFS Makefile이 이 파일을 include하는 순간의 MAKEFILE_LIST 마지막 이름이 이 파일이므로 := 로 바로 정한다.
ASYNC_FIFO_CONFIG_DIR := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))
ASYNC_FIFO_REPO_ROOT  := $(abspath $(ASYNC_FIFO_CONFIG_DIR)/../../..)

export DESIGN_NAME = async_fifo
export PLATFORM    = sky130hd

# SV 앞단 : slang (0-1 결정 C, ../README.md 4절). slang은 파일을 한 번에 읽으므로 순서는 상관없다.
export SYNTH_HDL_FRONTEND = slang
export VERILOG_FILES      = $(ASYNC_FIFO_REPO_ROOT)/rtl/common/sync_2ff.sv \
                            $(ASYNC_FIFO_REPO_ROOT)/rtl/common/async_fifo.sv
export SDC_FILE           = $(ASYNC_FIFO_REPO_ROOT)/constraints/asic/async_fifo.sdc

# parameter : 넘기지 않는다. RTL 기본값(0-2 설계 문서 4.2절, DATA_W 8, ADDR_W 3)으로 합성한다.
#   FPGA 흐름(generic 없음)과 TB(기본값)와 같은 값이라, 배선 뒤 넷리스트에 TB를 그대로 붙일 수 있다.
# FLOW_VARIANT : 기본값 base

# 다이 크기 : 이용률 40 % (mac_pipe, R15 slang 확인과 같은 값).
export CORE_UTILIZATION = 40
# 코어와 다이 테두리 사이 : 2 µm (기본 1 µm). 기본값으로 돌린 확인용 구현에서 오른쪽 변의 met3 핀과 코어 끝 전원 비아의
# met3 보강 형상 사이가 KLayout DRC m3.2(간격 0.3 µm)에 걸렸다. 핀과 전원 형상이 모두 고정이라 상세 배선은 세지 않는다
# (../README.md 7절). mac_pipe와 같은 값. 나머지(핀 배치 등)는 sky130hd 기본값.
export CORE_MARGIN = 2

# Yosys abc의 -D는 ps 단위다. 빠른 클럭 rd_clk 8 ns = 8000 ps
export ABC_CLOCK_PERIOD_IN_PS = 8000

#------------------------------------------------------------
# run_fpga.tcl : v2 0-2 FPGA 흐름 (Vivado 비프로젝트 모드, out of context 합성 → 배치 → 배선 → 보고서)
#------------------------------------------------------------
# 부르는 법 : vivado -mode batch -nojournal -nolog -source run_fpga.tcl
#             -tclargs <최상위 모듈> <출력 폴더> <generic 또는 none> <최상위 XDC> <소스 1> <소스 2> ...
#             예 : -tclargs mac_pipe <출력 폴더> MUL_STAGES=2 mac_pipe.xdc mac_pipe.sv
# 하는 일   : 소스를 주어진 순서대로 읽고, 소스에 sync_2ff.sv가 있으면 sync_2ff.xdc를 그 모듈 범위로 읽는다
#             (모든 sync_2ff 인스턴스의 플립플롭에 ASYNC_REG, 0-2 설계 문서 7절 F6).
#             최상위 XDC(클럭, 두 클럭 사이 제약)를 읽고 out of context로 합성 → 배치 → 배선한 뒤
#             보고서와 시뮬레이션용 넷리스트를 출력 폴더에 쓴다.
# 판정      : 보고서를 README.md 3절 기준으로 읽는다. 이 스크립트는 판정하지 않는다.
# 메모리 안 프로젝트만 쓰므로 저장된 보드 프로젝트와 다른 결과물은 건드리지 않는다.
#------------------------------------------------------------

# 인수 : 최상위 모듈, 출력 폴더, generic, 최상위 XDC, 소스 파일 (하나 이상)
if {$argc < 5} {
   error "usage: -tclargs <top> <output folder> <generic or none> <top xdc> <source> ..."
}
set top      [lindex $argv 0]
set out_dir  [lindex $argv 1]
set generic  [lindex $argv 2]
set top_xdc  [lindex $argv 3]
set sources  [lrange $argv 4 end]

# 부품 : 0-1 매트릭스와 같은 Zynq-7020
set part xc7z020clg400-1

# 이 스크립트가 있는 폴더 (sync_2ff.xdc는 여기서 ../../constraints/fpga/에 있다)
set flow_dir [file dirname [file normalize [info script]]]

file mkdir $out_dir

# 1. 소스 읽기 : 모두 SystemVerilog로, 주어진 순서대로
set has_sync_2ff 0
foreach source $sources {
   read_verilog -sv $source
   if {[file tail $source] eq "sync_2ff.sv"} {
      set has_sync_2ff 1
   }
}

# 2. 제약 읽기 : sync_2ff 모듈 범위 XDC (있을 때만), 최상위 XDC
if {$has_sync_2ff} {
   read_xdc -ref sync_2ff [file join $flow_dir ../../constraints/fpga/sync_2ff.xdc]
}
read_xdc $top_xdc

# 3. 합성 : out of context (I/O 버퍼 없이 모듈만). generic이 있으면 최상위 parameter를 바꾼다
#   async_fifo는 -keep_equivalent_registers를 붙인다. 그레이 포인터 맨 위 비트는 이진 포인터 맨 위 비트와 같은 값이라
#   Vivado가 두 레지스터를 하나로 합치고, 그러면 set_bus_skew의 -from(wr_ptr_gray_reg*, rd_ptr_gray_reg*)이
#   ADDR_W비트만 잡는다(2026-12-20 확인). 재사용 RTL에 FPGA 전용 속성을 넣지 않고 이 흐름의 합성 설정으로 막는다
#   (0-2 설계 문서 7절 M5와 같은 원칙).
if {$top eq "async_fifo" && $generic eq "none"} {
   synth_design -top $top -part $part -mode out_of_context -keep_equivalent_registers
} elseif {$top eq "async_fifo"} {
   synth_design -top $top -part $part -mode out_of_context -keep_equivalent_registers -generic $generic
} elseif {$generic eq "none"} {
   synth_design -top $top -part $part -mode out_of_context
} else {
   synth_design -top $top -part $part -mode out_of_context -generic $generic
}
report_utilization -file [file join $out_dir synth_utilization.rpt]

# 4. 구현 : 최적화 → 배치 → 배선
opt_design
place_design
route_design

# 5. 배선 뒤 보고서
report_utilization       -file [file join $out_dir route_utilization.rpt]
report_timing_summary    -max_paths 10 -file [file join $out_dir route_timing_summary.rpt]
report_cdc               -file [file join $out_dir route_cdc_summary.rpt]
report_cdc -details      -file [file join $out_dir route_cdc.rpt]
report_bus_skew          -file [file join $out_dir route_bus_skew.rpt]
report_methodology       -file [file join $out_dir route_methodology.rpt]
report_drc               -file [file join $out_dir route_drc.rpt]
report_power             -file [file join $out_dir route_power.rpt]

# 6. 콘솔 요약 : 가장 나쁜 setup 경로의 slack (WNS, 두 클럭 사이 set_max_delay 경로 포함), ASYNC_REG가 붙은 셀 수
set worst_path [get_timing_paths -setup -max_paths 1 -nworst 1]
puts "RESULT WNS_ns [get_property SLACK $worst_path]"
puts "RESULT ASYNC_REG_cells [llength [get_cells -hier -filter {ASYNC_REG == TRUE}]]"

# async_fifo : set_bus_skew -from이 잡는 그레이 포인터 셀 수 (방향마다 ADDR_W + 1이어야 모든 비트를 묶는다)
if {$top eq "async_fifo"} {
   set wr_gray [llength [get_cells -quiet wr_ptr_gray_reg*]]
   set rd_gray [llength [get_cells -quiet rd_ptr_gray_reg*]]
   puts "RESULT gray_cells wr $wr_gray rd $rd_gray"
}

# 7. 시뮬레이션용 넷리스트 : UNISIM 기본 소자로 된 Verilog (같은 TB로 xsim에서 돌린다)
write_verilog -mode funcsim -force [file join $out_dir ${top}_funcsim.v]

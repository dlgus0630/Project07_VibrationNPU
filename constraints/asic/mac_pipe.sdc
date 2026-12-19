#------------------------------------------------------------
# mac_pipe : ORFS(OpenSTA) 타이밍 제약
#------------------------------------------------------------
# 클럭 : clk 10 ns (FPGA mac_pipe.xdc와 같은 값, clk_sys 100 MHz)
# 입출력 지연 : 주기의 20 % = 2.0 ns (R15 slang 확인과 같은 값). 클럭 포트를 뺀 모든 입력(rst 포함)과 모든 출력.
#   FPGA 흐름은 out of context라 입출력 지연을 주지 않는다. ASIC은 포트가 칩 블록 경계이므로 준다.
#   그래서 report_clock_min_period는 -include_port_paths가 있을 때와 없을 때를 나눠 적는다 (../../flow/asic/README.md 7절).
#------------------------------------------------------------

current_design mac_pipe

create_clock -name clk -period 10.0 [get_ports clk]

set_input_delay  2.0 -clock clk [delete_from_list [all_inputs] [get_ports clk]]
set_output_delay 2.0 -clock clk [all_outputs]

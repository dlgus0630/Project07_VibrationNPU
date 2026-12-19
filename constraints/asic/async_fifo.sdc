#------------------------------------------------------------
# async_fifo : ORFS(OpenSTA) 타이밍 제약, 서로 무관한 두 클럭
#------------------------------------------------------------
# 클럭 : wr_clk 10 ns, rd_clk 8 ns (FPGA async_fifo.xdc와 같은 값)
# 두 클럭 사이 (../../flow/asic/README.md 7절) :
#   - 비동기 클럭 묶음으로 선언한다 (0-2 설계 문서 4.3절). -allow_paths가 없으면 아래 set_max_delay가 있어도
#     두 클럭 사이 경로가 하나도 보고되지 않는다. -allow_paths가 있으면 set_max_delay가 걸리고 hold 검사는 남는다.
#   - 방향마다 보내는 클럭의 주기로 set_max_delay를 건다 (FPGA async_fifo.xdc, Vivado XPM_CDC_GRAY 제약과 같은 규칙).
#     OpenSTA 3.1.0은 -datapath_only를 받지 않는다(Error 563). 가장 가까운 -ignore_clock_latency를 쓴다.
#   - 두 클럭 사이 hold 검사는 뜻이 없으므로 방향마다 set_false_path -hold로 뺀다.
#   - 클럭에서 클럭으로 걸어 두므로 그레이 포인터 → 첫 동기화 단뿐 아니라, 쓰기 클럭으로 저장한 메모리 →
#     rd_data 출력 경로도 같은 한도(10 ns)를 받는다. 이 경로를 false path로 빼지 않는다 [판단] :
#     한도가 유한한 쪽이 보수적이다. ORFS 예제 asap7/mock-cpu(두 클럭 FIFO)는 이 경로를 false path로 뺀다.
# OpenSTA에는 set_bus_skew가 없다. 그래서 ASIC 쪽에서는 그레이 포인터 비트 사이 도착 차이를 묶지 못한다.
#   CDC 구조(동기화 단, 그레이 포인터)는 Vivado report_cdc(FPGA 흐름)로만 판정한다 (0-2 설계 문서 1절).
# 입출력 지연 : 자기 클럭 주기의 20 % (wr_clk 쪽 2.0 ns, rd_clk 쪽 1.6 ns).
#------------------------------------------------------------

current_design async_fifo

create_clock -name wr_clk -period 10.0 [get_ports wr_clk]
create_clock -name rd_clk -period 8.0  [get_ports rd_clk]

set_clock_groups -asynchronous -allow_paths -group [get_clocks wr_clk] -group [get_clocks rd_clk]

# 쓰기 → 읽기 : 보내는 클럭 wr_clk의 주기
set_max_delay -ignore_clock_latency 10.0 -from [get_clocks wr_clk] -to [get_clocks rd_clk]
# 읽기 → 쓰기 : 보내는 클럭 rd_clk의 주기
set_max_delay -ignore_clock_latency 8.0 -from [get_clocks rd_clk] -to [get_clocks wr_clk]

set_false_path -hold -from [get_clocks wr_clk] -to [get_clocks rd_clk]
set_false_path -hold -from [get_clocks rd_clk] -to [get_clocks wr_clk]

# 쓰기 도메인 포트 : 2.0 ns (wr_clk 10 ns의 20 %)
set_input_delay  2.0 -clock wr_clk [get_ports {wr_rst wr_en wr_data[*]}]
set_output_delay 2.0 -clock wr_clk [get_ports wr_full]

# 읽기 도메인 포트 : 1.6 ns (rd_clk 8 ns의 20 %)
set_input_delay  1.6 -clock rd_clk [get_ports {rd_rst rd_en}]
set_output_delay 1.6 -clock rd_clk [get_ports {rd_empty rd_data[*]}]

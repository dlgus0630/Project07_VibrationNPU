#------------------------------------------------------------
# async_fifo.xdc : async_fifo out of context 흐름의 클럭과 두 클럭 사이 제약
#------------------------------------------------------------
# 클럭 : wr_clk 10 ns (clk_sys 100 MHz와 같게), rd_clk 8 ns (더 빠른 연산 클럭을 흉내 낸 값, 0-2 시험용)
# 두 클럭 사이 : set_false_path나 set_clock_groups가 아니라 set_max_delay -datapath_only를 건다.
#   그레이 포인터의 비트들이 받는 쪽 첫 동기화 단에 도착하는 시간 차이를 묶어야 한 번에 한 비트만 바뀐 값으로 보이기 때문이다.
#   값은 보내는 클럭의 주기다. set_bus_skew로 그레이 포인터 비트 사이의 도착 차이를 두 주기 중 작은 값 안으로 묶는다
#   (Vivado 2024.2에 들어 있는 XPM_CDC_GRAY 제약과 같은 방식).
#   클럭에서 클럭으로 건 제약은 레지스터 사이 경로에 닿는다. out of context에서 출력 지연이 없는 rd_data로 끝나는
#   경로(메모리 → rd_data)는 검사되지 않는다.
# 이름 : wr_ptr_gray, rd_ptr_gray는 0-2 설계 문서 4.2절에서 고정한 이름이다 (형식 검증도 이 이름을 읽는다).
#------------------------------------------------------------

create_clock -name wr_clk -period 10.000 [get_ports wr_clk]
create_clock -name rd_clk -period 8.000  [get_ports rd_clk]

# 쓰기 → 읽기 : 보내는 클럭 wr_clk의 주기
set_max_delay -datapath_only -from [get_clocks wr_clk] -to [get_clocks rd_clk] 10.000

# 읽기 → 쓰기 : 보내는 클럭 rd_clk의 주기
set_max_delay -datapath_only -from [get_clocks rd_clk] -to [get_clocks wr_clk] 8.000

# 그레이 포인터 비트 사이 도착 차이 : 두 주기 중 작은 값 (8 ns)
#   -to에는 클럭을 줄 수 없어(Constraints 18-611) 받는 클럭의 레지스터 전체를 준다.
#   그레이 포인터에서 바로 닿는 받는 쪽 레지스터는 첫 동기화 단뿐이라, 동기화기 안 이름을 몰라도 된다.
set_bus_skew -from [get_cells wr_ptr_gray_reg*] -to [all_registers -clock rd_clk] 8.000
set_bus_skew -from [get_cells rd_ptr_gray_reg*] -to [all_registers -clock wr_clk] 8.000

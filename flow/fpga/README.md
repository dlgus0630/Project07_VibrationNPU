# v2 0-2 FPGA 흐름

상태 : 준비 (2026-12-14). 작업자의 RTL이 아직 없어 **실제 결과는 없다**. 저장소 밖 확인용 구현으로 흐름이 끝까지 도는지, 제약이 경고 없이 걸리는지, CDC 판정이 맞게 갈리는지만 확인했다(5절). 확인용 구현의 사용량, WNS, DSP 수는 적지 않는다. 0-2 설계 문서 6절의 예측 기록은 측정 전에 작업자가 적기 때문이다.

## 1. 파일

| 파일 | 내용 |
|---|---|
| `run_fpga.tcl` | Vivado 비프로젝트 모드. out of context 합성 → 배치 → 배선 → 보고서, 시뮬레이션용 넷리스트(funcsim) |
| `constraints/fpga/mac_pipe.xdc` | 클럭 `clk` 10 ns |
| `constraints/fpga/async_fifo.xdc` | 클럭 `wr_clk` 10 ns, `rd_clk` 8 ns. 두 클럭 사이 `set_max_delay -datapath_only`(보내는 클럭 주기), 그레이 포인터 `set_bus_skew`(두 주기 중 작은 값), 입출력 지연(자기 클럭 주기의 20 %) |
| `constraints/fpga/sync_2ff.xdc` | `sync_2ff` 모듈 범위 제약. 모듈 안 모든 플립플롭에 `ASYNC_REG` (0-2 설계 문서 4.2절, 7절 F6) |

- 부품은 0-1 매트릭스와 같은 xc7z020clg400-1이다.
- 10 ns는 clk_sys 100 MHz와 같게 둔 값이다. `rd_clk` 8 ns는 더 빠른 연산 클럭을 흉내 낸 0-2 시험용 값이고, 두 클럭의 주기가 서로 나누어떨어지지 않게 했다 [판단].
- 두 클럭 사이 제약은 Vivado 2024.2 설치 폴더의 XPM_CDC_GRAY 제약(`data/ip/xpm/xpm_cdc/tcl/xpm_cdc_gray.tcl`)과 같은 방식이다. 그 파일은 그레이 레지스터 → 첫 동기화 단에 보내는 클럭 주기로 `set_max_delay -datapath_only`를, 두 주기 중 작은 값으로 `set_bus_skew`를 걸고 CDC-6을 면제한다. XPM 메모리 제약(`xpm_memory_xdc.tcl`)도 분산 RAM을 지나 읽기 레지스터로 가는 경로에 쓰기 클럭 주기로 `-datapath_only`를 건다.
- 여기서는 `set_max_delay`를 클럭에서 클럭으로 건다. 그래서 작업자가 정할 레지스터 이름에 기대지 않는다. 클럭에서 클럭으로 건 제약은 레지스터 사이 경로에 닿는다. 입출력 포트에서 시작하거나 끝나는 경로(메모리 → `rd_data` 등)는 입출력 지연이 있어야 검사된다. 그래서 ASIC `constraints/asic/async_fifo.sdc`와 같은 비율(자기 클럭 주기의 20 %)과 같은 포트(리셋 포함)로 입출력 지연을 준다(2026-12-20 추가). `rd_data`로 끝나는 경로가 어떤 요구 시간으로 검사되는지는 5절에 적었다. `set_bus_skew`의 `-from`은 4.2절에서 고정한 `wr_ptr_gray`·`rd_ptr_gray`이고, `-to`는 받는 클럭의 레지스터 전체(`all_registers -clock`)다. `-to`에 클럭을 주면 Constraints 18-611 Critical Warning과 함께 제약이 버려진다(5절).

## 2. 실행

Vivado는 PATH에 없으므로 설정 파일을 먼저 읽는다. 작업 폴더는 Git 제외 폴더 `build/` 아래에 둔다. 아래는 저장소 루트에서 시작한다.

```
source /tools/Xilinx/Vivado/2024.2/settings64.sh
F=$PWD/flow/fpga
mkdir -p build/fpga02/run && cd build/fpga02/run

# mac_pipe : MUL_STAGES 1, 2, 3을 따로 돌린다
vivado -mode batch -nojournal -nolog -source $F/run_fpga.tcl -tclargs mac_pipe ../mac_m2 MUL_STAGES=2 ../../../constraints/fpga/mac_pipe.xdc ../../../rtl/core/mac_pipe.sv

# async_fifo : sync_2ff.sv가 소스에 있으면 sync_2ff.xdc를 모듈 범위로 읽는다
vivado -mode batch -nojournal -nolog -source $F/run_fpga.tcl -tclargs async_fifo ../fifo none ../../../constraints/fpga/async_fifo.xdc ../../../rtl/common/sync_2ff.sv ../../../rtl/common/async_fifo.sv
```

출력 폴더에 남는 것 : `synth_utilization.rpt`, `route_utilization.rpt`, `route_timing_summary.rpt`, `route_cdc_summary.rpt`, `route_cdc.rpt`, `route_bus_skew.rpt`, `route_methodology.rpt`, `route_drc.rpt`, `route_power.rpt`, `<최상위>_funcsim.v`. 콘솔에는 `RESULT WNS_ns …`와 `RESULT ASYNC_REG_cells …` 줄이 나온다. async_fifo는 `RESULT gray_cells wr … rd …` 줄도 나온다.

## 3. 판정

| 대상 | 보는 곳 | 기준 |
|---|---|---|
| 공통 | 콘솔 로그 | `ERROR`와 `CRITICAL WARNING`이 0건 |
| 공통 | `route_timing_summary.rpt` | 목표 클럭에서의 WNS·TNS를 적는다(0-2 설계 문서 1절 보고서). Fmax는 WNS에서 역산한 값(1 / (주기 − WNS))과 주기를 바꿔 실제로 통과한 값을 나눠 적는다 |
| mac_pipe | 콘솔 로그 | `Parameter MUL_STAGES bound to: <값>` 줄이 있고 값이 요청한 `MUL_STAGES`와 같다. Vivado 2024.2는 값을 `32'b0…010`처럼 2진으로 찍는다. generic 이름이 틀리면 이 줄 대신 `WARNING: [Synth 8-3301] Unused top level parameter/generic <이름>`만 나오고 기본값으로 합성된다(2026-12-20 확인) |
| async_fifo | `route_cdc_summary.rpt` | 0-2 설계 문서 1절 "CDC 구조" : 두 방향 모두 Endpoints = Safe, Unsafe·Unknown 0, No ASYNC_REG 0 |
| async_fifo | `route_cdc.rpt` | 규칙은 CDC-3(Info)과 CDC-6(Warning)뿐 |
| async_fifo | `route_cdc.rpt` | 방향마다 CDC-6 행이 `wr_ptr_gray_reg`·`rd_ptr_gray_reg`의 ADDR_W + 1비트를 모두 덮고, 행마다 보내는 비트와 받는 비트의 범위가 같다(비트 i → 비트 i). 받는 셀 이름은 작업자가 정하므로 보지 않는다 |
| async_fifo | `route_bus_skew.rpt` | 두 제약 모두 Slack ≥ 0이고, 제약마다 `Endpoints`가 ADDR_W + 1 (ADDR_W 3이면 4) |
| async_fifo | `route_methodology.rpt` | TIMING-9(Unknown CDC Logic), TIMING-10(Missing property on synchronizer) 0건 |
| async_fifo | 콘솔 `RESULT ASYNC_REG_cells` | 동기화 플립플롭 수와 같다 (2단 × (ADDR_W + 1)비트 × 2방향, ADDR_W 3이면 16) |
| async_fifo | 콘솔 `RESULT gray_cells` | `set_bus_skew -from`이 잡는 `wr_ptr_gray_reg*`·`rd_ptr_gray_reg*` 셀 수가 방향마다 ADDR_W + 1 (ADDR_W 3이면 `wr 4 rd 4`) |

- async_fifo 합성에는 `-keep_equivalent_registers`를 붙인다(`run_fpga.tcl`). 그레이 포인터 맨 위 비트는 이진 포인터 맨 위 비트와 같은 값이라 Vivado가 두 레지스터를 하나로 합칠 수 있다(확인용 구현에서 두 방향 모두 합쳤다, 5절). 그러면 그 비트는 CDC-3 행으로 빠지고 `set_bus_skew`가 ADDR_W비트만 묶는데, CDC 요약·규칙·버스 스큐 Slack·TIMING-9/10·ASYNC_REG 기준은 모두 통과한다. 재사용 RTL에 FPGA 전용 속성을 넣지 않고 이 흐름의 합성 설정으로 막는다(0-2 설계 문서 7절 M5와 같은 원칙). 그레이 셀 수, 버스 스큐 끝점 수, CDC-6 비트 기준(2026-12-20 추가)이 이 경우를 잡는다.
- 이 옵션은 그레이 포인터 레지스터에만 걸리지 않고 async_fifo 합성 전체에 걸린다. 붙이면 Vivado가 같은 값을 갖는 레지스터를 합치지 않고 모두 남기므로, 이 흐름이 내는 async_fifo의 플립플롭 수(`synth_utilization.rpt`, `route_utilization.rpt`, 실행기의 측정 기록)는 옵션 없는 기본 합성과 다를 수 있다. 플립플롭 수를 다른 결과와 비교할 때는 이 옵션을 붙인 합성의 값임을 함께 적는다. 옵션을 빼지 않는 까닭은 위와 같다 : 빼면 그레이 맨 위 비트가 이진 맨 위 비트와 합쳐져 방향마다 그레이 셀이 ADDR_W개로 줄고, 그레이 셀 수 기준(`RESULT gray_cells`, 방향마다 ADDR_W + 1)에 맞지 않는다(5절). mac_pipe 합성에는 붙이지 않는다.

- 확인용 구현에서 나온 경고 중 아래는 이 흐름에서 예상되는 것으로 본다 [판단]. 작업자 RTL에서 다른 경고가 나오면 따로 적는다.
  - `route_methodology.rpt` TIMING-18(입출력 지연 없음) : mac_pipe는 out of context라 입출력 포트에 지연을 주지 않았다. async_fifo는 `rd_data` 8비트의 `wr_clk` 기준 출력 지연 없음만 남는다. `rd_data` 출력 지연은 받는 쪽 클럭 `rd_clk` 기준으로만 주었고, 메모리 셀(`wr_clk`) → `rd_data` 경로는 `wr_clk` → `rd_clk` `set_max_delay -datapath_only`와 `rd_clk` 출력 지연으로 검사된다(5절).
  - `route_methodology.rpt` XDCH-2(Same min and max delay values on IO port) : async_fifo. 입출력 지연을 min·max 구분 없이 한 값으로 주었다.
  - `route_methodology.rpt` SYNTH-9(Small multiplier) : mac_pipe의 8 × 8 곱셈.
  - `route_drc.rpt` RTSTAT-10(No routable loads) : async_fifo.

## 4. 넷리스트 시뮬레이션

`<최상위>_funcsim.v`에 `tb/`의 TB를 그대로 붙인다. 넷리스트에는 parameter가 남지 않아, TB가 DUT에 넘기는 parameter가 xelab에서 VRFC 10-2861 오류가 된다. `--relax`를 붙이면 경고로 바뀌고 넘긴 값은 무시된다. 그래서 **넷리스트를 만든 generic과 TB parameter를 같게** 돌린다(mac_pipe는 `MUL_STAGES`, async_fifo는 기본값 DATA_W 8·ADDR_W 3이 TB 값과 같다).

```
GL=$XILINX_VIVADO/data/verilog/src/glbl.v
xvlog --nolog ../mac_m2/mac_pipe_funcsim.v $GL
xvlog -sv --nolog ../../../tb/tb_mac_pipe.sv
xelab --nolog --relax --timescale 1ns/1ps -L unisims_ver tb_mac_pipe glbl -generic_top "MUL_STAGES=2" -s gm2
xsim gm2 -runall --nolog
```

async_fifo는 같은 방법으로 `tb_async_fifo`를 `-generic_top "WR_PERIOD=…" -generic_top "RD_PERIOD=…"`로 두 비율 돌린다.

## 5. 확인 (2026-12-14, 저장소 밖)

작업자 RTL 대신 형식 검증 확인에 쓴 저장소 밖 구현(`formal/*/README.md` 4절)에 붙였다. 결과는 스크립트와 제약이 맞게 걸리는지만 말한다.

| 대상 | 결과 |
|---|---|
| async_fifo 확인용 구현 (`sync_2ff.sv`로 나눔) | 끝까지 돎, `CRITICAL WARNING` 0. `ASYNC_REG` 16셀. CDC 두 방향 모두 Endpoints 4 = Safe 4, No ASYNC_REG 0, 규칙 CDC-3·CDC-6. 버스 스큐 두 제약 Slack 양수. 넷리스트 + TB 10/13·13/10 xsim `TEST PASS` |
| 같은 구현, `sync_2ff`를 1단으로 바꾼 사본 | CDC 두 방향 모두 Unknown 4(Critical, CDC-1·CDC-4), `route_methodology.rpt` TIMING-9 1건. 3절 기준으로 불합격 |
| mac_pipe 확인용 구현, MUL_STAGES 1·2·3 | 끝까지 돎, `CRITICAL WARNING` 0. 넷리스트 + TB(MUL_STAGES 2) xsim `TEST PASS` |

- 처음에는 `set_bus_skew -to [get_clocks …]`로 썼다. Vivado가 Constraints 18-611·18-612 Critical Warning을 내고 제약을 버렸다. `-to [all_registers -clock …]`로 바꾼 뒤 경고 없이 걸렸다.
- `report_cdc -details`에는 끝점 요약 표(Safe·Unknown·No ASYNC_REG 열)가 없어 요약 보고서를 따로 쓴다.

2026-12-20 입출력 지연, 그레이 셀 기준, `-keep_equivalent_registers`를 넣은 뒤 같은 구현으로 다시 확인했다. 수치는 적지 않고 판정만 적는다.

| 대상 | 결과 |
|---|---|
| async_fifo 확인용 구현, 입출력 지연 추가 | 끝까지 돎, `CRITICAL WARNING` 0. 3절 기준 모두 통과. 방법론 경고는 TIMING-18(`rd_data`의 `wr_clk` 기준)과 XDCH-2뿐(3절 목록). 넷리스트 + TB 10/13·13/10 xsim `TEST PASS` |
| `report_timing -to [get_ports rd_data*]`, 읽기 주소 레지스터(`rd_clk`) → 메모리 → `rd_data` | 경로 그룹 `rd_clk`. 요구 시간은 `rd_clk` 한 주기이고 출력 지연 1.6 ns를 뺀다. 여유 양수 |
| 같은 보고서, 메모리 셀(쓰기 클럭 `wr_clk`) → `rd_data` | 경로 그룹 `rd_clk`. 요구 시간은 `wr_clk` → `rd_clk` `set_max_delay -datapath_only` 10 ns이고 출력 지연 1.6 ns를 뺀다. 여유 양수 |
| 그 밖의 입출력 경로 (`wr_full`·`rd_empty` 출력, 입력 포트) | 각 포트의 자기 클럭 경로 그룹에서 검사됨. 여유 양수 |
| 같은 구현, `-keep_equivalent_registers` 없이 (2026-12-20 이전 흐름) | 두 방향 모두 그레이 맨 위 비트가 이진 맨 위 비트와 합쳐짐. 방향마다 CDC-6 행이 3비트, 남은 1비트는 CDC-3 행. 버스 스큐 제약마다 Endpoints 3. 그때의 3절 기준은 모두 통과 |
| `-keep_equivalent_registers`를 붙인 뒤 | `RESULT gray_cells wr 4 rd 4`. 버스 스큐 제약마다 Endpoints 4. 방향마다 CDC-6 행 하나가 `<쪽>_ptr_gray_reg[3:0]` → 첫 동기화 단 `[3:0]` |
| 같은 구현에서 쓰기 쪽 그레이 맨 위 비트를 같은 값의 복사 레지스터가 보내게 바꾼 사본 | `gray_cells wr 3`, 쓰기 쪽 제약 Endpoints 3, CDC-6이 `wr_ptr_gray_reg` 비트 0 ~ 2만 덮음. `run_flow02.py` FAIL (그레이 셀 수, 버스 스큐 끝점 수, CDC-6 비트 세 기준 모두) |

## 6. 남은 일

- 작업자 RTL이 생기면 0-2 설계 문서 6절 예측을 먼저 커밋한 뒤 돌려 결과를 여기에 적는다.
- Fmax 스윕(주기를 바꿔 실제로 통과하는 값 찾기)은 아직 스크립트가 없다. 주기는 XDC의 값만 바꾸면 된다.
- 1 ~ 3단계에서는 async_fifo의 두 클럭이 같은 소스다. 그때의 제약(같은 클럭이면 CDC 경로가 아니게 됨)은 통합 단계에서 정한다.

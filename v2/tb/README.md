# v2 0-2 흐름 시험 TB

상태 : 준비 (2026-12-13). 작업자 RTL이 아직 없어 PASS 결과는 없다. 저장소 밖 포트 스텁으로 컴파일·린트와 끝까지 도는 것(스텁이라 `TEST FAIL`)만 확인했다. TB의 결함 검출력은 작업자 RTL이 생긴 뒤 결함 주입으로 확인한다.

| TB | DUT (작업자 RTL, 가정한 위치) | 목적 | parameter | 돌릴 조합 |
|---|---|---|---|---|
| `tb_mac_pipe.sv` | `v2/rtl/core/mac_pipe.sv` | 리셋, clear 시작, 누산, in_valid 없는 clear 무시, 양 끝 값, 음수 누산, 거품, 26비트 되돌아감, 리셋 우선, 입력 비트 구별 (TC1 ~ TC10). 지연 LATENCY = MUL_STAGES + 2로 기다린다 | `MUL_STAGES` (기본 1) | 1, 2, 3 |
| `tb_async_fifo.sv` | `v2/rtl/common/async_fifo.sv`, `v2/rtl/common/sync_2ff.sv` | 리셋, 하나 쓰고 읽기, 가득 참, 가득 찼을 때 쓰기 무시, 비움, 비었을 때 꺼내기 무시, 가득 참 해제, 동시 흐름 20개 (TC1 ~ TC8). 도메인을 넘는 지연은 한도 4 하강 에지로 확인한다 | `WR_PERIOD`, `RD_PERIOD` (ns, 기본 10, 13) | 10/13, 13/10 |

- 근거와 기대값 : `v2/docs/0-2_flow_test_design.md` 3 ~ 5절, 7절. TC마다 기대값을 TB 머리말과 TC 주석에 적었다.
- 두 TB 모두 포트만 쓰므로 같은 TB로 Vivado·Yosys 넷리스트를 시뮬레이션할 수 있다(GSR 100 ns를 기다림).
- 모든 기다림이 정해진 클럭 수이거나 한도가 있어 DUT가 멈춰도 TB는 끝까지 돈다.

## 실행

도구는 PATH에 없으므로 전체 경로로 부른다. 작업 폴더는 Git 제외 폴더 `build/` 아래에 둔다. 아래는 저장소 루트에서 시작한다.

xsim (Vivado 2024.2) :

```
V=/tools/Xilinx/Vivado/2024.2/bin
mkdir -p build/tb02/xsim && cd build/tb02/xsim
$V/xvlog -sv --nolog ../../../v2/rtl/core/mac_pipe.sv ../../../v2/tb/tb_mac_pipe.sv
$V/xelab --nolog --timescale 1ns/1ps tb_mac_pipe -generic_top "MUL_STAGES=2" -s mac_m2
$V/xsim mac_m2 -runall --nolog

$V/xvlog -sv --nolog ../../../v2/rtl/common/sync_2ff.sv ../../../v2/rtl/common/async_fifo.sv ../../../v2/tb/tb_async_fifo.sv
$V/xelab --nolog --timescale 1ns/1ps tb_async_fifo -generic_top "WR_PERIOD=13" -generic_top "RD_PERIOD=10" -s fifo_13_10
$V/xsim fifo_13_10 -runall --nolog
```

Verilator 5.055 :

```
VL=$HOME/tools/oss-cad-suite-20261211/oss-cad-suite/bin/verilator
$VL --lint-only -Wall --timing --top-module tb_mac_pipe ../../../v2/rtl/core/mac_pipe.sv ../../../v2/tb/tb_mac_pipe.sv
$VL --binary --timing -GMUL_STAGES=2 --top-module tb_mac_pipe --Mdir obj_mac_m2 ../../../v2/rtl/core/mac_pipe.sv ../../../v2/tb/tb_mac_pipe.sv
./obj_mac_m2/Vtb_mac_pipe

$VL --binary --timing -GWR_PERIOD=13 -GRD_PERIOD=10 --top-module tb_async_fifo --Mdir obj_fifo_13_10 ../../../v2/rtl/common/sync_2ff.sv ../../../v2/rtl/common/async_fifo.sv ../../../v2/tb/tb_async_fifo.sv
./obj_fifo_13_10/Vtb_async_fifo
```

- 판정 : 끝에 `TEST PASS tb_… ` 줄이 하나 나오면 PASS다. FAIL이면 `TEST FAIL tb_… errors N` 줄과 TC별 `TCn FAIL : …` 메시지가 나온다.
- Verilator 실행 파일은 기본 설정에서 첫 `$error`에서 멈춘다. 끝까지 보려면 `+verilator+error+limit+100`을 붙인다.
- `--lint-only -Wall`은 TB의 클럭 선언(`logic clk = 1'b0;`과 클럭 생성 블록의 대입)에 `PROCASSINIT` 경고를 낸다. 기존 TB 형식(`tb_r15_signed_mac.sv`도 같은 경고)에서 오는 것이다.

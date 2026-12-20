# v2 0-2 흐름 시험 TB

상태 : 준비 (2026-12-14 보강). 작업자 RTL이 아직 없어 작업자 RTL로 잰 결과는 없다. 저장소 밖 확인용 구현으로 두 TB가 끝까지 돌고 `TEST PASS`인 것과, 저장소 밖 결함 사본에서 `TEST FAIL`이 나오는 것을 확인했다(아래 "결함 사본 확인"). 작업자 RTL이 생기면 같은 TB를 그대로 돌린다.

| TB | DUT (작업자 RTL, 가정한 위치) | 목적 | parameter | 돌릴 조합 |
|---|---|---|---|---|
| `tb_mac_pipe.sv` | `rtl/core/mac_pipe.sv` | 리셋, clear 시작, 누산, in_valid 없는 clear 무시, 양 끝 값, 음수 누산, 거품, 26비트 되돌아감(양수·음수), 리셋 우선, 입력 비트 구별, 연속 두 clear, 곱이 0인 유효 항, 유효하지 않은 clear, 파이프라인이 찬 채로 리셋 (TC1 ~ TC15). 지연 LATENCY = MUL_STAGES + 2로 기다린다 | `MUL_STAGES` (기본 1) | 1, 2, 3 |
| `tb_async_fifo.sv` | `rtl/common/async_fifo.sv`, `rtl/common/sync_2ff.sv` | 리셋, 하나 쓰고 읽기, 가득 참, 가득 찼을 때 쓰기 무시, 비움, 비었을 때 꺼내기 무시, 가득 참 해제, 동시 흐름 20개, 데이터가 있는 채로 다시 리셋(리셋 중 쓰기·꺼냄 요청이 있을 때 TC9, 없을 때 TC9b), 하나만 든 채로 기다림 (TC1 ~ TC10, TC9b). 도메인을 넘는 지연은 받아들인 에지 뒤 반대 도메인 상승 에지 수를 정확히 재어 3인지 본다 (0-2 4.4절, 7절 F7) | `WR_PERIOD`, `RD_PERIOD` (ns, 기본 10, 13) | 10/13, 13/10 |

- 근거와 기대값 : `docs/0-2_flow_test_design.md` 3 ~ 5절, 7절. TC마다 기대값을 TB 머리말과 TC 주석에 적었다.
- 두 TB 모두 포트만 쓰므로 같은 TB로 Vivado·Yosys 넷리스트를 시뮬레이션할 수 있다(GSR 100 ns를 기다림. async_fifo는 10 ns 클럭의 하강 에지와 겹치지 않게 101 ns).
- 모든 기다림이 정해진 클럭 수이거나 한도가 있어 DUT가 멈춰도 TB는 끝까지 돈다.
- `tb_mac_pipe.sv`는 감시 구간(TC1·TC4·TC9·TC15)에서 하강 에지마다 `acc_valid == 1'b0`을 확인한다. 횟수만 세면 X·Z가 지나간다.
- `tb_async_fifo.sv`는 도메인을 넘는 지연의 상승 에지 수를 정확히 잰다. 자극과 따로 도는 감시 블록(`rd_empty_fall_mon_proc`, `wr_full_fall_mon_proc`)이 받아들인 에지 시각 T 뒤 반대 도메인 하강 에지마다 깃발을 보고, 깃발이 바뀐 것을 처음 본 하강 에지에서 T 뒤 상승 에지 수가 3이어야 한다. 세는 방법은 TB의 `CROSS_LIMIT` 다음 주석에 적었다. `CROSS_LIMIT`(6)은 판정이 아니라 기다림의 안전 한도다. 반대 상승 에지가 T와 같은 시각이면 `$fatal`로 멈춘다.
- `wr_full` 해제 지연은 TC7에서 두 번 잰다 : 01을 꺼낸 뒤(TC7-1), 09로 다시 가득 찬 뒤 02를 꺼낸 뒤(TC7-2). 한 곳에서만 재면 위상에 따라 늦은 해제를 놓친다(아래 "건너는 지연을 정확히 잰 뒤의 결함 사본").
- 같은 도메인 안의 깃발(TC8-2, 마지막 꺼냄 뒤 `rd_empty`)과 리셋을 푼 뒤의 깃발(TC9-2)은 건너는 지연이 아니므로 첫 하강 에지에서 본다(`SAME_DOMAIN_LIMIT`, `RESET_FLAG_LIMIT` 1).

## 실행

도구는 PATH에 없으므로 전체 경로로 부른다. 작업 폴더는 Git 제외 폴더 `build/` 아래에 둔다. 아래는 저장소 루트에서 시작한다.

xsim (Vivado 2024.2) :

```
V=/tools/Xilinx/Vivado/2024.2/bin
mkdir -p build/tb02/xsim && cd build/tb02/xsim
$V/xvlog -sv --nolog ../../../rtl/core/mac_pipe.sv ../../../tb/tb_mac_pipe.sv
$V/xelab --nolog --timescale 1ns/1ps tb_mac_pipe -generic_top "MUL_STAGES=2" -s mac_m2
$V/xsim mac_m2 -runall --nolog

$V/xvlog -sv --nolog ../../../rtl/common/sync_2ff.sv ../../../rtl/common/async_fifo.sv ../../../tb/tb_async_fifo.sv
$V/xelab --nolog --timescale 1ns/1ps tb_async_fifo -generic_top "WR_PERIOD=13" -generic_top "RD_PERIOD=10" -s fifo_13_10
$V/xsim fifo_13_10 -runall --nolog
```

Verilator 5.055 :

```
VL=$HOME/tools/oss-cad-suite-20261211/oss-cad-suite/bin/verilator
$VL --lint-only -Wall --timing --top-module tb_mac_pipe ../../../rtl/core/mac_pipe.sv ../../../tb/tb_mac_pipe.sv
$VL --binary --timing --assert -GMUL_STAGES=2 --top-module tb_mac_pipe --Mdir obj_mac_m2 ../../../rtl/core/mac_pipe.sv ../../../tb/tb_mac_pipe.sv
./obj_mac_m2/Vtb_mac_pipe

$VL --binary --timing --assert -GWR_PERIOD=13 -GRD_PERIOD=10 --top-module tb_async_fifo --Mdir obj_fifo_13_10 ../../../rtl/common/sync_2ff.sv ../../../rtl/common/async_fifo.sv ../../../tb/tb_async_fifo.sv
./obj_fifo_13_10/Vtb_async_fifo
```

- 판정 : 끝에 `TEST PASS tb_… ` 줄이 하나 나오면 PASS다. FAIL이면 `TEST FAIL tb_… errors N` 줄과 TC별 `TCn FAIL : …` 메시지가 나온다.
- Verilator 실행 파일은 기본 설정에서 첫 `$error`에서 멈춘다. 끝까지 보려면 `+verilator+error+limit+100`을 붙인다.
- `--assert`는 Verilator 5.055의 기본값이지만 명시한다(판이 바뀌어도 TB의 `assert … else`가 꺼지지 않게).
- 범위 밖 parameter는 시작할 때 `$fatal`로 멈춘다 : `MUL_STAGES`가 1 ~ 3 밖, 두 클럭 주기가 서로 3배 이상(예 : 10/40). 기다리는 클럭 수 상수가 이 범위를 전제로 한다.
- `--lint-only -Wall`은 TB의 클럭 선언(`logic clk = 1'b0;`과 클럭 생성 블록의 대입)에 `PROCASSINIT` 경고를 낸다. 기존 TB 형식(`tb_r15_signed_mac.sv`도 같은 경고)에서 오는 것이다.

## 결함 사본 확인 (2026-12-14, 저장소 밖)

저장소 밖 확인용 구현을 사본으로 고쳐 두 TB를 맞대어 돌렸다(xsim). "보강 전"은 mac_pipe TC11 ~ TC15와 async_fifo TC9 ~ TC10을 더하기 전 판이다. 상태와 실패한 TC 이름만 적는다.

| 결함 사본 | 수 | 보강 전 | 보강 뒤 |
|---|---|---|---|
| mac_pipe 비트 교환 : `a_in`·`b_in`의 (3,5)·(4,6), `acc_out`의 (8,9) (8,13) (9,13) (10,11) (10,12) (11,12)와 15 ~ 24번 비트 쌍 45개 (MUL_STAGES 1) | 55 | 모두 PASS | 모두 FAIL (TC8, TC11, TC14) |
| mac_pipe 기능 결함 : 음수 쪽 포화, 되돌림 다음 덧셈 버림, `a_in`·`b_in`이 0인 항의 `acc_valid`, 곱이 0인 clear, 둘째 clear 무시, 무효 clear 기억, 빈 클럭의 `acc_out`, 리셋 때 살아남는 제어 지연 단(MUL_STAGES 2·3), 한 클럭 이른 `acc_valid` | 12 | 모두 PASS | 모두 FAIL (TC1, TC2, TC7, TC11 ~ TC15) |
| async_fifo 마지막 꺼내기에서 읽기 포인터가 안 움직임 | 2 (두 조합) | FAIL | FAIL (TC9·TC10이 더 걸림) |
| async_fifo 읽기 쪽이 `rd_rst`를 보지 않음 | 2 | PASS | 10/13 FAIL (TC9, TC10), 13/10 PASS |
| async_fifo 리셋 중 쓰기를 받아들임 | 2 | PASS | FAIL (TC9, TC10) |
| async_fifo 하나 남은 데이터가 기다리는 동안 바뀜 | 2 | PASS | FAIL (TC10) |
| async_fifo 동기화 1단 | 2 | PASS | PASS |

- 동기화 1단은 이 판의 TB가 못 보았다. 하한을 읽는 첫 하강 에지까지 반대 도메인 상승 에지가 0 ~ 1개뿐이고(두 조합에서 재 보았다), 1단 설계는 상승 에지 2개째에 바뀌므로 그때는 아직 안 바뀐 것으로 보인다. 2026-12-20에 건너는 지연을 상승 에지 수로 정확히 재도록 바꾼 뒤에는 잡는다(아래).
- 읽기 쪽이 `rd_rst`를 보지 않는 사본이 13/10에서 PASS인 까닭 : TC9는 리셋 중 `rd_en`을 '1'로 두는데, 그동안 남아 있던 읽기 포인터가 리셋된 쓰기 포인터를 따라잡아 리셋 뒤 상태가 맞아떨어진다. rd_clk이 빠른 조합에서만 따라잡을 만큼 상승 에지가 많다. 2026-12-20에 리셋 중 꺼내지 않는 TC9b를 더해 이 경우도 잡는다(아래).
- `acc_valid`가 X·Z가 되는 결함(리셋 때 살아남는 제어 지연 단)은 보강 전의 횟수 세기로는 지나갔고, 하강 에지마다 `acc_valid == 1'b0`을 확인하는 보강 뒤 TB가 TC1에서 잡았다.

## 건너는 지연을 정확히 잰 뒤의 결함 사본 (2026-12-20, 저장소 밖)

`tb_async_fifo.sv`가 건너는 지연을 받아들인 에지 뒤 반대 도메인 상승 에지 수로 재도록 바꾼 뒤(0-2 4.4절, 7절 F7), 저장소 밖 확인용 구현을 사본으로 고쳐 두 조합을 xsim과 Verilator에서 돌렸다. 아래 표는 TC9b와 TC7-2를 더한 지금 판의 결과다. 괄호 안은 실패한 TC와 TB가 센 상승 에지 수다(xsim 기준). Verilator는 첫 `$error`에서 멈추므로 첫 실패만 나온다.

| 결함 사본 | 10/13 | 13/10 |
|---|---|---|
| 정상 (확인용 구현 그대로) | PASS | PASS |
| 쓰기 쪽의 읽기 포인터 동기화 1단 | FAIL (TC7-1 TC7-2 : `wr_full` 2) | FAIL (TC7-1 TC7-2 : `wr_full` 2) |
| 읽기 쪽의 쓰기 포인터 동기화 1단 | FAIL (TC2 TC6 TC9 TC9b TC10 : `rd_empty` 2) | FAIL (TC2 TC6 TC9 TC9b TC10 : `rd_empty` 2) |
| 쓰기 그레이를 한 클럭 늦게 바꿈 (지금 이진 포인터에서 계산) | FAIL (TC2 TC6 TC9 TC9b : `rd_empty` 4) | FAIL (TC2 TC6 TC9 TC9b TC10 : `rd_empty` 4 ~ 5) |
| 읽기 그레이를 한 클럭 늦게 바꿈 | FAIL (TC7-1 TC7-2 : `wr_full` 4) | FAIL (TC7-2 : `wr_full` 4) |

- xsim과 Verilator의 판정은 모든 사본에서 같았다.
- 그레이를 한 클럭 늦게 바꾸면 지연이 받아들인 쪽 클럭 한 주기만큼 늘어난다. 그 한 주기 안에 반대 도메인 상승 에지가 없으면 센 수가 3 그대로다. 받아들인 쪽 클럭이 빠를 때 위상에 따라 그렇다. 쓰기 쪽은 `rd_empty`를 다섯 번 재서 두 조합 모두 잡는다(10/13의 TC10은 3). 읽기 쪽은 `wr_full`을 TC7-1 한 번만 재던 판에서 13/10을 놓쳤다(TC7-1은 3). TC7-2를 더한 뒤로는 13/10에서 TC7-2가 4로 세어 잡는다.
- TC7-2는 자극 순서와 시각을 바꾸지 않고 감시 블록만 한 번 더 돌린다. 그래서 다른 TC의 위상과 다른 결함 사본의 결과는 그대로다. 같은 잼을 TC5의 첫 꺼냄(11)에 두는 안도 돌려 보았는데, 13/10에서 TC7-1처럼 3으로 세어 이 결함을 잡지 못했다.
- 잡느냐는 위상에 달려 있다. rd_clk이 wr_clk보다 느린 조합(10/13)에서는 늘어난 rd_clk 한 주기 안에 wr_clk 상승 에지가 늘 있어 어디서 재도 잡는다. rd_clk이 빠른 조합에서는 두 곳이 모두 놓치는 위상에 걸릴 수 있다. 다른 주기 조합을 더하면 이 결함 사본을 다시 돌려 본다 [판단].

TC9b(B1, B2, B3을 써 둔 채로 리셋 중 `wr_en`·`rd_en` '0'으로 두 리셋을 다시 건다)를 더한 뒤 리셋 결함 사본을 같은 방법으로 돌렸다.

| 결함 사본 | 10/13 | 13/10 |
|---|---|---|
| 정상 (확인용 구현 그대로) | PASS | PASS |
| 읽기 쪽(포인터와 `rd_empty`)이 `rd_rst`를 보지 않음 (2026-12-14 사본과 같은 모양) | FAIL (TC9 TC9b TC10) | FAIL (TC9b TC10, TC9는 통과) |
| 읽기 쪽 포인터만 `rd_rst`를 보지 않음 | FAIL (TC9 TC9b TC10) | FAIL (TC9 TC9b TC10) |
| 쓰기 쪽(포인터와 `wr_full`)이 `wr_rst`를 보지 않음 | FAIL (TC9 TC9b TC10) | FAIL (TC9 TC9b TC10) |
| 쓰기 쪽 포인터만 `wr_rst`를 보지 않음 | FAIL (TC9 TC9b TC10) | FAIL (TC9 TC9b TC10) |

- xsim과 Verilator의 판정은 모든 사본에서 같았다. 사본의 포인터는 리셋 대신 시작 값으로만 0이다.
- TC9의 두 번째 리셋 동안 rd_rst '1'에서 받은 rd_clk 상승 에지는 13/10에서 9개, 10/13에서 7개였다(TB 사본에 세는 블록을 넣어 잼). 13/10에서는 그동안 남은 읽기 포인터가 리셋된 쓰기 포인터를 따라잡아 TC9가 통과하고, 리셋 중 꺼내지 않는 TC9b가 잡는다.

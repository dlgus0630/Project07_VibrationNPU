# 0-2 흐름 재검토 반영 결과 (2026-12-20)

상태 : 0-2 흐름(TB, 형식 검증, FPGA·ASIC 실행기, 흐름 시험 실행기) 재검토 항목 RV1 ~ RV11을 반영한 결과다. 다음 검토는 이 표에서 시작한다. 같은 날 이어서 반영한 후속(RV1·RV6·RV7)은 6절에 있다.

## 1. 무엇인가

- 작업자 RTL은 아직 없다. 시험은 저장소를 복제한 버리는 사본에 저장소 밖 확인용 구현(`formal/async_fifo/README.md` 4절, `formal/mac_pipe/README.md` 4절)을 붙여 돌렸다. 결함 사본도 그 구현을 고친 버리는 사본이다.
- 측정 수치(WNS, 여유, 사용량, 전력, 걸린 시간)는 적지 않는다. 판정과 개수만 적는다.
- 두 클럭 조합은 `WR_PERIOD/RD_PERIOD` ns로 적는다(10/13, 13/10).

## 2. 항목별 결과

| 항목 | 커밋 | 완료 기준 결과 | [미확인]·[판단]을 확인한 결과 |
|---|---|---|---|
| RV1 | 21a8694 | PASS. 0-2 4.4절에 "받아들인 에지 뒤 반대 도메인 3번째 상승 에지"가 적혀 있고 `[판단]`이 없다. 7절에 F7 행이 있다. 10/13·13/10에서 xsim·Verilator 모두 `TEST PASS`. 동기화 1단 두 가지와 그레이 늦게 바꿈 결함 사본이 두 조합 모두 FAIL(3.1절). `TCn FAIL` 메시지가 센 상승 에지 수를 찍는다. TC8-2·TC9-2 한도는 1 | [판단] 같은 도메인·리셋 해제 한도 권장 값 1 : 확인용 구현이 두 조합, 두 시뮬레이터에서 1로 PASS해 1로 두었다(`SAME_DOMAIN_LIMIT`, `RESET_FLAG_LIMIT`) |
| RV2 | baba9c6 | PASS. TC9 뒤에 TC9b(세 개를 써 둔 채 `wr_en`·`rd_en` '0'으로 다시 리셋)를 넣었다. 읽기 쪽·쓰기 쪽이 리셋을 보지 않는 결함 사본이 두 조합 모두 FAIL(3.2절). `formal/async_fifo/README.md` 4.3절에 두 행 | 손계산과 시뮬레이션의 rd_clk 수 비교는 4절 |
| RV3 | 965a7a3, 3b17610 | PASS. 이름을 틀리게 넘긴 실행은 PASS가 아니다 : xsim `-generic_top MUL_STAGE=2` ERROR, Verilator `-GMUL_STAGE=2` ERROR, `WR_PERIODS` 오타는 두 시뮬레이터 모두 ERROR, 넷리스트 시뮬레이션에 `MUL_STAGE=2`를 넘기면 ERROR(generic 없이 돌리면 TC2 FAIL), FPGA는 `MUL_STAGE=2`로 합성한 로그를 판정 함수에 넣으면 ERROR. 정상 조합(MUL_STAGES 1 ~ 3, 10/13·13/10, FPGA ms1 ~ ms3)은 PASS | [미확인] 합성 로그 문구 : `Parameter MUL_STAGES bound to: 32'b00000000000000000000000000000010` (값을 32비트 2진으로 찍는다). 이름이 틀리면 이 줄 대신 `WARNING: [Synth 8-3301] Unused top level parameter/generic MUL_STAGE`만 나오고 기본값으로 합성된다. `flow/fpga/README.md` 3절에 적었다 |
| RV4 | a17f7a8 | PASS. `docs/sv_subset.md` R11 ~ R13의 sby 밖 일곱 칸이 "—"이고 표 아래 각주가 있다. `docs/evidence/sv_matrix_2026-12-13/README.md`의 같은 칸에도 각주. 실행 결과 JSON은 그대로 | 없음 |
| RV5 | 05d2be2, 206adef | PASS. 1(필수) : xdc 머리말과 FPGA README 1절 문장을 고쳤다. 2(권장) : 했다. ASIC sdc와 같은 비율의 입출력 지연을 넣었고, `report_timing -to [get_ports rd_data*]`에 읽기 주소 → 메모리 → `rd_data` 경로가 여유 값과 함께 나온다(여유 양수). 판정 기준은 바뀌지 않아 `async_fifo_problems`는 그대로이고, FPGA README 3절은 예상 경고 목록만 고쳤다 | [미확인] 경로 그룹 : 두 경로 모두 `rd_clk` 그룹이다. 읽기 주소(`rd_clk`) → 메모리 → `rd_data`는 `rd_clk` 한 주기가 요구 시간이다. 메모리 셀(쓰기 클럭 `wr_clk`) → `rd_data`는 `wr_clk` → `rd_clk` `set_max_delay -datapath_only` 10 ns가 요구 시간이다. 둘 다 `rd_clk` 출력 지연 1.6 ns를 뺀다. TIMING-18은 "mac_pipe만"이 되지 않았다 : async_fifo에 `rd_data`의 `wr_clk` 기준 출력 지연 없음이 남는다(FPGA README 3절) |
| RV6 | df14760 | PASS. 정상 구현에서 C1 ~ C5가 모두 Reached이고 depth 60 안이다(depth를 올리지 않음). "깊이 - 1에서 full"은 C4 Unreached, "full 고착"은 C5 Unreached로 cover FAIL. 4.3절에 두 행 | 없음 |
| RV7 | de5876c | PASS. `RESULT gray_cells wr 4 rd 4`. `route_bus_skew.rpt` 두 제약 모두 Endpoints 4이고, CDC-6 행이 방향마다 `wr_ptr_gray_reg[3:0]`·`rd_ptr_gray_reg[3:0]`에서 첫 동기화 단 `[3:0]`으로 간다 | [판단] "합쳐지면 일부 비트만 묶는다" : 맞았다. `-keep_equivalent_registers` 없이는 두 방향 모두 그레이 맨 위 비트가 이진 맨 위 비트와 합쳐져 셀 3개, Endpoints 3, 맨 위 비트는 CDC-3 행이었고, 그때의 기준 다섯 가지는 모두 통과했다. 이 흐름의 async_fifo 합성에만 `-keep_equivalent_registers`를 붙였고, 그레이 셀 수·끝점 수·CDC-6 비트를 기준 6 ~ 8로 더했다 |
| RV8 | 40432e9 | 이번 묶음보다 먼저 반영했다. 이번에는 `run_asic.py`에 RV9의 입력 파일 재확인만 더했고, `selftest_run_asic.py` 전체(45건)가 OK | 이번에 다시 보지 않음 |
| RV9 | 0860d3f | PASS. 가짜 입력 자체 시험 : `selftest_run_flow02.py` A(CDC 규칙 줄 0 → ERROR), B(버스 스큐 Slack `nan`·`inf`·음수·숫자 아님 → 문제), C(실행 중 바뀐 입력 파일 → 모든 작업 ERROR), `selftest_run_asic.py` F(실행 중 바뀐 입력 파일 → ERROR). 모두 OK | 없음 |
| RV10 | 3757591 | PASS, 단 셋째 기준은 다른 파일로 확인. 범위 밖 parameter : MUL_STAGES 0은 두 시뮬레이터 모두 확인용 구현의 배열 크기 0 때문에 컴파일 ERROR(TB의 `$fatal`까지 가지 않음), MUL_STAGES 4는 xsim에서 `$fatal`로 FAIL, 10/40은 두 시뮬레이터 모두 `$fatal`로 FAIL. 정상 조합은 그대로 PASS. `--assert` : `verilator_build.log`에는 명령 줄이 남지 않는다(`flow/common/sim_runner.py`가 명령을 쓰지 않음). 그래서 빌드 폴더의 Verilator 파일 기록(`V<최상위>__verFiles.dat`)의 명령 줄에서 `--assert`를 확인했다 | 없음 |
| RV11 | — | 건너뜀. 조건부 항목이다 : 작업자 RTL에서 mac_pipe prove가 UNKNOWN일 때만 한다. 작업자 RTL이 아직 없다 | — |

전체 실행 : de5876c의 저장소 사본에 확인용 구현을 붙여 `python3 -B flow/flow02/run_flow02.py`를 인수 없이 한 번 돌렸다. 29개 작업이 모두 PASS이고 종료 코드 0이다. async_fifo의 TB·넷리스트 PASS 줄에 TC9b가 들어 있고, `fpga_async_fifo`는 FPGA 기준 여덟 가지를 모두 통과했다. 실행 중 입력 파일 변경은 없었다.

## 3. 결함 사본

xsim과 Verilator의 판정은 모든 사본에서 같았다. Verilator는 첫 assert 실패에서 멈추므로 FAIL한 TC 목록은 xsim 기준이다.

### 3.1 RV1 건너는 지연

표는 TC9b와 RV1 후속의 TC7-2를 더한 TB의 결과다. TC7-1은 01을 꺼낸 뒤, TC7-2는 09로 다시 가득 찬 뒤 02를 꺼낸 뒤의 `wr_full` 해제 지연이다.

| 결함 | 10/13 | 13/10 | 센 상승 에지 수 (기대 3) |
|---|---|---|---|
| 쓰기 쪽의 읽기 포인터 동기화 1단 | 검출 (TC7-1 TC7-2) | 검출 (TC7-1 TC7-2) | 두 조합 모두 2 |
| 읽기 쪽의 쓰기 포인터 동기화 1단 | 검출 (TC2 TC6 TC9 TC9b TC10) | 검출 (TC2 TC6 TC9 TC9b TC10) | 두 조합 모두 2 |
| 쓰기 쪽 그레이 포인터를 한 클럭 늦게 바꿈 | 검출 (TC2 TC6 TC9 TC9b) | 검출 (TC2 TC6 TC9 TC9b TC10) | 10/13 : 4 (TC10은 3), 13/10 : 4 ~ 5 |
| 읽기 쪽 그레이 포인터를 한 클럭 늦게 바꿈 (더 해 본 사본) | 검출 (TC7-1 TC7-2) | 검출 (TC7-2) | 10/13 : 4, 13/10 : TC7-1 3, TC7-2 4 |

- 마지막 사본은 `wr_full`이 내려가는 지연만 바뀐다. RV1 반영 때(21a8694)는 그 지연을 TC7-1 한 곳에서만 재서 13/10에서 미검출이었다. TC7-1의 위상에서는 늦어진 변화도 3번째 상승 에지에 들어왔다. 후속으로 TC7-2를 더한 뒤 두 조합 모두 검출이다.

### 3.2 RV2 다시 거는 리셋

| 결함 | 10/13 | 13/10 |
|---|---|---|
| 읽기 쪽(포인터와 `rd_empty`)이 `rd_rst`를 보지 않음 | 검출 (TC9 TC9b TC10) | 검출 (TC9b TC10). TC9는 통과 (리셋 중 꺼냄에 가려짐) |
| 읽기 쪽 포인터만 `rd_rst`를 보지 않음 | 검출 (TC9 TC9b TC10) | 검출 (TC9 TC9b TC10) |
| 쓰기 쪽(포인터와 `wr_full`)이 `wr_rst`를 보지 않음 | 검출 (TC9 TC9b TC10) | 검출 (TC9 TC9b TC10) |
| 쓰기 쪽 포인터만 `wr_rst`를 보지 않음 | 검출 (TC9 TC9b TC10) | 검출 (TC9 TC9b TC10) |

### 3.3 RV6 cover

형식 검증은 두 클럭을 서로 무관하게 움직이므로 클럭 조합이 없다. TB 열은 두 조합의 결과다.

| 결함 | cover | TB 10/13 | TB 13/10 |
|---|---|---|---|
| 깊이 - 1에서 full | 검출 (C4 Unreached) | 검출 (TC3 TC5 TC7) | 검출 (TC3 TC5 TC7) |
| 한 번 가득 차면 `wr_full`이 풀리지 않음 | 검출 (C5 Unreached) | 검출 (TC6 TC7) | 검출 (TC6 TC7) |

## 4. RV2 손계산과 시뮬레이션

리셋 동안(`rd_rst` '1') 들어온 rd_clk 상승 에지 수를 TB 사본에 감시 블록을 더해 셌다.

| 조합 | 손계산 | TC9 리셋 | TC9b 리셋 |
|---|---|---|---|
| 13/10 | 약 11 | 9 | 11 |
| 10/13 | 약 8 ~ 9 | 7 | 7 |

- 수는 손계산보다 작지만 결론은 같다. 13/10에서는 손계산의 설명(리셋 중 꺼냄으로 포인터가 0으로 돌아와 가려짐)대로 TC9가 통과했고(3.2절 첫 행), 10/13에서는 TC9가 잡았다.
- TC9b는 리셋 중 `rd_en`이 '0'이라 이 수와 상관없이 잡는다.

## 5. 남은 점

- 3.1절 마지막 사본(읽기 쪽 그레이 늦게 바꿈)은 RV1 반영 때 13/10에서 잡히지 않았다. `wr_full`이 내려가는 지연을 재는 곳이 TC7 한 곳뿐이었다. 6절에서 TC7-2를 더해 잡는다.
- 0-2 설계 문서 5절에는 F7 앞의 설명이 남아 있다 : 표의 "동기화 단 수와 ASYNC_REG는 형식 검증과 TB가 보지 못한다", 아래 목록의 "도메인을 건너는 클럭 수 2 ~ 4", "동기화 1단은 형식 검증과 TB로는 보이지 않고". 이번에는 4.4절과 7절만 고쳤고, 나머지는 6절에서 고쳤다.
- FPGA async_fifo의 TIMING-18(`rd_data`의 `wr_clk` 기준)과 XDCH-2는 예상 경고로 두었다(FPGA README 3절).
- RV11은 작업자 RTL이 생긴 뒤 한다.

## 6. 후속 (2026-12-20)

5절의 남은 점 가운데 첫째·둘째와, RV6(전용 cover가 없는 단언)·RV7(`-keep_equivalent_registers`가 걸리는 범위)에서 이어진 점을 반영했다. 시험은 1절과 같이 저장소를 복제한 버리는 사본에 확인용 구현을 붙여 돌렸다. 측정 수치는 적지 않는다.

| 항목 | 커밋 | 완료 기준 결과 |
|---|---|---|
| RV1 후속 : `wr_full` 해제 지연을 한 곳 더 잼 | 8302530 | PASS. 새 TC를 만들지 않고 TC7에 TC7-2를 더했다(09로 다시 가득 찬 뒤 02를 꺼낸 에지 뒤 wr_clk 상승 에지 수가 3). 까닭 : TC7이 이미 가득 참 해제를 다루고, 02 … 09를 꺼내는 흐름이 가득 찬 상태에서 시작하므로 시작 신호 두 줄과 확인 하나로 끝난다. 자극 순서와 시각이 바뀌지 않아 다른 TC의 위상과, 앞 결함 사본에서 다른 TC가 낸 결과가 그대로다. 확인용 구현은 10/13·13/10에서 xsim·Verilator 모두 `TEST PASS`이고, 같은 TB로 FPGA 넷리스트 시뮬레이션 두 조합도 `TEST PASS`. 읽기 쪽 그레이를 한 클럭 늦게 바꾼 사본이 두 조합 모두 FAIL이고, RV1의 다른 세 사본과 RV2의 네 사본도 두 조합·두 시뮬레이터 모두 FAIL이다(3.1절, 3.2절) |
| RV1 후속 : 0-2 문서 문장 | 18e8e15 | PASS. 5절 표 "CDC 구조 검사"(동기화 단이 모자라면 TB가 건너는 지연으로 잡고, ASYNC_REG는 `report_cdc`로만 봄), 5.1절 "도메인을 건너는 클럭 수 2 ~ 4"를 F7로, 5.1절 "동기화 1단은 … TB로는 보이지 않고" 뒤에 F7로 바꾼 뒤의 결과, 1절 CDC 구조에 그레이 셀 수·버스 스큐 끝점 수·CDC-6 비트 기준(`flow/flow02/README.md` 2절 기준 6 ~ 8과 같은 문구). 같은 5.1절 다음 항목("동기화 1단과 13/10의 읽기 쪽 재리셋 잔류")에도 같은 뜻을 덧붙였다. 6절은 고치지 않음 |
| RV6 후속 : 전용 cover | 750cb46 | PASS. mac_pipe C4(결과가 나온 다음 클럭에 결과 없음, P3의 전제), async_fifo C6·C7(P3의 전제 아래 쓰기·읽기 그레이가 실제로 바뀜)을 더했다. 다른 단언은 기존 cover가 전제를 덮는 까닭을 두 README 1절에 적었다. 확인용 구현에서 새 cover가 모두 Reached(mac_pipe C4 6·7·8단계, async_fifo C6 8단계·C7 15단계)이고 prove는 mac_pipe m1 ~ m3, async_fifo 모두 PASS. 아래 결함 사본에서 새 cover가 Unreached |
| RV7 후속 : FPGA README | 11b6da8 | PASS. 3절에 옵션이 async_fifo 합성 전체에 걸려 플립플롭 수가 기본 합성과 다를 수 있다는 것과, 빼면 그레이 맨 위 비트가 이진 맨 위 비트와 합쳐져 그레이 셀 수 기준에 맞지 않는다는 까닭을 적음. 수치 없음. 0-2 문서 6절은 고치지 않음 |

### 6.1 결함 사본

| 결함 | prove | cover | TB 10/13 | TB 13/10 |
|---|---|---|---|---|
| 읽기 쪽 그레이 포인터를 한 클럭 늦게 바꿈 | 돌리지 않음 | 돌리지 않음 | 검출 (TC7-1 TC7-2) | 검출 (TC7-2) |
| 쓰기 쪽 그레이 포인터가 리셋 값에 멈춤 | 미검출 (PASS) | 검출 (C2 C3 C5 C6 C7 Unreached) | 검출 (TC2 TC3 TC5 ~ TC10, TC9b) | 검출 (같음) |
| 읽기 쪽 그레이 포인터가 리셋 값에 멈춤 | 미검출 (PASS) | 검출 (C5 C7 Unreached) | 검출 (TC3 TC5 ~ TC8) | 검출 (같음) |
| mac_pipe : 결과가 한 번 나오면 `acc_valid`가 리셋 전까지 '1' | 검출 (P1, m1 ~ m3) | 검출 (C4만 Unreached, m1 ~ m3) | 검출 (MUL_STAGES 1 ~ 3 xsim, TC2 TC4 TC6 TC7 TC8 TC11 TC12) | — |

- mac_pipe는 클럭이 하나라 TB 열은 MUL_STAGES 1 ~ 3 결과 하나다.
- 그레이 포인터가 멈춘 두 사본은 단언을 모두 지키므로 prove가 PASS다. 새 cover C6·C7에 닿지 않아 cover 작업이 FAIL이 되어 잡힌다.
- RV1의 다른 세 사본과 RV2의 네 사본은 지금 TB로 다시 돌렸고, 결과는 3.1절·3.2절 표와 같다. xsim과 Verilator의 판정은 모든 사본에서 같았다.
- TC7-2 대신 TC5의 첫 꺼냄(11)에서 재는 안도 돌려 보았는데, 13/10에서 TC7-1처럼 3으로 세어 읽기 쪽 그레이 늦게 바꿈을 잡지 못했다.

### 6.2 남은 점

- 읽기 쪽 그레이 늦게 바꿈을 잡느냐는 위상에 달려 있다. rd_clk이 wr_clk보다 느리면 어디서 재도 잡지만, rd_clk이 빠른 조합에서는 TC7-1·TC7-2가 모두 놓치는 위상에 걸릴 수 있다. 주기 조합을 더하면 이 사본을 다시 돌린다 [판단].
- 5절의 셋째(TIMING-18·XDCH-2 예상 경고)와 넷째(RV11)는 그대로다.

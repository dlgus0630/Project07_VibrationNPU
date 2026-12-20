# async_fifo 형식 검증

상태 : 준비 (2026-12-14). 작업자의 RTL `rtl/common/async_fifo.sv`·`sync_2ff.sv`가 아직 없어 **실제 증명 결과는 없다**. 저장소 밖에서 포트만 있는 스텁, 확인용 구현, 확인용 구현의 결함 사본에 붙여 검사 모듈의 판단을 확인했다(4절).

## 1. 무엇을 증명하나

검사 모듈 `async_fifo_checker.sv`를 `async_fifo_bind.sv`로 async_fifo 안에 붙인다(R13 방식). 두 파일은 내용 전체가 `` `ifdef FORMAL`` 안이다. 속성은 즉시 `assert` + `$past` + `past_valid`로 쓴다(R11·R12 규칙).

| 번호 | 내용 | 방식 | 깊이 | cover |
|---|---|---|---|---|
| A1 ~ A3 | 가정 : 시작 상태에서 두 리셋 '1'. 각 리셋은 반대 도메인이 리셋 에지를 하나 받은 뒤 자기 도메인이 리셋 에지 2개를 더 받아야 풀림. 풀린 리셋은 다시 걸리지 않음 | `assume` (전역 단계마다) | — | — |
| P1 | 넘침 없음 : 받아들인 쓰기 수 − 꺼낸 수 ≤ 2^ADDR_W | 두 도메인 카운터(폭 ADDR_W + 2)의 차, 조합 `assert` | prove, ADDR_W 2 | C1 wr_full '1' 도달, C4 깊이만큼 받아들임, C5 가득 찬 것을 본 뒤 다시 쓰기를 받아들임 |
| P2 | 빈 읽기 없음 : 받아들인 쓰기 수 − 꺼낸 수 ≥ 0 | 같은 차의 부호 비트, 조합 `assert` | prove, ADDR_W 2 | C2 가득 찬 뒤 모두 꺼내 rd_empty '1' |
| P3 | 그레이 포인터는 자기 클럭 에지마다 최대 1비트 바뀜 (리셋 에지 제외) | 도메인 클럭 블록, 앞 에지 값과의 XOR에 `$onehot0` | prove, ADDR_W 2 | C6 쓰기 쪽 그레이가 바뀜, C7 읽기 쪽 그레이가 바뀜 (2026-12-20) |
| P4 | 순서와 값 : 고른 순번 chosen번째로 쓴 데이터가 chosen번째 꺼낼 때 rd_data로 나옴 | chosen은 리셋·initial 없이 자기 값을 유지하는 레지스터(시작값 자유) | prove, ADDR_W 2 | C3 chosen번째 데이터를 꺼냄 |

- prove : `async_fifo_prove.sby`, `multiclock on`, 엔진 `abc pdr`. 2026-12-13 두 클럭 사전 확인에서 `smtbmc` prove는 참 속성의 귀납이 막혀 UNKNOWN이었고 `abc pdr`은 참 PASS·거짓 FAIL로 맞았다. pdr은 깊이 제한 없이 증명한다.
- cover : `async_fifo_cover.sby`, 같은 설정, 엔진 `smtbmc yices`, depth 60(전역 단계 수).
- 단언마다 cover를 대조했다(2026-12-20). P1의 전제(차가 음수가 아님)는 정상 설계에서 늘 참이라, 경계에 닿는지를 본다 : `wr_full`(C1), 깊이만큼 받아들임(C4), 가득 찬 뒤 다시 받아들인 쓰기(C5). P2는 조건 없는 단언이고, 가득 찬 뒤 모두 꺼내 차가 0으로 돌아오는 경계를 C2가 본다. P3의 전제(앞 에지가 리셋 에지가 아님)는 그레이 포인터가 멈춰 있어도 참이므로, 그 전제 아래 그레이가 실제로 바뀌는 에지를 방향마다 C6·C7로 본다. P4의 전제(chosen번째 꺼냄)는 C3과 같은 식이다.
- chosen을 `(* anyconst *)` 속성으로 만들면 slang 앞단에서 상수가 되지 않는다(단계마다 바뀌는 자유 입력이 되어 "chosen이 바뀌지 않음" 참 속성이 FAIL). `$anyconst`는 slang이 `unknown system name`으로 거부한다. 그래서 자기 값을 유지하는 레지스터를 쓴다(2026-12-13 저장소 밖 사전 확인).

## 2. 깊이를 줄인 까닭

증명은 `read_slang -G ADDR_W=2`(깊이 4)로 읽는다. 기본값 3(깊이 8)과 같은 RTL 코드를 parameter만 바꿔 쓰므로, 포인터 증가, 이진 → 그레이 변환, 2단 동기화, full·empty 비교가 모두 같은 식에 폭만 다르다. 검사 모듈도 ADDR_W에 맞춰 폭을 정한다.

ADDR_W 2는 그 식들의 모든 부분이 남는 가장 작은 값이다. 포인터가 3비트라 그레이 full 비교의 "위 2비트 반전, 나머지 같음"에서 "나머지"가 1비트 남는다(ADDR_W 1이면 포인터가 2비트라 "두 비트 모두 반전"이 되어 깊이 8의 식과 모양이 달라진다). 변환식을 `b ^ (b >> 2)`로 잘못 쓰면(MV8) 3비트에서도 연속한 두 값 사이에 2비트가 바뀐다(예 : 001 → 010).

깊이 8 그대로의 증명이 필요하면 `-G ADDR_W=2`를 빼고 돌린다(시간이 늘어난다, [미확인]).

데이터 폭은 줄이지 않는다(DATA_W 기본값 8). 확인용 구현에서 prove는 874초 걸렸고, 같은 구현을 `-G DATA_W=1`로 읽으면 105초였다(4.2절). 데이터 폭이 영향을 주는 속성은 P4뿐이므로 늘어난 시간은 대부분 P4 몫이라고 본다 [판단]. DATA_W 1의 증명이 8비트를 대신하려면 각 데이터 비트가 다른 비트와 섞이지 않고 따로 지나가며, 제어(포인터·full·empty)가 데이터 값을 보지 않아야 한다. 이 조건은 RTL을 읽어야 확인되므로 저장소의 설정은 8비트로 둔다. DATA_W 1은 RTL을 고치는 동안 빨리 다시 돌려 볼 때만 쓴다.

## 3. 실행

OSS CAD Suite는 PATH에 없으므로 앞에 붙인다. sby는 `.sby` 파일 옆에 작업 폴더를 만들므로 `-d`로 Git 제외 폴더 `build/` 아래에 둔다.

```
export PATH=$HOME/tools/oss-cad-suite-20261211/oss-cad-suite/bin:$PATH
cd formal/async_fifo
sby -f -d ../../build/formal/async_fifo_prove async_fifo_prove.sby
sby -f -d ../../build/formal/async_fifo_cover async_fifo_cover.sby
```

기대 : prove는 `DONE (PASS, rc=0)`, cover는 C1 ~ C7이 모두 `Reached cover statement`이고 `DONE (PASS, rc=0)`. 확인용 구현에서 prove는 약 15분, cover는 1초 안에 끝났다(4.2절).

## 4. 확인 (저장소 밖)

작업자 RTL 대신 저장소 밖 파일에 붙였다. 확인용 구현은 검사 모듈과 TB를 맞대어 보려고 만든 것이고 저장소에 넣지 않는다. 결과는 검사 모듈과 TB의 판단을 말할 뿐, 작업자 RTL의 옳고 그름은 작업자 RTL로 확인한다.

### 4.1 스텁 (2026-12-13)

포트와 상수 출력만 있는 스텁(rd_empty '1', wr_full '0', rd_data 0, 그레이 포인터 0)에 붙였다. 결과는 검사 모듈이 읽히고 속성이 터진다는 것만 말한다.

| 작업 | 결과 |
|---|---|
| prove, 스텁 | P1 FAIL (14단계, 쓰기 5개를 받고 꺼냄 0개 : 깊이 4 초과) |
| prove, 상수만 바꾼 스텁 (wr_full '1', rd_empty '0') | P2 FAIL (7단계) |
| prove, 상수만 바꾼 스텁 (rd_empty '0') + P1·P2를 뺀 검사 모듈 사본 | P4 FAIL (8단계, chosen 0번째 쓰기 0x40, 꺼낼 때 rd_data 0) |
| prove, 검사 모듈만 최상위 + P1·P2·P4를 뺀 사본 | P3 FAIL (rd_ptr_gray 0 → 5) |
| cover, 스텁 | C1 ~ C3 모두 Unreached (스텁이 가득 차거나 꺼내지 않으므로 맞음) |

### 4.2 확인용 구현 (2026-12-14)

설계 문서 4절의 구조(이진·그레이 포인터, 2단 동기화, 다음 포인터로 full·empty 판정, show-ahead 조합 읽기)를 따른 구현이다.

| 작업 | 결과 |
|---|---|
| prove (DATA_W 8, ADDR_W 2) | PASS, 874초 |
| prove (DATA_W 1, ADDR_W 2) | PASS, 105초 (아래 결함 사본 증명과 함께 돌림) |
| cover | C1 12단계, C3 13단계, C2 19단계에서 도달, 1초 안 |
| cover, C6·C7을 더한 뒤 (2026-12-20) | C1 ~ C7 모두 도달 : C6 8단계, C1·C4 12단계, C3 13단계, C7 15단계, C5 18단계, C2 19단계 |
| prove, C6·C7을 더한 뒤 (2026-12-20) | PASS |
| TB `tb_async_fifo.sv` | 클럭 10/13 ns, 13/10 ns 모두 xsim과 Verilator에서 `TEST PASS` (TC1 ~ TC8) |
| Verilator `--lint-only -Wall -DFORMAL` (확인용 구현 + 검사 모듈 + bind) | 경고 0 |
| 동기화기를 `sync_2ff.sv`로 나눈 같은 구현 (0-2 설계 문서 7절 F6 반영 뒤 저장소의 prove·cover 설정 그대로) | prove PASS 874초, cover C1 ~ C3 같은 단계(12·13·19)에서 도달, TB 두 클럭 비율 xsim·Verilator `TEST PASS` |

### 4.3 결함 사본 (2026-12-14)

확인용 구현에 결함을 하나씩 넣은 사본이다. 형식 검증은 저장소의 prove 설정 그대로(DATA_W 8, ADDR_W 2), TB는 두 클럭 비율 모두 같은 결과였다.

| 결함 | 형식 검증 (prove) | TB |
|---|---|---|
| MV7 : full 판정에서 맨 위 비트만 반전 (이진 포인터식 비교) | P1 FAIL (14단계) | FAIL (TC3 TC4 TC5 TC7) |
| MV8 : 쓰기 그레이 변환을 `b ^ (b >> 2)`로 | P3 FAIL (쓰기 쪽, 10단계) | FAIL (TC3 ~ TC8) |
| full을 다음 포인터 대신 지금 포인터로 판정 (한 클럭 늦게 걸림) | P1 FAIL (15단계) | FAIL (TC3 TC4 TC5 TC7) |
| empty를 지금 포인터로 판정 (한 클럭 늦게 걸림) | P2 FAIL (16단계) | FAIL (TC2 TC5 TC6 TC7 TC8) |
| rd_data를 레지스터로 냄 (show-ahead가 아님) | P4 FAIL (20단계) | FAIL (TC5 TC7 TC8) |
| wr_full이어도 쓰기를 받음 | P1 FAIL (16단계) | FAIL (TC4 TC5) |
| 쓰기 쪽 읽기 포인터 동기화를 1단으로 | PASS (950초) | FAIL (TC7, `wr_full`이 받아들인 에지 뒤 wr_clk 상승 에지 2개째에 내려감. 2026-12-20 지연 측정을 바꾼 뒤. 그 전 TB는 PASS) |
| 읽기 쪽(포인터와 `rd_empty`)이 `rd_rst`를 보지 않음 (2026-12-20 추가) | 돌리지 않음 (A3 : 풀린 리셋은 다시 걸리지 않는다고 가정하므로 다시 거는 리셋은 TB만 본다) | FAIL (10/13 TC9 TC9b TC10, 13/10 TC9b TC10) |
| 쓰기 쪽(포인터와 `wr_full`)이 `wr_rst`를 보지 않음 (2026-12-20 추가) | 돌리지 않음 (같은 까닭) | FAIL (두 조합 TC9 TC9b TC10) |
| 깊이 - 1에서 full (2026-12-20 추가) | prove는 돌리지 않음. cover C4(깊이만큼 받아들임) Unreached로 FAIL | FAIL (두 조합 TC3 TC5 TC7) |
| 한 번 가득 차면 `wr_full`이 풀리지 않음 (2026-12-20 추가) | prove는 돌리지 않음. cover C5(가득 찬 것을 본 뒤 다시 쓰기를 받아들임) Unreached로 FAIL | FAIL (두 조합 TC6 TC7) |
| 쓰기 쪽 그레이 포인터가 리셋 값에 멈춤 (2026-12-20 추가) | prove PASS. cover C2 C3 C5 C6 C7 Unreached로 FAIL | FAIL (두 조합 TC2 TC3 TC5 ~ TC10, TC9b) |
| 읽기 쪽 그레이 포인터가 리셋 값에 멈춤 (2026-12-20 추가) | prove PASS. cover C5 C7 Unreached로 FAIL | FAIL (두 조합 TC3 TC5 ~ TC8) |

- 동기화 1단 결함을 뺀 여섯 결함을 형식 검증과 TB가 모두 잡았다. MV7·MV8에서 실패한 속성은 앞서 적어 둔 예상(MV7 P1, MV8 P3)과 같다.
- C4·C5는 2026-12-20에 더했다. 위 두 결함(깊이 - 1에서 full, `wr_full` 고착)은 넘침도 빈 읽기도 없어 P1 ~ P4가 막지 않고, C1 ~ C3에도 닿는다. 정상 확인용 구현에서는 C1 ~ C5가 모두 depth 60 안에 닿았다.
- C6·C7도 2026-12-20에 더했다. 그레이 포인터 레지스터가 멈추면 바뀌는 비트가 없어 P3이 늘 지켜지고, 넘침·빈 읽기·순서도 깨지지 않아 prove가 PASS다(마지막 두 행). 그 방향의 C6이나 C7은 닿지 않아 cover가 FAIL이다. 쓰기 쪽이 멈추면 읽기 쪽에 데이터가 넘어가지 않아 C2·C3·C5도 닿지 않고, 읽기 쪽이 멈추면 쓰기 쪽이 꺼냄을 보지 못해 C5도 닿지 않는다. 정상 확인용 구현에서는 C1 ~ C7이 모두 depth 60 안에 닿았다(4.2절). C6·C7을 더한 검사 모듈도 Verilator `--lint-only -Wall -DFORMAL` 경고 0이다.
- 동기화 단 수는 기능 결과를 바꾸지 않는다. 형식 검증과 시뮬레이션에는 준안정 상태가 없어서, 1단이면 포인터가 한 클럭 빨리 건너갈 뿐 full·empty는 여전히 맞다. 이 결함은 TB의 지연 측정과 CDC 보고서가 함께 본다. TB는 받아들인 에지 뒤 반대 도메인 상승 에지 수가 정확히 3인지 재므로(0-2 설계 문서 7절 F7) 1단이면 2로 세어 FAIL이다(`tb/README.md`).
- 같은 두 구현에 동기화 레지스터 4개(`ASYNC_REG`)를 붙여 Vivado 2024.2 `report_cdc`(xc7z020clg400-1, out_of_context, 두 클럭 비동기 묶음)를 돌렸다. 확인용 구현은 두 방향 모두 끝점 4개가 Safe(CDC-3 Info, CDC-6 Warning)이고 Critical이 없었다. 동기화 1단 사본은 rd_clk → wr_clk 방향 끝점 8개가 Unknown(CDC-1, CDC-4 Critical)이고, `report_methodology`에 TIMING-9(Unknown CDC Logic)가 1건 더해졌다.
- CDC-6(여러 비트를 동기화)은 그레이 포인터 버스라서 나오는 Warning이다. 그레이 코드라 한 번에 한 비트만 바뀌는 것은 P3이 증명한다 [판단].

## 5. 남은 일

- 작업자 RTL이 생기면 prove와 cover를 돌려 결과를 여기에 적는다.
- 뮤테이션 MV7, MV8은 작업자 RTL의 저장소 밖 사본에서 다시 돌린다. 확인용 구현에서는 MV7이 P1, MV8이 P3으로 FAIL했다(4.3절).
- 동기화 1단 결함은 형식 검증으로는 잡히지 않고 TB의 지연 측정과 `report_cdc`가 잡는다. 판정 기준은 0-2 설계 문서 1절(CDC 구조)에, ASYNC_REG를 붙이는 곳은 7절 F6(승인 전)에 적었다.
- A2는 동기화 레지스터를 리셋하는 설계와 하지 않는 설계를 모두 덮도록 정했다. 증명이 리셋 순서 때문에 FAIL하면 반례의 리셋 구간부터 본다.

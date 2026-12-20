# mac_pipe 형식 검증

상태 : 준비 (2026-12-14). 작업자의 RTL `rtl/core/mac_pipe.sv`가 아직 없어 **실제 증명 결과는 없다**. 저장소 밖에서 상수 스텁과 확인용 구현에 붙여, 검사 모듈이 맞는 설계를 통과시키고 틀린 설계를 잡는지 확인했다(4절).

## 1. 무엇을 증명하나

검사 모듈 `mac_pipe_checker.sv`를 `mac_pipe_bind.sv`로 mac_pipe 안에 붙인다(R13 방식). 두 파일은 내용 전체가 `` `ifdef FORMAL`` 안이고, mac_pipe의 포트만 본다(내부 신호 이름에 기대지 않는다). 속성은 즉시 `assert` + `$past`로 쓴다(R11·R12 규칙).

LATENCY = MUL_STAGES + 2. 클럭 c에 들어온 입력의 결과는 클럭 c + LATENCY에 보인다(설계 문서 3.4).

| 번호 | 내용 | 방식 | cover |
|---|---|---|---|
| A1 | 가정 : 시작 상태에서 rst '1'. 그 뒤 rst와 모든 입력은 클럭마다 자유 | `assume` | — |
| P1 | acc_valid 시점 : 클럭 c − LATENCY의 in_valid가 '1'이고 그 뒤 LATENCY 클럭 안에 rst '1'이 없었을 때만 '1' | 검사 모듈 안의 기대 줄(`valid_line`, rst에서 0) | C1·C2 결과 '1', C4 결과 뒤 '0', C3 파이프라인 안의 입력이 있을 때 rst '1' |
| P2 | acc_out 값 : 결과가 나오는 클럭에서 clear면 그 입력의 a × b, 아니면 앞 클럭 acc_out + a × b (26비트로 부호 확장, 되돌아감) | 입력 기록 줄(`clear_line`, `a_line`, `b_line`)과 앞 클럭 값 `acc_last` | C1 clear로 새로 시작, C2 연속 결과 중 누산 |
| P3 | acc_out 유지 : 결과가 없는 클럭에는 앞 클럭 값 그대로 (리셋 바로 뒤 클럭 제외) | `acc_last`, `$past(rst)` | C4 결과가 나온 다음 클럭에 결과 없음 (2026-12-20) |

- 리셋 직후 acc_out 값은 보지 않는다(D6). P2는 앞 클럭 acc_out에 대한 식이라, 데이터 경로를 리셋하는 설계와 하지 않는 설계 모두에 맞는다. 리셋 뒤 첫 입력이 clear와 함께 온다는 가정도 필요 없다.
- 증명기는 모든 a·b 값과 모든 입력 순서를 본다. TB가 고른 값에 따라 놓칠 수 있는 결함(예 : 이웃 입력 비트가 뒤바뀐 연결)도 P2가 잡는다.
- rst를 아무 클럭에나 걸 수 있으므로, 리셋 우선(TB TC9)이 파이프라인의 모든 단에서 함께 증명된다.
- 단언마다 cover를 대조했다(2026-12-20). P1은 조건 없이 클럭마다 보는 단언이라, 기대 줄이 '1'인 경우(C1·C2), 결과 뒤 '0'으로 돌아가는 경우(C4), 리셋이 파이프라인 안의 입력을 지우는 경우(C3)가 실제로 일어나는지를 본다. P2의 두 갈래는 C1(clear)과 C2(누산)가 덮는다. P3의 전제(결과 없는 클럭, 앞 클럭이 리셋이 아님)는 C4가 결과가 나온 바로 다음 클럭으로 좁혀 본다. 유지할 결과가 있어야 P3이 뜻이 있기 때문이다. cover는 `acc_valid`로 쓰는데, P1이 `acc_valid`와 기대 줄이 같다고 증명하므로 단언의 전제와 같다.

## 2. 설정

| 파일 | 모드 | 엔진 | 깊이 | 작업 |
|---|---|---|---|---|
| `mac_pipe_prove.sby` | prove | `smtbmc yices` (k-귀납) | 12 | m1 m2 m3 = MUL_STAGES 1, 2, 3 |
| `mac_pipe_cover.sby` | cover | `smtbmc yices` | 16 | m1 m2 m3 |

- 클럭이 하나라 `multiclock`을 쓰지 않는다. async_fifo(두 클럭)와 달리 smtbmc의 k-귀납으로 끝까지 증명된다(4절).
- 귀납 구간은 LATENCY보다 길어야 한다. 그 뒤의 상태는 구간 안의 입력만으로 정해지기 때문이다. MUL_STAGES 3이면 LATENCY 5이므로 12로 둔다.
- 증명은 RTL을 parameter만 바꿔 세 번 읽는다(`read_slang -G MUL_STAGES=…`).

## 3. 실행

OSS CAD Suite는 PATH에 없으므로 앞에 붙인다. 작업이 여럿이라 `-d` 대신 `--prefix`로 Git 제외 폴더 `build/` 아래에 둔다(작업마다 `_m1` 등이 붙는다).

```
export PATH=$HOME/tools/oss-cad-suite-20261211/oss-cad-suite/bin:$PATH
cd formal/mac_pipe
sby -f --prefix ../../build/formal/mac_pipe_prove mac_pipe_prove.sby
sby -f --prefix ../../build/formal/mac_pipe_cover mac_pipe_cover.sby
```

작업 하나만 돌릴 때는 끝에 `m2`처럼 작업 이름을 붙인다. 기대 : prove는 세 작업 모두 `DONE (PASS, rc=0)`, cover는 C1 ~ C4가 모두 `Reached cover statement`이고 `DONE (PASS, rc=0)`.

## 4. 확인 (2026-12-14, 저장소 밖)

작업자 RTL 대신 저장소 밖 파일 두 가지에 붙였다. 확인용 구현은 검사 모듈과 TB를 맞대어 보려고 만든 것이고 저장소에 넣지 않는다. 결과는 검사 모듈과 TB의 판단을 말할 뿐, 작업자 RTL의 옳고 그름은 작업자 RTL로 확인한다.

| 대상 | 형식 검증 | TB `tb_mac_pipe.sv` |
|---|---|---|
| 상수 스텁 (acc_out 0, acc_valid 0) | prove m1 : P1·P2 FAIL (5단계) | — |
| 확인용 구현 | prove m1·m2·m3 : 기본 단계와 귀납 모두 PASS. cover m1·m2·m3 : C1 ~ C3 도달 (C1은 5·6·7단계, LATENCY만큼 늦어짐) | MUL_STAGES 1·2·3 : xsim `TEST PASS` (TC1 ~ TC10). Verilator 1·3도 PASS |

확인용 구현에 결함을 하나씩 넣은 사본(MUL_STAGES 1) :

| 결함 | 형식 검증 (prove m1) | TB |
|---|---|---|
| 곱을 26비트로 늘릴 때 0으로 채움 | P2 FAIL | FAIL (TC3 ~ TC6, TC10) |
| clear 무시 (늘 누산) | P2 FAIL | FAIL (TC2 ~ TC8, TC10) |
| a_in 3번과 4번 비트가 뒤바뀜 | P2 FAIL | FAIL (TC10만) |
| 입력 단의 valid만 리셋하지 않음 | P1 FAIL | FAIL (TC9만) |
| clear가 데이터보다 한 클럭 먼저 닿음 | P2 FAIL | FAIL (TC2 ~ TC8, TC10) |
| 결과가 없는 클럭에도 누산 (거품을 더함) | P3 FAIL | FAIL (TC2 ~ TC4, TC7, TC8, TC10) |

- 여섯 결함을 형식 검증과 TB가 모두 잡았다. 비트가 뒤바뀐 결함은 TB에서 TC10만 잡는다(TC10을 더하기 전에는 TB를 통과했을 결함이다).
- Verilator `--lint-only -Wall -DFORMAL`에서 검사 모듈과 bind 파일의 경고는 0이다.

2026-12-20 C4를 더한 뒤 같은 확인용 구현과 결함 사본 하나로 다시 돌렸다. 걸린 시간은 적지 않는다.

| 대상 | cover | prove | TB `tb_mac_pipe.sv` (xsim) |
|---|---|---|---|
| 확인용 구현 | m1·m2·m3 모두 C1 ~ C4 Reached (C4는 6·7·8단계) | m1·m2·m3 PASS (기본 단계와 귀납) | — |
| 결과가 한 번 나오면 `acc_valid`가 리셋 전까지 '1'로 남음 | m1·m2·m3 모두 C4만 Unreached로 FAIL | m1·m2·m3 모두 P1 FAIL (6·7·8단계) | MUL_STAGES 1·2·3 FAIL (TC2 TC4 TC6 TC7 TC8 TC11 TC12) |

- C4를 더한 검사 모듈도 Verilator `--lint-only -Wall -DFORMAL` 경고 0이다.
- P1이 증명되는 설계에서는 C4가 입력만으로 닿는다. 그래서 C4만 잡는 설계 결함은 없고, C4는 가정과 검사 모듈이 P3의 전제를 막지 않는지(P3이 헛돌지 않는지)를 보인다 [판단].

## 5. 남은 일

- 작업자 RTL이 생기면 prove와 cover를 돌려 결과를 여기에 적는다.
- 뮤테이션(설계 문서 5절 : clear 지연 누락, 부호 확장을 0 확장으로)은 작업자 RTL의 저장소 밖 사본에서 돌린다. 예상 [판단] : 둘 다 P2가 FAIL.

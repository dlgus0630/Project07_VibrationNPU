# 스트림 규약 검사기 확인 결과 (2026-12-20)

상태 : `docs/interface_protocol.md`(스트림 규약 S1 ~ S5)와 `tb/common/stream_checker.sv`(검사기)의 확인 결과다. 자체 시험(2절)과 0-2 async_fifo와의 맞물림(3절)을 적는다.

## 1. 무엇인가

- 시험은 저장소를 복제한 버리는 사본에서 돌렸다. 자체 시험은 fc1ba64의 사본에서 `tb/common/README.md` 3절의 명령 그대로 돌렸다.
- async_fifo 맞물림은 같은 커밋의 사본에 저장소 밖 확인용 구현(`formal/async_fifo/README.md` 4절)을 붙여 돌렸다. 작업자 RTL은 아직 없다. 결과는 검사기와 규약 대응이 맞는지를 말할 뿐, 작업자 RTL의 옳고 그름은 작업자 RTL로 다시 확인한다.
- 맞물림에 쓴 bind 문과 형식 검증 설정은 사본에서만 더했다. 0-2의 기본 작업(`flow/flow02/run_flow02.py`의 29개 작업, `formal/async_fifo/*.sby`)과 TB 자극은 바꾸지 않았다.
- 측정 수치(걸린 시간 등)는 적지 않는다. 판정, 검출 여부, 도달 단계 수만 적는다.
- 도구 : Vivado 2024.2 xsim, Verilator 5.055, Yosys 0.71+234 + slang 플러그인, SymbiYosys v0.71-7 (`docs/sv_subset.md` 1절과 같음).
- 두 클럭 조합은 `WR_PERIOD/RD_PERIOD` ns로 적는다(10/13, 13/10).

## 2. 자체 시험

### 2.1 모듈 × 도구

| SENDER | 모듈 | 넣은 결함 | xsim | Verilator | sby prove | S3 구조 검사 (Yosys) |
|---|---|---|---|---|---|---|
| 0 | `stream_send_ok` | 없음 | PASS | PASS | PASS (k-귀납 증명) | 경로 없음 |
| 1 | `stream_send_drop_valid` | 멈춘 동안 `valid`를 내림 | FAIL, S2 (`valid`) | FAIL, S2 (`valid`) | FAIL, S2 `valid` 단언 (2단계) | 경로 없음 |
| 2 | `stream_send_change_data` | 멈춘 동안 `data`를 바꿈 | FAIL, S2 (`data`) | FAIL, S2 (`data`) | FAIL, S2 `data` 단언 (2단계) | 경로 없음 |
| 3 | `stream_send_change_last` | 멈춘 동안 `last`를 바꿈 | FAIL, S5 | FAIL, S5 | FAIL, S5 단언 (2단계) | 경로 없음 |
| 4 | `stream_send_valid_at_release` | 리셋을 푼 첫 클럭에 `valid` '1' | FAIL, S4 | FAIL, S4 | FAIL, S4 단언 (2단계) | 경로 없음 |
| 5 | `stream_send_valid_from_ready` | `valid`가 같은 클럭의 `ready`에 의존 | PASS | PASS | PASS (k-귀납 증명) | 경로 있음 (검출) |

- 결함 모듈 네 개는 xsim·Verilator에서 기대한 규칙으로만 FAIL했고 다른 규칙의 FAIL은 없었다. sby는 첫 반례 하나를 내므로, 그 반례의 단언이 기대한 규칙의 것이었다(2.2절).
- xsim : FAIL이면 `Error: Sn FAIL : …` 줄과 `TEST FAIL tb_stream_checker SENDER n errors N : assert … assume …` 줄, PASS면 `Error:` 줄 없이 `TEST PASS`. 보내는 쪽 검증(bind, assert)과 TB가 직접 둔 받는 쪽 검증(assume)이 모든 모듈에서 같은 규칙, 같은 FAIL 에지 수를 냈다. 시뮬레이션에서 assume도 assert처럼 실패를 알린다.
- Verilator : 기본 실행은 결함 모듈 네 개 모두 첫 `Sn FAIL`에서 멈추고 종료 코드 1, 두 PASS 모듈은 종료 코드 0과 `TEST PASS`. `+verilator+error+limit+1000`으로 끝까지 돌리면 끝 줄의 규칙별 FAIL 수가 xsim과 같았다.
- SENDER 0과 5의 PASS 줄에서 멈춘 에지 수는 SENDER 0이 0보다 크고 SENDER 5는 0이다. SENDER 5는 `ready` '0'인 클럭에 `valid`도 '0'이라 멈춤이 생기지 않아 검사기가 볼 것이 없다(규약 문서 3.1절).
- S3 구조 검사는 SENDER 5에서만 `selection is not empty`(경로에 `out_ready`)로 종료 코드 1이었다. 나머지 다섯 모듈은 `out_ready`가 다음 상태(플립플롭)에만 들어가므로 경로가 없다.

### 2.2 sby 작업

| 작업 | 결과 | 내용 |
|---|---|---|
| `send_ok` | PASS | `successful proof by k-induction` |
| `send_drop_valid` | FAIL | `stream_checker.sv:148` (`g_assert` S2 `valid == 1'b1`), 2단계 |
| `send_change_data` | FAIL | `stream_checker.sv:153` (S2 `data == data_last`), 2단계 |
| `send_change_last` | FAIL | `stream_checker.sv:175` (S5 `side == side_last`), 2단계 |
| `send_valid_at_release` | FAIL | `stream_checker.sv:164` (S4 `valid == 1'b0`), 2단계 |
| `send_valid_from_ready` | PASS | `successful proof by k-induction` |
| `cover_send_ok` | PASS | C1 ~ C3 모두 2단계에서 도달 |
| `assume_on` | PASS | `successful proof by k-induction` : 받는 쪽 검증(assume)이 자유 입력을 묶어 같은 규칙의 단언이 증명됨 |
| `assume_off` | FAIL | `stream_checker.sv:164` (S4), 2단계 : 가정을 빼면 단언이 깨짐 |
| `cover_assume_on` | PASS | 두 검사기의 C1 ~ C3 여섯 개 모두 2단계에서 도달 : 가정 아래에서도 전송·멈춤·리셋 해제가 생김 |

- 받는 쪽 검증은 `docs/sv_subset.md` 범위 안에서 된다 : 즉시 `assume`을 클럭 블록에 두고 앞 에지 값은 레지스터에 담았다(`$past`, 동시 assertion 없음). `assume_on` PASS와 `assume_off` FAIL이 그 근거다.
- 모든 작업의 `model/design.log`가 `Build succeeded: 0 errors, 0 warnings`다. action block(`else begin $error(…); 수 <= 수 + 1; end`)도 slang이 경고 없이 받았다.
- 송신 모듈 레지스터는 시작값이 없어 증명기가 고르므로 cover가 2단계에서 닿는다. 리셋에서 시작하는 경로의 도달은 3.1절 async_fifo cover(가정 A1로 리셋에서 시작)가 보여 준다.

### 2.3 린트와 경고

| 대상 | 결과 |
|---|---|
| `stream_checker.sv` Verilator `--lint-only -Wall` (기본, `-DFORMAL`, `-GCHECK_MODE=1`) | 경고 0 |
| `tb_stream_checker` Verilator `--lint-only -Wall --timing` | `PROCASSINIT` 1 (클럭 선언, 기존 TB와 같은 형식) |
| `stream_send_select` + 송신 모듈 + bind, Verilator `--lint-only -Wall` (SENDER 0 ~ 5) | SENDER 2만 `UNUSEDSIGNAL out_ready` (결함 자체가 `out_ready`를 읽지 않음, 의도) |
| xvlog, xelab (SENDER 0 ~ 5) | 경고 0 |
| xsim (SENDER 0 ~ 5) | `WARNING` 줄 0. cover를 `` `ifdef FORMAL`` 안에 두어 `XSIM 43-4127`(cover 미지원)이 나오지 않는다 |
| Verilator `--binary` 빌드 (SENDER 0 ~ 5) | 경고 0 |

- xsim이 cover를 받지 않는 것은 저장소 밖 작은 모듈로 먼저 확인했다(`The "System Verilog Cover" is not supported yet for simulation. The statement will be ignored.`). 그래서 검사기의 cover는 `` `ifdef FORMAL`` 안에 있다.

## 3. 0-2 async_fifo와의 맞물림

검사기를 `docs/interface_protocol.md` 5절의 대응대로 bind로 붙였다. 읽기 쪽 bind 문은 그 절에 있다. 쓰기 쪽은 같은 형식에 `.clk (wr_clk)`, `.rst (wr_rst)`, `.valid (wr_en)`, `.ready (!wr_full)`, `.data (wr_data)`, `.side (1'b0)`이다. 두 쪽 모두 보내는 쪽 검증(`CHECK_MODE 0`)이다.

### 3.1 읽기 쪽 (FIFO가 보냄)

| 시험 | 10/13 | 13/10 |
|---|---|---|
| TB xsim (`tb_async_fifo.sv` 그대로 + 검사기 + bind) | `TEST PASS`, `Error:` 줄 0 | `TEST PASS`, `Error:` 줄 0 |
| TB Verilator | `TEST PASS`, 종료 코드 0, `%Error` 0 | `TEST PASS`, 종료 코드 0, `%Error` 0 |
| 검사기 없는 같은 사본 (대조) | xsim·Verilator `TEST PASS` | xsim·Verilator `TEST PASS` |

| 형식 검증 (`async_fifo_*.sby`의 사본에 `stream_checker.sv`와 bind 문만 더함) | 결과 |
|---|---|
| prove (`abc pdr`, multiclock, ADDR_W 2) | PASS (`DONE (PASS, rc=0)`). 증명 모델(`model/design_prep.il`)에 async_fifo 검사 모듈의 단언과 함께 스트림 검사기의 단언(S2 `valid`, S2 `data`, S4, S5)이 들어 있다 |
| 검사기 없는 저장소 설정 그대로 prove (대조) | PASS (`DONE (PASS, rc=0)`) |
| cover (`smtbmc yices`, depth 60) | PASS. 열 개 모두 도달 : async_fifo 검사 모듈 C6 8단계, C1·C4 12단계, C3 13단계, C7 15단계, C5 18단계, C2 19단계(검사기를 붙이기 전 `formal/async_fifo/README.md` 4.2절과 같음), 스트림 검사기 C3(리셋을 푼 첫 에지) 6단계, C1(전송) 13단계, C2(멈춘 다음 에지) 15단계 |

- 읽기 쪽은 규약을 지킨다. `rd_empty`가 꺼냄 없이는 '1'이 되지 않고, show-ahead `rd_data`가 꺼내기 전까지 그대로이며, 리셋 중 `rd_empty`가 '1'이다(규약 문서 5절).
- 모든 sby 작업의 `model/design.log`는 경고 0이다.

### 3.2 쓰기 쪽 (FIFO가 받음) : 시뮬레이션만

| 시험 | 10/13 | 13/10 |
|---|---|---|
| TB xsim | TB는 `TEST PASS`. 검사기 `S2 FAIL` 1에지(TC4), `S4 FAIL` 8에지(TC9) | TB는 `TEST PASS`. 검사기 `S2 FAIL` 1에지(TC4), `S4 FAIL` 6에지(TC9) |
| TB Verilator 기본 | TC4의 첫 `S2 FAIL`에서 멈춤, 종료 코드 1 | 같음 |
| TB Verilator `+verilator+error+limit+1000` | xsim과 같은 에지에서 같은 FAIL, TB `TEST PASS` | 같음 |

FAIL이 난 에지는 사본에 더한 관찰용 bind 모듈(wr_clk 상승 에지마다 `wr_rst`·`wr_en`·`wr_full`·`wr_data`를 찍음)로 TC에 맞추었다. 이 모듈은 값을 찍기만 하고 자극을 바꾸지 않는다.

- TC4 (`S2 FAIL : valid 0 on the edge after a stall`) : 가득 찬 채로 `wr_en` '1', `wr_data` EE인 에지가 세 번(멈춤) 이어진 뒤 TB가 `wr_en`을 '0'으로 거둔 에지다. 멈춘 동안 `wr_data`는 EE 그대로라 S2의 `data` 조건은 지켰다.
- TC9 (`S4 FAIL : valid 1 during reset …`) : `wr_rst` '1', `wr_en` '1'(`wr_data` 7F → 80)인 에지 가운데 리셋이 걸린 첫 에지를 뺀 나머지 모두다. 리셋을 푼 첫 에지에는 TB가 `wr_en`을 '0'으로 내려 FAIL이 없다. 두 조합의 에지 수 차이는 TC9 리셋 동안 받은 wr_clk 상승 에지 수의 차이다. TC9b는 리셋 중 `wr_en` '0'이라 FAIL이 없다.
- 둘 다 FIFO 명세상 정상이다. "`wr_full`이면 쓰기 요청은 무시된다"(0-2 설계 문서 4.2절)와 리셋 중 쓰기를 받지 않음(TC9)은 보내는 쪽에 S2·S4를 요구하지 않는다. 같은 실행에서 TB가 TC4(EE가 나오지 않음)와 TC9(리셋 중 쓰기를 받지 않음)를 포함해 `TEST PASS`였다. 검사기 FAIL은 TB 자극이 규약보다 넓다는 뜻이다(규약 문서 5절).
- 이 상태로 0-2 실행기에 쓰기 쪽 검사기를 넣으면 xsim 작업은 `flow/common/sim_runner.py`가 `Error:` 줄을 보아 FAIL, Verilator 작업은 종료 코드 1로 FAIL이 된다. 그래서 0-2 기본 작업에 넣지 않는다.
- 형식 검증에는 쓰기 쪽을 붙이지 않았다. 받는 쪽 검증(assume)으로 붙이면 증명기가 규약을 지키는 쓰기만 골라 지금 증명보다 범위가 좁아지고(규약 문서 5절), 보내는 쪽 검증(assert)으로 붙이면 `wr_en`이 자유 입력이라 단언이 깨질 것이다 [판단, 돌리지 않음].

### 3.3 S3 구조 검사 (async_fifo)

확인용 구현을 `--top async_fifo`로 읽고 `prep; flatten; memory_map; dffunmap` 뒤에 고른다(규약 문서 3.2절).

| 고름 | 결과 | 뜻 |
|---|---|---|
| `o:rd_empty %ci*:-$dff i:rd_en %i` | 비어 있음, 종료 코드 0 | `valid`(`!rd_empty`)가 `ready`(`rd_en`)에 조합으로 의존하지 않음 (S3 지킴) |
| `o:rd_data %ci*:-$dff i:rd_en %i` | 비어 있음, 종료 코드 0 | `rd_data`도 `rd_en`에 조합으로 의존하지 않음 |
| 대조 : `o:rd_empty %ci* i:rd_en %i` (`-$dff` 없음) | 비어 있지 않음, 종료 코드 1 | 플립플롭을 지나는 경로(다음 포인터)는 있다. `-$dff` 규칙이 플립플롭에서 멈추게 한다 |
| 대조 : `memory_map` 없이 `o:rd_data %ci*:-$dff i:wr_en %i` | 비어 있지 않음, 종료 코드 1 | 메모리 셀을 조합으로 지나가 쓰기 쪽 입력까지 닿은 것으로 나온다 (틀린 경로) |
| 같은 고름, `memory_map` 넣음 | 비어 있음, 종료 코드 0 | 메모리 쓰기가 플립플롭으로 풀려 틀린 경로가 사라짐. 그래서 명령에 `memory_map`을 둔다 |

## 4. 남은 점

- 작업자 RTL(`rtl/common/async_fifo.sv`)이 생기면 3.1절의 읽기 쪽 맞물림(TB 두 조합, prove, cover)과 3.3절 구조 검사를 작업자 RTL로 다시 돌린다.
- 검사기의 규칙별 FAIL 수를 `tb_async_fifo.sv`의 판정에 넣을지, 읽기 쪽 검사기를 0-2 기본 작업에 넣을지는 정하지 않았다(규약 문서 6절).
- 쓰기 쪽을 받는 쪽 검증(assume)으로 붙인 형식 검증은 돌리지 않았다.

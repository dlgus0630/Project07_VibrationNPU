# VHDL 별도 개선 목록

VHDL 형식 정리(`docs/VHDL_CODING_STANDARD.md`)와 따로 진행할 항목이다. 형식 정리는 동작과 구조를 바꾸지 않으므로
아래 항목은 각각 따로 변경하고 검증한 뒤 승인받는다. 상태가 `미검증`인 내용은 실행으로 확인하지 않은 것이다.

## 1. 래퍼 생성기의 주석 처리 (`tools/generate_vhdl_wrappers.py`)

- 현재 : generic·port 절을 `;`와 `:`로 나눠 이름을 모으고 괄호 짝을 셀 때 주석 안까지 읽는다.
  저장소 밖 사본 시험에서 포트 주석에 `:`, `;`와 영문 단어가 있으면 오류 없이 주석 속 단어
  (`Clock`, `input`, `from`, `FCLK_CLK0`)를 포트로 더해 42개를 만들었다. 짝 없는 괄호나 주석 속 `end entity;`가 있으면 멈췄다.
- 제안 : 주석을 같은 길이의 공백으로 가린 사본에서 구조를 찾고, 복사는 원문에서 한다.
  시제품은 HEAD와 현재 struct 두 개에서 기존 생성기와 출력 파일 4개가 바이트까지 같았고, 위 세 경우에서 generic 4개와
  port 38개를 정확히 뽑았다.
- 함께 정할 것 : 커밋된 래퍼는 생성기 출력에 VSG 형식을 한 번 더 적용한 결과다. 생성기를 다시 돌리면 연결 42개는
  같지만 형식(예약어 대소문자, 조건 괄호)이 달라진다. 생성기 출력을 표준 형식에 맞추거나 생성 절차에 VSG를 넣는다.

## 2. `bounded_count` 제거 (`fourier/vhdl/encoder_speed_rtl.vhd`)

- 현재 : 13비트 신호를 선언하고 `window_speed_comb_proc`에서 변수 `limited_count`를 대입만 한다. 읽는 곳은 저장소에 없다.
  SV판과 Verilog 참조에서는 같은 이름의 신호가 곱셈 입력으로 읽힌다.
- 근거 : 신호와 대입을 지운 판을 xc7z020 out-of-context로 합성하면 netlist, LUT 260, FF 347, DSP 1, 경고가 지우기 전과 같다.
- 제안 : 선언과 대입 두 줄을 지운다. 검증 : 토큰 비교(두 줄만 다름), 회귀, 동등성, 합성 netlist.

## 3. generic 조건 검사 (`fourier/vhdl/encoder_speed_rtl.vhd`)

- 현재 : `COUNTS_FULL_SCALE`이 1 ~ 8191을 벗어나거나 `CLK_HZ / (COUNTS_FULL_SCALE × SAMPLE_HZ)`가 2^20 이상이면
  경고 없이 값이 잘린다 (주석에 조건을 적어 두었다).
- 제안 : architecture 안에 `assert … severity failure`를 둔다. 합성 결과가 같은지 확인한다 (미검증).

## 4. 마지막 대입 우선 구조를 if/elsif로 (`fourier/vhdl/encoder_speed_rtl.vhd`)

- 현재 : 아래 process는 앞에서 대입하고 뒤의 조건 대입이 이기는 구조다. 우선순위는 주석에 적어 두었다.

  | process | 현재 우선순위 | if/elsif 형태 |
  |---|---|---|
  | `period_count_proc` | rst → pulse → 증가 | `if pulse … elsif (have_edge and 최댓값 아님) …` |
  | `window_count_proc` | rst → sample_tick → 증가 | `if sample_tick … elsif (pulse and 최댓값 아님) …` |
  | `period_speed_proc` | rst → 시간 초과 → divider_done | `if 시간 초과 … elsif divider_done …` |
  | `speed_snapshot_proc` | rst → pending 해제 → tick | 저장 값과 `speed_calc_pending`을 나눠야 같은 동작이 된다 |

- `speed_snapshot_proc`은 tick 클럭이면 pending 해제 클럭에도 값을 저장한다. 한 if/elsif로 묶으면 이 저장이 빠지므로
  저장 부분과 pending 부분을 나눈다.
- 검증 : 동등성 시험, 결함 주입, 합성 netlist 비교. netlist가 달라지면 시뮬레이션 근거로 판단한다 (형식 등가 도구 없음).

## 5. 엔코더 구조 정리 후보

- `speed_limit_comb_proc`이 고속 경로 2단계 값과 저속 경로 필터 목표를 함께 만든다. 경로별 두 process로 나눈다.
- 시간 초과 비교식 `period_count >= TIMEOUT_CLOCKS - 1`이 `period_speed_proc`와 `speed_snapshot_proc`에 따로 있다.
  조합 신호 하나로 모은다.
- process 배치가 데이터 흐름 순서가 아니다. 표준 7절 순서로 옮기면 파형 파일(VCD)의 선언 순서가 바뀐다.

## 6. TB 판정 자동화

- 대상 : timeout, TC별 PASS/FAIL, 실패 누적, 최종 집계, 러너 종료 상태 연동, 선행 실패의 영향 표시.
- `tb_reset_sync_vhdl` 시제품 결과 (자극, 기대값, 판정 기준은 그대로 둠) :

  | 경우 | 현재 TB (첫 실패에서 종료) | 시제품 (실패 누적) |
  |---|---|---|
  | 정상 | TEST PASS | TC1 ~ TC3 PASS, assert 8개 통과, TEST PASS |
  | 결함 V5 | `TC2 FAIL` 한 줄에서 멈춤 | TC2 2개 중 1개, TC3 4개 중 2개 실패, 처음 실패 TC2 |
  | 결함 V6 | `TC1 FAIL`에서 멈춤 | TC1만 실패, TC2·TC3 통과 |
  | 멈춤 (timeout 20 ns) | 감시 없음 | `TEST FAIL … timeout` |
  | 실제 러너 | – | 정상 PASS(종료 코드 0), V5 FAIL(종료 코드 1) |

- xsim은 assert가 실패해도 종료 코드가 0이므로 러너는 `TEST PASS`/`TEST FAIL` 문구로 판정한다.
  `std.env.finish(status)`로 종료 코드를 바꿀 수 있는지는 미검증이다.
- 정할 것 : VHDL `assert`에는 else 블록이 없어 시제품은 `check(조건, "TCn FAIL: …")` procedure를 썼다.
  SV 표준의 "검사를 task로 숨기지 않는다"와 맞는지 정한다.

## 7. SV판 엔코더 주석 (`fourier/rtl/motor/encoder_speed_hybrid.sv`)

VHDL판에서 고친 두 설명이 승인된 SV판에 그대로 있다. 동작은 두 판이 같다.

- `speed` 포트 : "speed_valid 클럭에만 바뀜" → 리셋 때도 0으로 바뀐다.
- 입력 동기화 : "A 상승 → 2클럭 뒤 pulse '1'" → 표본 에지 S 다음 에지에 pulse가 생기고 S + 2에 다른 순차 논리가 받는다.
  실제 입력의 관측 지연은 셋업·홀드를 지킬 때 1클럭 초과 2클럭 이하이며, 준안정이 생기면 상한을 정할 수 없다.

## 8. 설계 검토 후보 : 비동기 입력이 enabled 조합에 바로 들어감 (미검증)

`fourier_motor_struct.vhd`에서 `reset_n`, `stop_button`은 U_RESET을 거쳐 rst가 되지만, U_RUN의 `enabled`에도 동기화 없이
들어간다. `enabled`는 U_PWM, U_QUADRATURE와 `controller_reset`으로 가므로 이 레지스터들이 비동기 변화를 표본할 수 있다.
같은 순간 U_RESET이 rst를 즉시 '1'로 하므로 결과는 리셋 쪽으로 가는 변화뿐이라고 보지만, 이 영향 분석은 하지 않았다.

## 9. 커밋된 구조도 산출물

`docs/architecture`의 매니페스트와 `docs/state_diagrams/README.md`·매니페스트는 HEAD에서 다시 생성한 결과와 이미 다르다
(형식 작업 전부터). 대표 파일을 바꾸면 `port_connections.csv`의 한 칸(`DOWNTO` → `downto`)과 소스 해시도 바뀐다.
전체 파일 형식 정리를 마친 뒤 별도 커밋으로 다시 생성한다.

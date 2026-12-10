# XSim 종료·판정 동작 실험 (2026-12-11)

프로젝트 TB, 실행기와 RTL은 바꾸지 않았다. 실험에는 이 폴더의 소형 TB 두 개를 썼다.

- `tb_xexp_vhdl.vhd` : generic `CASE_ID`로 경우를 고른다. 최상위 `tb_xexp_elab_vhdl`은 엘라보레이션 오류 실험용이다.
- `tb_xexp_sv.sv` : `+CASE=n`으로 경우를 고른다. 최상위 `tb_xexp_elab_sv`는 엘라보레이션 오류 실험용이다.

VHDL 컴파일 오류 실험에는 세미콜론 하나를 뺀 10줄짜리 파일을 썼다(`signal clk : std_logic := '0'` 다음 `begin`).

V16의 색인식은 처음에 `CASE_ID - 12`였다.

- 첫 판 : generic이 상수라 엘라보레이션에서 범위 초과가 잡혔다(3절).
- 이 폴더의 판 : 실행 중 오류를 보려고 `4 * (now / 10 ns)`로 바꿨다.
- 이 폴더의 파일로 VHDL 18경우를 모두 다시 실행했다. 시각·파일 경로를 뺀 판정 줄이 18경우 모두 표와 같았다.

## 1. 실행 조건

- 도구 : Vivado/XSim 2024.2
- 명령 : 실행기와 같은 명령을 썼다.
  - `xvhdl --2008`, `xvlog -sv`
  - `xelab xil_defaultlib.<top> -s <snapshot>`
  - `xsim <snapshot> -runall -log <log>`
  - 콘솔 캡처 : stdout과 stderr를 합쳤다.
- 경우 선택 : VHDL은 `xelab -generic_top CASE_ID=n`, SV는 `xsim -testplusarg CASE=n`으로 골랐다.
- 외부 시간 제한 : 20초다. 넘으면 프로세스 그룹 전체를 SIGKILL로 끝냈다.
- 현 실행기 판정은 세 함수를 그대로 옮겨 콘솔에 적용한 결과다.
  - 공통 : `run()`은 종료 코드 ≠ 0이거나 출력에 `ERROR:` 또는 `FATAL`이 있으면 예외(표의 EXC)를 낸다.
  - VHDL 실행기 : `'TEST PASS ' + name`이 있고 `TEST FAIL`이 없으면 PASS다.
  - SV 실행기 : PASS 문구가 있고 정규식 `TEST FAIL|FATAL|^ERROR:|^Error:`에 걸리지 않으면 PASS다.
- 판정 논리는 TB 언어가 아니라 실행기에 따른다. VHDL 실행기는 SV TB(tb_axi 등)도 VHDL 실행기 논리로 판정한다.

## 2. 시뮬레이션 경우 35개

- 종료 코드는 35개 모두 0이다. 단, 시간 초과로 강제 종료한 2개는 -9다.
- 실행 시간은 4.92 ~ 6.71초다(32개). 시간 초과 2개는 20초에 강제 종료했다.
- 표의 기호
  - 종료 줄 : finish = `$finish called at time`, stop = `$stop called at time`, 없음 = 종료 줄 없이 `exit`
  - EXC = 실행기 예외(PASS 아님), HANG = 실행기가 끝나지 않음
  - **굵게** = 실제로는 실패인데 PASS로 판정(false PASS)

| 경우 | 문장 | 종료 줄 | 콘솔 핵심 줄 | 현 VHDL 실행기 | 현 SV 실행기 | 기대 상태 |
|---|---|---|---|---|---|---|
| V01 | PASS 출력 뒤 `stop` | stop | `Note: TEST PASS …` | PASS | PASS | PASS |
| V02 | PASS 뒤 `finish` | finish | 같음 | PASS | PASS | PASS |
| V03 | PASS 뒤 `finish(1)` | finish | status 1은 어디에도 나오지 않음 | PASS | PASS | PASS |
| V04 | PASS 뒤 `stop(1)` | stop | status 1은 어디에도 나오지 않음 | PASS | PASS | PASS |
| V05 | PASS 뒤 종료 문장 없음(이벤트 소진) | 없음 | `Note: TEST PASS …` 뒤 `exit` | **PASS** | **PASS** | INCOMPLETE |
| V06 | `severity note` 뒤 PASS | stop | `Note: case 6 …` | PASS | PASS | PASS |
| V07 | `severity warning` 뒤 PASS | stop | `Warning: case 7 …` | PASS | PASS | PASS |
| V08 | `severity error` 뒤 PASS | stop | `Error: TC8 FAIL …` 뒤 PASS 출력 | **PASS** | FAIL | FAIL |
| V09 | `severity failure` | finish | `Failure: TC9 FAIL …`, 즉시 멈춤 | FAIL | FAIL | FAIL |
| V10 | PASS 뒤 `severity error` | stop | PASS 뒤 `Error: TC10 FAIL …` | **PASS** | FAIL | FAIL |
| V11 | PASS 뒤 `severity failure` | finish | PASS 뒤 `Failure: TC11 FAIL …` | **PASS** | **PASS** | FAIL |
| V12 | 판정 문구 없이 `stop` | stop | | FAIL | FAIL | INCOMPLETE |
| V13 | TEST FAIL 뒤 TEST PASS | stop | 두 문구 모두 | FAIL | FAIL | FAIL |
| V14 | 클럭만 돌고 끝나지 않음 | 없음 | `run -all` 뒤 출력 없음 | HANG | HANG | TIMEOUT |
| V15 | TB 내부 시간 초과 1 us (`severity failure`) | finish | `Failure: TEST FAIL … TB timeout` | FAIL | FAIL | FAIL |
| V16 | 실행 중 배열 범위 초과 | 없음 | `ERROR: Index 4 out of bound 0 to 3`, 멈춤 | EXC | EXC | SIM_ERROR |
| V17 | 메시지 없는 `assert … severity error` 뒤 PASS | stop | `Error: Assertion violation` | **PASS** | FAIL | FAIL |
| V18 | 메시지 없는 `assert … severity failure` | finish | `Failure: Assertion violation` | FAIL | FAIL | FAIL |
| S01 | PASS 뒤 `$finish` | finish | `TEST PASS …` | PASS | PASS | PASS |
| S02 | PASS 뒤 `$stop` | stop | 같음 | PASS | PASS | PASS |
| S03 | `$fatal` | finish | `Fatal: TC3 FAIL …`, 즉시 멈춤 | FAIL | FAIL | FAIL |
| S04 | `$error` 뒤 PASS | finish | `Error: TC4 FAIL …` 뒤 PASS | **PASS** | FAIL | FAIL |
| S05 | `$warning` 뒤 PASS | finish | `Warning: case 5 …` | PASS | PASS | PASS |
| S06 | `$info` 뒤 PASS | finish | `Info: case 6 …` | PASS | PASS | PASS |
| S07 | 동작 없는 즉시 assert 실패 뒤 PASS | finish | `Error: Assertion violation` | **PASS** | FAIL | FAIL |
| S08 | `assert … else $error` 실패 뒤 PASS | finish | `Error: TC8 FAIL …` | **PASS** | FAIL | FAIL |
| S09 | PASS 뒤 `$error` | finish | PASS 뒤 `Error: TC9 FAIL …` | **PASS** | FAIL | FAIL |
| S10 | 판정 문구 없이 `$finish` | finish | | FAIL | FAIL | INCOMPLETE |
| S11 | TEST FAIL 뒤 TEST PASS | finish | 두 문구 모두 | FAIL | FAIL | FAIL |
| S12 | 클럭만 돌고 끝나지 않음 | 없음 | `run -all` 뒤 출력 없음 | HANG | HANG | TIMEOUT |
| S13 | TB 내부 시간 초과 1 us (`TEST FAIL` 뒤 `$finish`) | finish | `TEST FAIL … TB timeout` | FAIL | FAIL | FAIL |
| S14 | PASS 뒤 종료 문장 없음(이벤트 소진) | 없음 | PASS 뒤 `exit` | **PASS** | **PASS** | INCOMPLETE |
| S15 | 동시 assertion(`assert property`) 실패 뒤 PASS | finish | `ERROR: Assertion failed.` | EXC | EXC | FAIL |
| S16 | 없는 파일 `$readmemh` 뒤 PASS | finish | `WARNING: File no_such_file.mem … cannot be opened`, mem = xx | **PASS** | **PASS** | SIM_ERROR |
| S17 | PASS 뒤 `$fatal` | finish | PASS 뒤 `Fatal: TC17 FAIL …` | **PASS** | **PASS** | FAIL |

false PASS 수는 다음과 같다.

| 판정 논리 | assert·$error·$fatal·입력 누락 | 종료 문장 없는 자연 종료 | 합 |
|---|---|---|---|
| 현 VHDL 실행기 (run_vhdl_validation.py, capture_vhdl_waveforms.py) | 10 (V08, V10, V11, V17, S04, S07, S08, S09, S16, S17) | 2 (V05, S14) | 12 |
| 현 SV 실행기 (run_sv_regression.py) | 3 (V11, S16, S17) | 2 (V05, S14) | 5 |

- 자연 종료 2개를 INCOMPLETE로 볼지는 정책 문제라 따로 셌다. 판정 규칙 4절에서 승인을 요청한다.
- 무한 대기 2개에서 두 실행기는 시간 제한이 없어 끝나지 않는다. 실험에서는 외부에서 강제로 끝냈다.

## 3. 컴파일·엘라보레이션·실행 오류

| 경우 | 명령 | 종료 코드 | 콘솔 핵심 줄 |
|---|---|---|---|
| VHDL 구문 오류 | xvhdl --2008 | 1 | `ERROR: [VRFC 10-4982] syntax error near 'begin'` |
| SV 구문 오류 (`-d XEXP_SYNTAX_ERROR`) | xvlog -sv | 1 | `ERROR: [VRFC 10-4982] syntax error near 'not'` |
| VHDL generic 값 없음 | xelab | 1 | `ERROR: [VRFC 10-3348] formal generic 'w' has no actual or default value`, `ERROR: [XSIM 43-3321]` |
| SV 없는 모듈 인스턴스 | xelab | 1 | `ERROR: [VRFC 10-2063] Module <missing_module> not found`, `ERROR: [XSIM 43-3322]` |
| 없는 최상위 | xelab | 1 | `ERROR: [XSIM 43-3225] Cannot find design unit` |
| 상수 색인 범위 초과 (generic이 상수인 V16 첫 판) | xelab | 1 | `ERROR: [VRFC 10-3457] index 4 is out of array constraint 0 to 3` |
| 없는 스냅숏 | xsim | 1 | `ERROR: Please check the snapshot name …` |
| `--2008` 없이 std.env 사용 TB 컴파일 | xvhdl | 0 | 오류 없음 (std.env가 받아들여짐, 오류 실험으로 쓸 수 없었음) |

## 4. 관찰 결과

1. xsim 종료 코드로는 시험을 판정할 수 없다. 시뮬레이션 안에서 일어난 일은 모두 0을 돌려준다(`severity failure`, `$fatal`, `finish(1)`, `stop(1)`, 범위 초과 포함). 1은 컴파일·엘라보레이션 오류와 없는 스냅숏에서만 나왔다.
2. `finish(status)`·`stop(status)`의 status 값은 종료 코드에도 콘솔에도 나타나지 않는다.
3. 시뮬레이션을 멈추지 않는 것 : VHDL `severity error`, SV `$error`, 동작 없는 즉시 assert 실패, 동시 assertion 실패. 이것들 뒤에 오는 PASS 문구는 그대로 출력된다.
4. 즉시 멈추는 것 : `severity failure`와 `$fatal`. 둘 다 파일 정보 없는 `$finish called at time : …`을 출력한다. VHDL `finish`도 같은 형태다.
5. 메시지 접두어(대소문자 구분)
   - VHDL : `Note:`, `Warning:`, `Error:`, `Failure:`
   - SV : `Info:`, `Warning:`, `Error:`, `Fatal:`
   - 동시 assertion : `ERROR: Assertion failed.`
   - 실행 오류 : `ERROR: Index … out of bound …`
   - `$readmemh` 파일 없음 : `WARNING: File … cannot be opened`
6. 메시지 없는 assert는 `Assertion violation`만 출력한다. 위치로는 프로세스 이름과 파일만 나오고 줄 번호는 없다(VHDL, SV 즉시 assert). 그래서 어느 TC가 실패했는지 콘솔로 가릴 수 없다. SV `$warning`·`$info`에는 줄 번호가 나온다.
7. 이벤트가 다 소진되어 끝나면 `$finish`·`$stop` 줄 없이 `exit`가 나온다.
8. `-runall`은 끝나지 않는 TB에서 돌아오지 않는다.
   - 콘솔과 `-log` 파일은 `run -all`에서 멈춘다. 강제 종료한 실행에는 `Exiting xsim` 줄이 없다.
   - 프로세스 그룹을 끝내자 남은 xsim·xsimk 프로세스는 없었다.
9. `-log` 파일과 콘솔은 머리말만 다르고 판정 관련 줄이 같다. 5개 경우에서 판정 줄의 해시를 비교해 확인했다. 현 실행기는 콘솔(stdout)만 판정한다.
10. 아무 일도 하지 않는 TB에서도 xsim 한 번에 4.9 ~ 6.7초가 걸린다. 시작 비용이다.

## 5. 현재 회귀 콘솔 점검과 실행 시간

현 실행기를 수정하지 않고 그대로 실행했다. 단계별 시간만 기록하도록 `run()`을 바깥에서 감쌌다.

- VHDL 회귀 : 13개 PASS, 106.94초
- SV 회귀 : 20개 PASS, 274.31초
- tb_pwm_scope_vhdl : VHDL 실행기의 시험 목록에 이것만 넣어 따로 실행했다. 1개 PASS, 10.1초이고 실행기 파일은 바꾸지 않았다.

PASS 콘솔 34개를 점검한 결과는 다음과 같다.

- `Error:`·`Failure:`·`Fatal:`·`Warning:`·`ERROR:`·`FATAL`·`WARNING:` 줄 : 0개
- PASS 문구 뒤 `$finish`·`$stop` 줄 : 34개 모두 있음
- README 4절의 판정 규칙 시제품 적용 결과 : 34개 모두 PASS

| 시험 | 실행기 | xelab (초) | xsim (초) | 시뮬레이션 종료 시각 | 종료 줄 |
|---|---|---|---|---|---|
| tb_fft_npu_vhdl | VHDL | 2.02 | 5.00 | 164,240 ns | finish |
| tb_mac | VHDL | 1.64 | 5.23 | 1,310,790 ns | finish |
| tb_core | VHDL | 3.38 | 5.07 | 167,480 ns | finish |
| tb_axi | VHDL | 3.89 | 5.10 | 43,820 ns | finish |
| tb_spi | VHDL | 2.12 | 6.20 | 11,490 ns | finish |
| tb_fault_latch | VHDL | 2.24 | 6.02 | 770 ns | finish |
| tb_safety_supervisor | VHDL | 1.70 | 4.86 | 2,590 ns | finish |
| tb_core_equivalence | VHDL | 2.56 | 5.22 | 167,520 ns | finish |
| tb_pid_equivalence | VHDL | 2.91 | 5.14 | 300,230 ns | finish |
| tb_motor_equivalence | VHDL | 3.82 | 5.68 | 618,070 ns | finish |
| tb_reset_sync_vhdl | VHDL | 2.23 | 6.10 | 55,001 ps | stop |
| tb_mac_pe_vhdl | VHDL | 1.72 | 5.12 | 60 ns | stop |
| tb_fft_npu_native_vhdl | VHDL | 2.58 | 6.32 | 164,240 ns | stop |
| tb_pwm_scope_vhdl | VHDL(따로 실행) | 2.03 | 5.07 | 757,070 ns | finish |
| tb_reset_sync | SV | 1.86 | 6.39 | 130 ns | finish |
| tb_reset_sync_equivalence | SV | 2.14 | 6.13 | 200,030,500 ps | finish |
| tb_mac | SV | 1.63 | 5.06 | 1,310,820 ns | finish |
| tb_mac_pe_equivalence | SV | 1.74 | 5.57 | 2,000,020 ns | finish |
| tb_npu_2pe | SV | 2.04 | 6.73 | 385,710 ns | finish |
| tb_npu_2pe_equivalence | SV | 2.18 | 8.27 | 2,000,020 ns | finish |
| tb_fft64_features | SV | 2.52 | 7.53 | 3,474,370 ns | finish |
| tb_fft64_features_equivalence | SV | 3.75 | 9.28 | 4,000,020 ns | finish |
| tb_vibration_core | SV | 2.25 | 4.99 | 283,050 ns | finish |
| tb_vibration_core_equivalence | SV | 4.97 | 13.24 | 4,000,020 ns | finish |
| tb_mpu_reg_spi | SV | 3.34 | 5.81 | 1,287,220 ns | finish |
| tb_mpu_reg_spi_equivalence | SV | 3.03 | 21.53 | 4,000,020 ns | finish |
| tb_axi_vibration_top | SV | 3.43 | 5.76 | 211,620 ns | finish |
| tb_axi_vibration_top_equivalence | SV | 5.44 | 38.74 | 4,000,021 ns | finish |
| tb_encoder_quadrature | SV | 2.37 | 6.34 | 717,020 ns | finish |
| tb_encoder_quadrature_equivalence | SV | 2.79 | 12.02 | 4,000,020 ns | finish |
| tb_unsigned_divider | SV | 2.75 | 14.22 | 7,874,790 ns | finish |
| tb_unsigned_divider_equivalence | SV | 2.41 | 15.91 | 4,000,020 ns | finish |
| tb_encoder_speed_hybrid | SV | 4.54 | 5.06 | 589,150 ns | finish |
| tb_encoder_speed_hybrid_equivalence | SV | 3.92 | 13.28 | 4,000,020 ns | finish |

컴파일 시간은 다음과 같다.

| 실행 | xvhdl (초) | xvlog (초) |
|---|---|---|
| VHDL 회귀 | 1.54 | 1.52 |
| SV 회귀 | 1.69 | 1.62 |
| tb_pwm_scope_vhdl 단독 | 1.51 | 1.47 |

측정은 한 번씩만 했다. 시간 제한값을 정하는 근거로 쓰기 전에 구현 단계에서 3회 측정한다(README 5절).

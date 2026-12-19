# 후속 개발 계획

작성 형식 작업(`docs/VHDL_CODING_STANDARD.md`, SV 작성 표준)은 2026-12-11에 끝났다.
이 문서는 그 뒤의 검증 능력, 자동화, 설계 품질, 하드웨어 아키텍처 개선 항목을 한곳에서 관리한다.

- 항목마다 다음을 적는다 : 현재 문제, 개선 필요성, 설계 영향, 검증 방법, 완료 판정 기준, 현재 상태, 미검증 사항, 선행 작업·의존 관계.
- 이 문서에 올린 것은 구현 승인이 아니다. 항목마다 제안을 승인받은 뒤 바꾸고, 검증 결과를 제출해 다시 승인받는다.
- `미검증`은 실행이나 측정으로 확인하지 않은 내용이다.

2026-12 v1 고정 : 아래 항목은 표의 상태에서 닫았다. 사용자가 다시 열기 전에는 진행하지 않는다. v2에서 같은 문제를 다루면 v2 문서에 새로 적는다.

## 요약

| 번호 | 항목 | 바꾸는 것 | 현재 상태 | 선행 |
|---|---|---|---|---|
| F1 | stop_button 비동기 정지 경로와 CDC | A : 문서·측정, B : RTL | A 분석 끝(보드 측정 안 함). B는 v1 고정으로 닫음 | B는 F2와 동등성 기준 재정의 |
| F2 | TB 판정 자동화와 시간 초과 | TB, 실행기 | 1단계 완료(2026-12-12 승인). 2단계 이후는 v1 고정으로 닫음 | F3 승인 |
| F3 | CLASS 레지스터 검증 공백 | TB (`tb_axi`) | 완료 (2026-12-11 승인) | 없음 |
| F4 | 합성 경고 유형별 분석 | 문서, 기준 목록 | 집계·분류까지 하고 닫음. 기준 목록은 만들지 않음 | 없음 |
| F5 | generic 유효 범위 검사 | RTL (동시 assert) | v1 고정으로 닫음 (제안 단계) | F2 권장 |
| F6 | SV 주석 오류 | SV 주석 | v1 고정으로 닫음 (제안 단계) | 없음 |
| F7 | 래퍼·구조도 생성기 | 도구, 생성물 | v1 고정으로 닫음 (제안 단계, 시제품 있음) | 없음 |
| F8 | 미사용 신호와 엔코더 구조 정리 | RTL | v1 고정으로 닫음 (제안 단계) | F2, F4 |
| F9 | FFT 작업 메모리 아키텍처 | RTL (구조) | v1 고정으로 닫음 (제안 단계) | F2, F4, 동등성 기준 재정의 |
| F10 | AXI 레지스터 독립 기대값 검증 확대 | TB (`tb_axi`) | v1 고정으로 닫음 (제안 단계) | F2 |

이전 판(2026-12-11 커밋 87f6a6e)의 절 번호와 새 번호 :

| 이전 절 | 새 위치 |
|---|---|
| 1 비동기 입력과 enabled | F1 |
| 2 SV판 엔코더 주석 | F6 |
| 3 TB 판정 자동화 | F2 |
| 4 generic 범위 검사 | F5 |
| 5 래퍼 생성기 | F7 |
| 6 `bounded_count`, 7 if/elsif, 8 엔코더 구조 | F8 (process 배치 이동은 뺐다) |
| 9 VSG 읽기 값 집합체 배치 | 마지막 절 (조치 없음) |
| 10 SV 동등성 TB 머리말 경로 | F6 |
| 11 커밋된 구조도 산출물 | F7 |

## F1. stop_button 비동기 정지 경로와 CDC

### 현재 문제

보드 입력과 기준 클럭 (`vivado/create_fourier.tcl`, `fourier/constraints/zybo_z7_20.xdc`) :

| 입력 | 기준 클럭 | 동기화 | 제약 |
|---|---|---|---|
| `reset_n` | proc_sys_reset `peripheral_aresetn`. `slowest_sync_clk` = FCLK_CLK0 = motor `clk` | 필요 없음 (같은 클럭) | 없음 (타이밍 분석 대상) |
| `stop_button` (`motor_stop`, K18) | 비동기 | 없음 | `set_false_path -from` |
| `sw[3:0]` (`motor_sw`) | 비동기 | U_RUN 2단 (`ASYNC_REG`) | `set_false_path -from` |
| `encoder_a`, `encoder_b` | 비동기 | 하위 모듈 2단 (`ASYNC_REG`) | `set_false_path -from` |
| `mpu_miso` | 비동기 (SPI) | 2단 | `set_false_path -from` |
| 출력 `motor_pwm`, `motor_in1`, `motor_in2`, `motor_armed`, `motor_fault` | — | — | `set_false_path -to` |

이전 판과 2026-12-11 보고에서 "실제로 비동기인 입력은 stop_button 하나"라고 적은 것은 틀렸다.
비동기 입력은 위 네 종류이고, 그중 동기화 없이 논리에 바로 들어가는 입력이 `stop_button` 하나다.

`stop_button`의 경로 (`fourier_motor_struct.vhd`, `motor_run_control_rtl.vhd`, `pwm_period_rtl.vhd`) :

1. 리셋 경로 :
   - `async_reset = not reset_n or stop_button` → U_RESET (비동기 인가, 해제 뒤 두 번째 에지에 동기 해제) → `rst`.
   - 하위 모듈은 `rst`를 `rising_edge` 안의 동기 조건으로 쓴다. 그래서 `rst`가 인가되는 순간은 이 레지스터들에게 비동기 변화다.
2. 구동 허가 경로 :
   - `enabled = armed and not rst and reset_n and not stop_button and not fault_latched` (U_RUN, 조합).
   - 핀 :
     - `motor_in1 = motor_armed = enabled`.
     - `motor_pwm`은 `pwm_output_comb_proc`에서 `enable = '1' and rst = '0'`일 때만 '1'이다.
     - 그래서 정지 입력이 들어오면 핀이 조합으로 바로 '0'이 된다.
   - 레지스터 :
     - U_PWM의 카운터와 duty latch가 `rst = '1' or enable = '0'`을 동기 조건으로 쓴다.
     - U_PID는 `controller_reset = rst or not enabled`를 쓴다.

정지 순간에 일어날 수 있는 것 (RTL 구조 기준, 측정 없음) :
- `rst`나 `enabled`를 동기 조건으로 쓰는 레지스터(U_PID, U_PWM, U_QUADRATURE, U_RUN, U_SAFETY)가 정지 에지에서 준안정이 될 수 있다.
  일부는 이전 값을, 일부는 리셋 값을 받을 수 있다.
- 그 사이 핀은 `stop_button` 항이 든 `enabled`로 막혀 있다. 그래서 핀에 영향이 나가지 않는다고 보지만 미검증이다.
- 핀까지의 조합 경로와 레지스터로 가는 경로가 모두 false path라 타이밍 분석을 하지 않는다.
- 해제 쪽 :
  - `rst`는 동기로 풀린다.
  - `armed`가 다시 '1'이 되려면 rst 뒤 4클럭, SW0 OFF, SW0 ON을 거쳐야 한다. 버튼만 놓아서는 구동이 다시 시작되지 않는다.
- 클럭보다 짧은 잡음 펄스도 핀을 끊고 `rst`를 건다. 다시 구동하려면 재arm이 필요하다. 안전한 쪽으로의 오동작이다.

현재 안전성이 입증되었다고 보지 않는다.

### 개선 필요성

모터 구동을 끊는 안전 정지 경로인데, 준안정의 영향, 핀 차단 지연, 채터링 반응이 측정된 적이 없다.
`reset_n`이 실제로 비동기인 설계에 이 모듈을 재사용하면 같은 분석이 `reset_n`에도 필요하다.

### 설계 영향

- A (권장, RTL 변경 없음) : 지금 구조를 의도한 설계로 문서와 머리말에 적는다. 정지는 비동기로 바로, 해제는 동기와 명시적 재arm이다.
  정적 분석과 보드 측정으로 남는 위험을 확인한다.
- B (구조 변경, 별도 승인) :
  - 핀의 비동기 차단은 그대로 둔다.
  - 레지스터 쪽에는 2단 동기화한 정지 신호(필요하면 디바운스)와 인가도 동기인 리셋을 쓴다.
  - 레지스터 리셋이 1 ~ 2클럭 늦어진다. 그래서 Verilog 참조, SV판과의 클럭 단위 동등성이 깨진다.
    세 판을 함께 바꾸고 동등성 기준을 다시 정해야 한다.

### 검증 방법

- 정적 분석 :
  - 합성·구현 뒤 `report_cdc`, `report_methodology`, `report_exceptions`로 `motor_stop`에서 나가는 경로를 찾고 분류한다.
  - false path가 의도한 경로에만 걸리는지 확인한다.
- 시뮬레이션 :
  - 정지 펄스를 클럭 안의 여러 위상과 여러 폭(클럭보다 짧은 펄스 포함)으로 넣는다.
  - 핀이 같은 시각에 '0'이 되는지, 해제 뒤 재arm 전에는 구동하지 않는지 확인한다.
  - 시뮬레이션은 준안정을 재현하지 못하므로 기능만 확인한다.
- 보드 (가능할 때) : 오실로스코프로 K18 → `motor_pwm`·`motor_in1` 지연, 채터링, 짧은 펄스 반응을 측정한다.

### 완료 판정 기준

- A :
  - 의도한 동작, 제약, 남는 위험이 문서에 있다.
  - `report_cdc`에서 정지 경로가 모두 식별되고 분류된다.
  - 위상·폭 스윕 TB가 PASS다.
  - 보드 측정 결과가 있거나, 측정하지 못한 항목이 미검증으로 남아 있다.
- B : A에 더해 다음을 만족한다.
  - 레지스터가 비동기 정지를 직접 표본하는 경로가 `report_cdc`에서 0이다.
  - 새 동등성 기준, 결함 주입, 합성 비교를 통과한다.

### 현재 상태

A 분석 끝(보드 측정 안 함). B는 v1 고정으로 닫음.

이 절의 구조 분석만 했다. RTL을 바꾸지 않았고 `report_cdc`도 실행하지 않았다. 보드 측정도 하지 않았다.

### 미검증 사항

- 정지 에지의 준안정 발생 여부와 영향
- 핀 차단 지연
- 채터링과 짧은 펄스 반응
- `report_cdc` 결과

### 선행 작업·의존 관계

- A는 바로 할 수 있다. 보드 측정에는 보드와 계측기가 필요하다.
- B는 F2(판정 자동화)와 동등성 기준 재정의를 먼저 승인받아야 한다.

## F2. TB 판정 자동화와 시간 초과

### 현재 문제

- VHDL TB는 `assert … severity failure`로, `fourier/tb_vhdl/`의 SV TB는 `$display("TEST FAIL …")`와 `$finish`로 처음 실패에서 끝난다.
- `run_vhdl_validation.py`와 `run_sv_regression.py`의 판정 :
  - 출력에 `TEST PASS <이름>`이 있고 실패 문구가 없으면 통과로 본다.
  - 처음 실패한 TB에서 멈추므로 뒤의 TB는 실행되지 않는다.
- xsim은 assert가 실패해도 종료 코드가 0이다. `tb_reset_sync_vhdl` 시제품에서 확인했다.

| TB | 시간 초과 | report 없는 assert | 회귀 러너 |
|---|---|---|---|
| `tb_reset_sync_vhdl` | 없음 (고정 횟수 클럭 대기만) | 0 / 8 | `run_vhdl_validation.py` |
| `tb_mac_pe_vhdl` | 없음 (고정 횟수 클럭 대기만) | 0 / 5 | `run_vhdl_validation.py` |
| `tb_fft_npu_native_vhdl` | done 대기에 한도 (`for 20 us`, `for 1 us`) | 0 / 7 | `run_vhdl_validation.py` |
| `tb_pwm_scope_vhdl` | 2 ms (`timeout_proc`) | 6 / 9 | 목록에 없음 (따로 실행) |

`tb_reset_sync_vhdl` 시제품 결과 (저장소 밖, 자극·기대값·판정 기준은 그대로 둠) :

| 경우 | 현재 TB (첫 실패에서 종료) | 시제품 (실패 누적) |
|---|---|---|
| 정상 | TEST PASS | TC1 ~ TC3 PASS, assert 8개 통과, TEST PASS |
| 결함 V5 | `TC2 FAIL` 한 줄에서 멈춤 | TC2 2개 중 1개, TC3 4개 중 2개 실패, 처음 실패 TC2 |
| 결함 V6 | `TC1 FAIL`에서 멈춤 | TC1만 실패, TC2·TC3 통과 |
| 멈춤 (timeout 20 ns) | 감시 없음 | `TEST FAIL … timeout` |
| 실제 러너 | – | 정상 PASS(종료 코드 0), V5 FAIL(종료 코드 1) |

### 개선 필요성

- 어느 TC가 실패했는지 바로 알아야 한다.
- 멈춘 시험과 결과가 빠진 시험을 실패로 잡아야 한다.
- 회귀 한 번에 모든 TB의 결과를 얻어야 한다.

### 설계 영향

- RTL은 바꾸지 않는다. TB와 실행기만 바꾼다.
- 자극, 기대값, 판정 기준은 유지한다. 출력 문구는 바뀐다.
- 모든 TB를 실패 누적 방식으로 바꾸지는 않는다.
  - 앞 TC가 실패하면 뒤 TC가 연쇄로 실패하는 TB가 있다. 예 : 같은 처리 결과를 이어서 읽는 경우.
  - 그런 TB는 처음 실패에서 끝내는 편이 원인을 흐리지 않는다.
- 정할 것 : VHDL `assert`에는 else 블록이 없다. 시제품의 `check(조건, "TCn FAIL: …")` procedure가 SV 표준의 "검사를 task로 숨기지 않는다"와 맞는지 정해야 한다.

### 검증 방법

1. 먼저 실험으로 확인한다.
   - XSim에서 assert severity(note, warning, error, failure)별 계속 여부와 종료 코드.
   - `std.env.finish(status)`, `std.env.stop`, SV `$fatal`, `$finish`의 종료 코드.
   - 실행기가 로그를 어떻게 판정하는지.
2. TB마다 TC 독립성과 연쇄 실패 가능성을 검토하고, 누적·첫 실패 종료 중 하나를 고른다.
3. 기존 결함 주입 결과(검출 여부와 처음 실패한 TC)가 바뀌지 않는지 확인한다.
4. 멈춤 결함으로 시간 초과 FAIL을 확인하고, 결과 줄을 지운 로그로 결과 누락 FAIL을 확인한다.

### 완료 판정 기준

- 회귀 TB 전부가 TC별 PASS/FAIL과 집계를 출력한다.
- 실행기가 시간 초과, 결과 누락, 시뮬레이터 오류를 FAIL로 판정한다. 종료 코드가 판정과 일치한다.
- 실행기가 실패한 TB 뒤의 TB도 실행하고 전체 결과를 남긴다.
- `tb_pwm_scope_vhdl`이 회귀에 들어가고 assert 9개 모두 TC를 밝히는 실패 문구를 낸다.
- 기존 결함 주입의 검출 결과가 같거나 늘어난다.

### 현재 상태

1단계 완료(2026-12-12 승인). 2단계 이후는 v1 고정으로 닫음.

1단계 기록은 [f2_stage1_2026-12-11](evidence/f2_stage1_2026-12-11/README.md)에 있다. 제안 단계에서는 `tb_reset_sync_vhdl` 시제품 결과만 있었다.

### 미검증 사항

- `std.env.finish(status)`로 종료 코드를 바꿀 수 있는지
- severity별 XSim 동작

### 선행 작업·의존 관계

F3 결과가 승인된 뒤 진행한다. F1-B, F5, F8, F9의 검증에 쓰인다.

## F3. CLASS 레지스터 검증 공백

### 현재 문제

- VHDL판 `tb_axi`는 레지스터 28개 중 12개만 읽고, CLASS(0x008)와 `class_valid`·`class_id` 핀을 확인하지 않는다.
- CLASS 주소를 0x018로 옮긴 결함 E12를 놓쳤다.
- FEATURE_0과 LOGIT_0은 DUT가 BRAM에 쓴 값과 비교한다. 독립 기대값이 아닌 순환 검증이다.
- SV판 단위 시험은 CLASS를 Golden과 비교하지만 DUT 내부 신호를 참조해서 VHDL판에 그대로 쓸 수 없다.
- 언어 간 동등성 시험은 참조 설계와 비교하는 차분 검증이라, 세 판이 같은 실수를 하면 잡지 못한다.

### 개선 필요성

CLASS는 펌웨어가 읽는 분류 결과이고 `class_valid`·`class_id`는 모터 안전 블록으로 가는 결과 스트림이다.

### 설계 영향

`fourier/tb_vhdl/tb_axi.sv`에 TC4를 더한다. RTL과 기존 TC1 ~ TC3은 바꾸지 않는다.

### 검증 방법

정상 RTL 회귀, 기존 결함 18개와 CLASS 관련 신규 결함 재주입, 개선 전·후 검출 비교.

### 완료 판정 기준

- 정상 RTL에서 기존·신규 TC가 PASS다.
- E12를 `tb_axi`가 검출한다.
- 기존 결함의 검출 결과가 줄지 않는다.
- VHDL·SV 회귀가 PASS이고 RTL diff가 없다.

### 현재 상태

완료 (2026-12-11 승인). 결과는 `docs/evidence/class_verification_2026-12-11/`에 있다.

- TC4(하위 6개, 판정 지점 20개)를 더했다. 기존 TC1 ~ TC3과 판정 방식은 그대로다.
- 정상 RTL : VHDL 회귀 13개, SV 회귀 20개 PASS.
- 결함 주입 :
  - 기존 18개 : `tb_axi` 단독 3개 → 5개 (E3, E12 추가). 지정 시험과 합치면 18개 모두.
  - CLASS 관련 신규 11개 : `tb_axi` 단독 1개 → 11개, VHDL 회귀 5개 → 11개.
  - 두 결함 집합의 검출률은 따로 읽는다. 어느 쪽도 설계 전체의 검증 커버리지가 아니다.
  - E3은 MAC 결함이 class를 바꿔 잡힌 간접 검출이다.

### 미검증 사항

- CLASS가 바뀌는 정확한 클럭 (명세가 정하지 않음)
- 나머지 레지스터와 FEATURE·LOGIT의 독립 기대값은 F10으로 넘겼다.

자세한 내용은 증거 README 5절에 있다.

### 선행 작업·의존 관계

없음. F2는 이 항목 승인 뒤 진행한다.

## F4. 합성 경고 유형별 분석

### 현재 문제

xc7z020 out-of-context 합성 5개 top의 경고. 정리 전(38eed2a)과 정리 뒤 최종 합성 로그를 같은 방법으로 셌고, 경고 줄은 파일 경로·줄 번호를 빼면 같다.

| top | 발생 건수 | 고유 경고 (버스 비트 묶음) |
|---|---|---|
| `reset_sync` | 1 | 1 |
| `encoder_speed_hybrid` | 1 | 1 |
| `fourier_motor_control` | 4 | 4 |
| `axi_vibration_top` | 75 | 13 |
| `fault_latch` | 7 | 2 |
| 합계 | 88 | 21 |

CRITICAL WARNING은 0건이다.
2026-12-11 완료 보고는 본문에 `axi_vibration_top` 하나의 75건을 쓰고, 유형별 표에는 5개 top 합계(88건)를 넣어 범위가 섞였다.

| ID | 발생 | 대상 | 판단 |
|---|---|---|---|
| Synth 8-7080 | 5 (top마다 1) | 병렬 합성 조건 안내 | 도구 안내 |
| Netlist 29-101 | 1 (`axi_vibration_top`) | `fft64_features`의 원시 소자가 많아 floorplan에 불리 (계층 평탄화) | 도구 안내 |
| Synth 8-3917 | 31 (`axi_vibration_top` 25, `fault_latch` 6) | 상수 구동 포트 : `m_bram_addr`의 [31:12]·11·9·8·1·0, `consec_count[7:2]` | 의도 (word 정렬·주소 범위, `CONSEC` 기본값) |
| Synth 8-7129 | 44 (`axi_vibration_top`) | 부하 없는 포트 : `awprot`·`arprot` (top과 impl에 각각, 12비트), BRAM 읽기 데이터 [31:16] (top과 `vibration_core`에 각각, 32비트) | 의도 (AxPROT를 보지 않음, 샘플 16비트) |
| Synth 8-3936 | 5 (`fourier_motor_control` 3, `axi_vibration_top` 2) | 폭 축소 : `pid_controller_fsm`의 `proportional_scaled` 36→32·`filter_value` 64→18, `pwm_period_rtl`의 `scaled` 64→32, `fft64_features_fsm`의 `group_span` 7→6·`twiddle_index` 6→5 | F8 후보 |
| Synth 8-4767 | 2 (`axi_vibration_top`) | `fft_real_reg`, `fft_imag_reg`가 RAM으로 추론되지 않고 레지스터가 됨 | F9 |

### 개선 필요성

기준 목록이 없으면 새 경고가 기존 88건에 묻힌다.

### 설계 영향

문서, 기준 목록 파일, 비교 절차를 만든다. RTL은 바꾸지 않는다.

### 검증 방법

합성할 때마다 (ID, 대상) 목록을 기준 목록과 비교해 새로 생긴 항목과 사라진 항목을 보고한다.

### 완료 판정 기준

- 고유 경고 21개마다 판단(의도, 개선 후보, 도구 안내)과 근거가 기준 목록에 있다.
- 합성 비교 절차가 이 목록을 쓴다.
- CRITICAL WARNING 0을 유지한다.

### 현재 상태

집계·분류까지 하고 닫음. 기준 목록은 만들지 않음.

집계와 분류만 했다 (이 절). 기준 목록 파일과 비교 절차는 없다.

### 미검증 사항

블록 디자인 전체의 합성·구현 단계 경고

### 선행 작업·의존 관계

없음. F8, F9의 결과 확인에 쓰인다.

## F5. generic 유효 범위 검사

### 현재 문제

아래 조건은 주석에만 있고 검사하는 assert는 없다.

| 파일 | generic | 조건 | 어기면 |
|---|---|---|---|
| `encoder_speed_rtl.vhd` | `COUNTS_FULL_SCALE`, `SAMPLE_HZ`, `CLK_HZ` | 1 ~ 8191, `CLK_HZ / (COUNTS_FULL_SCALE × SAMPLE_HZ)` < 2^20 | 경고 없이 값이 잘린다 |
| `fault_latch_rtl.vhd` | `CONSEC` | 1 ~ 255 (8비트 카운터) | 255 다음 0으로 넘친다 |
| `safety_supervisor_rtl.vhd` | `TRIP_CONSEC` | 1 ~ 255 (8비트 카운터) | 같다 |
| `unsigned_divider_rtl.vhd` | `WIDTH` | 2 ~ 64 (count 6비트) | 비트 수를 셀 수 없다 |
| `encoder_quadrature_rtl.vhd` | `TIMEOUT_MS`, `CLK_HZ` | (CLK_HZ / 1000) × TIMEOUT_MS < 2^31 | 정수 넘침 (어떻게 드러나는지 미검증) |
| `mpu_spi_fsm.vhd` | `CLK_HZ`, `SPI_HZ` | `SPI_HZ` ≥ 1, `CLK_HZ + 2 × SPI_HZ - 1` < 2^31 | 0 나누기 또는 정수 넘침 |

### 개선 필요성

재사용 IP라면 잘못된 설정이 합성·시뮬레이션 초기(elaboration)에 멈춰야 한다.

### 설계 영향

- 각 architecture에 동시 assert `assert 조건 report "…" severity failure;`를 둔다. elaboration 때 한 번 평가된다.
- 하드웨어는 생기지 않을 것으로 보지만 미검증이다.
- SV판에도 같은 검사를 둘지 함께 정한다.

### 검증 방법

- 기본값으로 회귀를 돌린다.
- 조건마다 어기는 값으로 elaboration이 실패하는지 확인한다 (음성 시험).
- 합성 netlist를 비교한다.

### 완료 판정 기준

- 위 조건마다 어기는 값에서 elaboration이 실패하고 원인을 밝히는 문구가 나온다.
- 기본값 회귀와 netlist가 같다.

### 현재 상태

v1 고정으로 닫음 (제안 단계).

### 미검증 사항

- netlist 영향
- 범위 밖 값에서의 실제 동작

### 선행 작업·의존 관계

F2가 있으면 음성 시험도 자동으로 판정할 수 있다.

## F6. SV 주석 오류

### 현재 문제

작성 형식이 아니라 내용이 틀린 주석이다.

1. `fourier/rtl/motor/encoder_speed_hybrid.sv` : VHDL판에서 고친 두 설명이 남아 있다. 두 판의 동작은 같다 (`tb_encoder_speed_hybrid_equivalence`).

   | 위치 | 현재 | 제안 |
   |---|---|---|
   | 46줄 `speed` 포트 | `속도 0 ~ 4096 (speed_valid 클럭에만 바뀜)` | `속도 0 ~ 4096 (speed_valid 클럭에 바뀌고 rst면 0)` |
   | 177줄 입력 동기화 | `A 상승 → 2클럭 뒤 pulse '1'` | 아래 두 줄 |

   ```
   sync[0]이 A의 새 값을 표본한 에지 S → 에지 S + 1에 pulse '1', 에지 S + 2에 다른 순차 논리가 받는다.
   실제 입력은 셋업·홀드를 지키면 1클럭 초과 2클럭 이하, 에지 가까이 와서 준안정이 되면 지연은 정해지지 않는다.
   ```

   근거는 `docs/evidence/vhdl_style_2026-12-10/`의 엔코더 시점 확인(`encoder_timing_events.txt`)이다.

2. SV 동등성 TB 머리말의 DUT 경로가 지금 없는 파일을 가리킨다. 컴파일 목록은 러너가 따로 정하므로 주석만 틀렸다.

   | TB | 머리말 경로 | 실제 경로 |
   |---|---|---|
   | `tb_fft64_features_equivalence.sv` | `fourier/rtl/fft/fft64_features.sv` | `fourier/rtl/accel/fft64_features.sv` |
   | `tb_mac_pe_equivalence.sv` | `fourier/rtl/npu/mac_pe.sv` | `fourier/rtl/accel/mac_pe.sv` |
   | `tb_npu_2pe_equivalence.sv` | `fourier/rtl/npu/npu_2pe.sv` | `fourier/rtl/accel/npu_2pe.sv` |
   | `tb_vibration_core_equivalence.sv` | `fourier/rtl/core/vibration_core.sv` | `fourier/rtl/accel/vibration_core.sv` |

### 개선 필요성

같은 블록의 두 판 설명이 서로 다르고, 머리말 경로를 따라가면 파일이 없다.

### 설계 영향

주석만 바뀐다. 동작은 바뀌지 않는다.

### 검증 방법

주석을 뺀 SV 토큰 비교, SV 회귀

### 완료 판정 기준

토큰이 같고, SV 회귀가 PASS이며, 머리말 경로가 모두 실제 파일을 가리킨다.

### 현재 상태

v1 고정으로 닫음 (제안 단계).

### 미검증 사항

없음

### 선행 작업·의존 관계

없음. SV 작성 표준의 승인 범위다.

## F7. 래퍼·구조도 생성기

### 현재 문제

1. `tools/generate_vhdl_wrappers.py` :
   - generic·port 절을 `;`와 `:`로 나눠 이름을 모은다. 괄호 짝을 셀 때 주석 안까지 읽는다.
   - 저장소 밖 사본에서 시험했다.
     - 포트 주석에 `:`, `;`, 영문 단어가 있으면 오류 없이 주석 속 단어를 포트로 더했다.
       더해진 단어는 `Clock`, `input`, `from`, `FCLK_CLK0`이고, 포트 수는 42개가 됐다.
     - 짝 없는 괄호나 주석 속 `end entity;`가 있으면 생성기가 멈췄다.
   - 그래서 `fourier_motor_struct.vhd`와 `axi_vibration_struct.vhd`의 entity 안 주석은 한글과 숫자만 쓴다.
   - 커밋된 래퍼 2개는 생성기 출력에 VSG 형식을 한 번 더 적용한 결과다. 다시 생성하면 연결은 같지만 예약어 대소문자, 조건 괄호 같은 형식이 달라진다.
     작성 표준의 예외로 남아 있다.
2. 구조도 생성물 :
   - `docs/architecture`의 매니페스트와 `docs/state_diagrams/README.md`·매니페스트는 HEAD에서 다시 생성한 결과와 이미 다르다. 형식 작업 전부터 그랬다.
   - 지금 파일로 다시 생성하면 다음이 바뀐다 (두 생성기 모두 PASS) :
     - 원본 해시
     - `port_connections.csv`의 한 칸 (`DOWNTO` → `downto`)
     - FFT 상태도 `WRITE_STATE` 천이 조건의 괄호 표기. 상태와 천이는 같다.

### 개선 필요성

주석 제약은 모르면 밟기 쉬운 함정이다. 커밋된 생성물이 생성기 출력과 다르면 어느 쪽이 맞는지 판단하기 어렵다.

### 설계 영향

- 도구와 생성물만 바뀐다.
- 래퍼 생성기 시제품 : 주석을 같은 길이의 공백으로 가린 사본에서 구조를 찾고, 복사는 원문에서 한다.
  - HEAD와 현재 struct 두 개에서 기존 생성기와 출력 파일 4개가 바이트까지 같았다.
  - 위 문제 사례 세 가지에서 generic 4개와 port 38개를 정확히 뽑았다.
- 정할 것 :
  - 래퍼를 다시 생성할지, 생성기 출력을 표준 형식으로 맞출지, 생성 절차에 VSG를 넣을지.
  - 구조도 생성기가 조건의 바깥 괄호를 벗기게 할지.

### 검증 방법

- 기존 출력과 바이트 비교
- 문제 사례 세 가지
- 래퍼 연결 비교, VHDL 회귀, 합성 netlist 비교
- 구조도 재생성 뒤 상태·천이 비교

### 완료 판정 기준

- 주석 내용과 관계없이 generic·port를 정확히 뽑는다.
- 다시 생성한 래퍼의 연결과 netlist가 같다.
- 커밋된 생성물이 생성기 출력과 같다.

### 현재 상태

v1 고정으로 닫음 (제안 단계). 래퍼 생성기 시제품은 저장소 밖에 있다.

### 미검증 사항

없음 (시제품 결과는 위와 같다)

### 선행 작업·의존 관계

없음

## F8. 미사용 신호와 엔코더 구조 정리

### 현재 문제

1. `bounded_count` (`fourier/vhdl/encoder_speed_rtl.vhd`) :
   - 13비트 신호를 선언하고 `window_speed_comb_proc`에서 대입만 하며, 읽는 곳이 없다.
   - SV판과 Verilog 참조에서는 같은 이름의 신호를 곱셈 입력으로 읽는다.
   - 신호와 대입을 지운 판을 합성해 보니 netlist, LUT 260, FF 347, DSP 1, 경고가 같았다.
2. 필요보다 넓게 선언된 신호 5개 : F4의 Synth 8-3936 행이다. 합성이 잘라내고 있다.
3. 마지막 대입 우선 구조 (`encoder_speed_rtl.vhd`) :

   | process | 현재 우선순위 | if/elsif 형태 |
   |---|---|---|
   | `period_count_proc` | rst → pulse → 증가 | `if pulse … elsif (have_edge and 최댓값 아님) …` |
   | `window_count_proc` | rst → sample_tick → 증가 | `if sample_tick … elsif (pulse and 최댓값 아님) …` |
   | `period_speed_proc` | rst → 시간 초과 → divider_done | `if 시간 초과 … elsif divider_done …` |
   | `speed_snapshot_proc` | rst → pending 해제 → tick | 저장 값과 `speed_calc_pending`을 나눠야 같은 동작이 된다 |

   `speed_snapshot_proc`은 tick 클럭이면 pending 해제 클럭에도 값을 저장한다. 한 if/elsif로 묶으면 이 저장이 빠진다.
4. 엔코더 조합 구조 :
   - `speed_limit_comb_proc`이 고속 경로 2단계 값과 저속 경로 필터 목표를 함께 만든다.
   - 시간 초과 비교식 `period_count >= TIMEOUT_CLOCKS - 1`이 `period_speed_proc`과 `speed_snapshot_proc`에 따로 있다.
5. 인터페이스상 쓰지 않는 신호 : `awprot`·`arprot`, BRAM 읽기 데이터 [31:16], `hidden`(BRAM word 260 ~ 263으로만 나감).
   AXI·BRAM 인터페이스와 BRAM 결과 배치 때문에 유지한다. 문서에만 적는다.

process 배치 이동(표준 7절 순서)은 작성 형식 작업 종료에 따라 이 항목에서 뺐다.

### 개선 필요성

읽지 않는 신호와 넓은 선언은 읽는 사람에게 없는 기능을 암시한다. 우선순위가 대입 순서에 숨어 있으면 고치다 틀리기 쉽다.

### 설계 영향

- 1·2 : 동작과 netlist가 같을 것으로 본다. 1은 확인했고, 2는 미검증이다.
- 3·4 :
  - 동작이 같도록 바꾼다. netlist는 달라질 수 있다.
  - VHDL판만 바꾸면 SV판·Verilog 참조와 구조가 달라진다. 세 판을 함께 바꿀지 정한다.

### 검증 방법

- 토큰 비교(바뀐 줄만 다름)
- 동등성 시험, 결함 주입
- netlist·사용률 비교
- netlist가 달라지면 시뮬레이션 근거로 판단한다. 형식 등가 도구는 없다.

### 완료 판정 기준

- 1·2 : netlist가 같다.
- 3·4 : 동등성·결함 주입 결과가 같고, 사용률 변화가 설명된다.

### 현재 상태

v1 고정으로 닫음 (제안 단계).

### 미검증 사항

2의 netlist 영향, 3·4의 netlist 변화

### 선행 작업·의존 관계

F2(판정 자동화), F4(경고 기준 목록)

## F9. FFT 작업 메모리 아키텍처

### 현재 문제

- `fft64_features_fsm.vhd`의 작업 메모리 `fft_real`·`fft_imag`(64 × 16비트 × 2 = 2,048비트)가 RAM으로 추론되지 않고 레지스터가 된다 (F4의 Synth 8-4767).
- Vivado가 든 이유 : 한 process에서 서로 다른 포트로 여러 번 쓴다. 버터플라이가 클럭마다 두 주소에 쓰기 때문이다.
- `axi_vibration_top` 합성은 LUT 7,298, FF 2,893이다. 계층을 평탄화해 합성했기 때문에, 이 메모리와 읽기 mux가 몇 개를 차지하는지는 측정하지 않았다.

### 개선 필요성

면적이 가장 크게 줄어들 수 있는 후보다. 재사용 IP로서 메모리 크기를 키울 때도 레지스터 구현은 맞지 않는다.

### 설계 영향

- 분산 RAM은 쓰기 포트가 하나라 지금 일정(클럭마다 두 쓰기)을 그대로 쓸 수 없다.
- true dual-port BRAM은 쓰기 두 포트가 되지만 읽기가 1클럭 늦다. 그래서 일정(A + 800)이 바뀐다.
- 실수부·허수부를 묶거나 뱅크를 나누는 방법도 있다.
- 어느 방법이든 Verilog 참조·SV판과의 클럭 단위 동등성이 깨질 수 있다.
  결과(특징, logit, class) 단위의 동등성 기준이 필요하다.
- 처리 시간(833클럭, TOTAL_CYCLES)이 바뀌면 모듈 문서와 펌웨어 확인이 필요하다.

### 검증 방법

- 먼저 계층을 유지한 합성으로 메모리가 차지하는 LUT·FF를 측정한다.
- 대안별 처리 시간과 자원을 비교한다.
- Golden 20개 결과 비교, 새 동등성 기준, 결함 주입, 타이밍

### 완료 판정 기준

- 측정된 자원이 줄어든다.
- Golden 20개 결과가 같다.
- 새 처리 시간이 명세와 펌웨어에 반영되고 타이밍을 만족한다.

### 현재 상태

v1 고정으로 닫음 (제안 단계).

### 미검증 사항

메모리가 차지하는 자원, 대안별 처리 시간과 자원

### 선행 작업·의존 관계

F4, F2, 그리고 동등성 기준 재정의 승인

## F10. AXI 레지스터 독립 기대값 검증 확대

### 현재 문제

F3 뒤에도 VHDL판 `tb_axi`에 다음 공백이 남아 있다 (`docs/evidence/class_verification_2026-12-11/register_coverage.md`).

- 읽지 않는 레지스터 15개 :
  - TOTAL_CYCLES, NPU_CYCLES, FEATURE_1 ~ 3, LOGIT_1
  - 0x050 ~ 0x064 모터 상태 6개
  - CONTROL·SPI_COMMAND·HEARTBEAT 읽기 값
- FEATURE_0, LOGIT_0은 DUT가 BRAM에 쓴 값과 비교한다 (순환 검증).
- 고정 입력 때문에 비트 순서를 구별하지 못하는 레지스터가 있다 :
  - STATUS bit 3 ~ 6 (확인하지 않음)
  - QUAD_STATUS (네 비트가 모두 1)
  - SPI_STATUS 데이터 (0)
  - 모터 상태 입력 (0)

### 개선 필요성

레지스터 맵은 펌웨어와의 인터페이스다. 지금은 이 공백을 SV판 단위 시험과 참조 비교(동등성 시험)가 대신 메우고 있다.
VHDL판에는 독립 기대값 근거가 없다.

### 설계 영향

TB만 바뀐다. 방법은 두 가지다.

- (가) `tb_axi`에 TC를 더한다.
  - FEATURE·LOGIT은 `features.mem`·`logits.mem`, 클럭 수는 명세 값 833·18과 비교한다.
  - 상태 입력은 레지스터마다 다른 값으로 바꿔 비트 배치를 확인한다.
- (나) SV판 단위 시험의 내부 신호 참조(SVA 1개, 검사 2곳 이상)를 포트 관측으로 바꿔 VHDL판에도 쓴다.
  이렇게 하면 SV판 시험이 바뀌므로 그 승인 범위에 걸린다.

### 검증 방법

정상 회귀, 기존 결함 18개와 CLASS 결함 11개 재주입, 레지스터 주소·비트 배치·순환 비교를 노린 신규 결함 주입

### 완료 판정 기준

- 28개 레지스터가 모두 명세나 독립 모델 값과 비교된다.
- 순환 비교가 남지 않는다.
- 기존 결함 검출이 줄지 않는다.

### 현재 상태

v1 고정으로 닫음 (제안 단계).

### 미검증 사항

(나)의 재사용 가능성

### 선행 작업·의존 관계

F2(판정 자동화). TC가 많아지므로 TC별 판정과 집계가 먼저 있는 편이 낫다.

## 작성 형식 작업에서 남은 기록 (조치 없음)

`fourier/vhdl/axi_registers_rtl.vhd`의 STATUS, SPI_STATUS, QUAD_STATUS 읽기 값은 `(31 downto n => '0') & …` 집합체다.

- 120자 안에 넣으려면 여러 줄로 나눠야 한다.
- VSG 규칙 `sequential_009`, `sequential_402`가 한 가지 배치만 허용해서 읽기 어렵다.
- 규칙을 완화한 설정을 시험했으나 `sequential_402`가 여전히 실패해 `tools/vhdl_style.yaml`은 바꾸지 않았다.

작성 형식 작업이 끝났으므로 조치하지 않는다. 나중에 이 파일을 기능상 고칠 때 비트 배치를 상수나 별칭으로 먼저 만드는 방법을 함께 검토한다.

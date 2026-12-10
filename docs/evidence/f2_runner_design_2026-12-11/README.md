# F2 검증 자동화 : 분석, 실험, 설계 (2026-12-11)

상태 : 2026-12-11 조건부 승인. 이 문서의 커밋과 9절 1단계 구현만 승인됐다. 2단계부터는 1단계 결과를 검토한 뒤 승인받는다.

승인 조건은 다음과 같다.

- 시간 제한은 3회 실측한 뒤 확정한다. 컴파일·엘라보레이션·실행의 제한을 따로 두고, 초과하면 프로세스 그룹을 끝낸다. 하위 프로세스가 남는지 확인한다.
- 경고를 모두 FAIL로 보지 않는다. 실패를 뜻하는 경고와 허용되는 경고를 근거에 따라 나눈다.
- 자체 시험에는 판정 규칙을 만들 때 쓰지 않은 새 오류 사례를 넣는다.
- 게이트(`gates.py`, `run_simulations.tcl`)는 이번에 바꾸지 않는다. 지금은 VHDL 회귀만 게이트 안에 있다. SV와 VHDL을 묶은 게이트는 별도 단계로 제안한다.
- tb_pwm_scope_vhdl은 TB를 바꾸지 않고 회귀에 넣는 방향만 승인됐다. 메시지, 검사 위치, 내부 시간 초과 변경은 별도 승인 대상이다.
- 결함 주입 실행기가 저장소에 없는 점은 후속 재사용·재현성 항목으로 관리한다.

- 프로젝트 TB, 실행기, RTL은 바꾸지 않았다.
- 실험 근거는 [xsim_behavior.md](xsim_behavior.md)에 있다.

## 1. 현재 구조

```
python tools/run.py sim
 └ vivado -mode batch -source vivado/run_simulations.tcl      로그 reports/vivado_sim.log
    ├ gate clear sim       tools/gates.py : reports/sim.pass 삭제
    ├ gate check matlab    reports/matlab.pass = 현재 트리 digest 인지 확인
    ├ exec tools/run_vhdl_validation.py        ← 게이트가 실행하는 회귀는 이것 하나 (13개)
    │   ├ 입력 해시 (실행 전)
    │   ├ build/vhdl_validation/run_* 새 폴더, data/*.mem 복사, 기준 Verilog를 *_ref.v로 복사
    │   ├ xvhdl 1회 (VHDL_ORDER 22개 + VHDL TB), xvlog 1회 (기준 모델 + SV TB)
    │   ├ 시험마다 xelab → xsim -runall → 문구 판정 → 첫 실패에서 예외로 중단   [P1 P2 P3 P5 P6]
    │   ├ 입력 해시 (실행 후) 비교
    │   └ validation.json (모두 PASS일 때만 작성)                             [P6]
    ├ gate mark sim        트리 digest를 reports/sim.pass에 기록
    └ "XSIM VHDL REGRESSION PASS fourier"

게이트 밖 (수동 실행)
 ├ tools/run_sv_regression.py        SV 단위·동등 20개, 구조는 위와 같음      [P1 P2 P5 P6]
 ├ tools/capture_vhdl_waveforms.py   대표 5개 WDB/VCD, tb_pwm_scope_vhdl 포함  [P10]
 ├ tb_pwm_scope_vhdl                 어느 회귀에도 없음                       [P7]
 └ 결함 주입                          저장소에 실행기 없음 (작업 사본에서 트리 복사 후 실행기 호출)
```

### 1.1 실행기 비교

| 항목 | run_vhdl_validation.py | run_sv_regression.py | capture_vhdl_waveforms.py |
|---|---|---|---|
| 시험 등록 | `TESTS` 이름 → 경로 13개 | `TESTS` 20개 | `TESTS` 5개 |
| 설계 목록 | `VHDL_ORDER` 22개 | `fourier/rtl/rtl.f` + VHDL을 `*_vhd`로 이름 바꾼 사본 | `VHDL_ORDER` |
| 기준 모델 | `reference/verilog_2026-09/rtl` → `*_ref.v` | 같음 (`*_ref`) | 없음 |
| 사전 검사 | Vivado 실행 파일 | + 생성 상수와 `config/constants.json` 일치 | Vivado 실행 파일 |
| 작업 폴더 | 실행마다 새 폴더 | 실행마다 새 폴더 | 고정 폴더 재사용 |
| 컴파일 | xvhdl 1회 + xvlog 1회 | 같음 | 같음 |
| 엘라보레이션 | 시험마다 xelab | 같음 | `--debug all` |
| 실행 | `xsim -runall -log` | 같음 | `-tclbatch` (VCD 기록) |
| 도구 오류 | 종료 코드 ≠ 0 또는 `ERROR:`·`FATAL` 포함이면 예외 | 같음 | 같음 |
| 시험 판정 | `TEST PASS <이름>` 있고 `TEST FAIL` 없음 | + 정규식 `TEST FAIL\|FATAL\|^ERROR:\|^Error:` | VHDL과 같음, Python `assert`로 판정 |
| 실패 처리 | 첫 실패에서 예외, 나머지 미실행 | 같음 | 같음 |
| 시간 제한 | 없음 | 없음 | 없음 |
| 해시 | 입력 64개, 실행 전후 비교 | 입력 93개, 실행 전후 비교 | 입력 + WDB/VCD |
| 결과 파일 | `validation.json` : timestamp_utc, tool, status, note, tests, source_sha256 | + sv_modules, vhdl_renamed | + scope, waves |
| 게이트 | 공식 | 밖 | 밖 |

- 공통점 : 컴파일·엘라보레이션·실행 순서, `run()` 함수, 해시 계산과 결과 파일 작성이 세 파일에 거의 같은 코드로 복사돼 있다.
- 차이점 : 설계 목록, 이름 바꾼 사본, 상수 검사, 판정 정규식, 파형 기록이다.

### 1.2 회귀에 들어 있지 않은 TB

저장소에서 추적하는 TB 파일은 55개다. 어느 실행기에도 등록되지 않은 것은 다음과 같다.

| 분류 | 파일 | 판단 |
|---|---|---|
| 현재 TB | `fourier/tb_vhdl/tb_pwm_scope_vhdl.vhd` | 파형 수집 도구에만 있음. 회귀 편입 대상 (6절) |
| 기준 Verilog TB | `reference/verilog_2026-09/tb/*.v` 9개 | 2026-09 보드 검증 시점의 고정 기준이다. 실행 로그가 `docs/evidence/2026-09-17_tb_*.log`에 있다. 편입하지 않는다 |
| 증거 사본 | `docs/evidence/…/before/…` 7개, `timing_probes` 5개 | 증거 보존용이라 편입하지 않는다 |

### 1.3 개선점

| 번호 | 내용 | 근거 |
|---|---|---|
| P1 | 외부 시간 제한이 없어 끝나지 않는 TB에서 실행기도 끝나지 않는다 | 실험 V14, S12 |
| P2 | 두 실행기의 판정 문자열이 달라 같은 콘솔에 다른 판정을 낸다 | 실험 35경우 중 7경우 |
| P3 | `Error:`·`Failure:`·`Fatal:` 줄이 PASS 문구 앞이나 뒤에 있어도 PASS로 판정한다 | false PASS : VHDL 논리 10, SV 논리 3 |
| P4 | `$readmemh` 입력 파일이 없어도 경고만 나오고 PASS로 판정한다 | 실험 S16 |
| P5 | 컴파일·엘라보레이션·실행 오류가 모두 같은 예외라 상태로 구분되지 않는다 | 3절 |
| P6 | 첫 실패에서 멈춘다. 나머지 시험 결과와 집계가 없고, 실패한 실행에는 `validation.json`이 없다 | 코드 |
| P7 | tb_pwm_scope_vhdl이 회귀 밖에 있다 | 1.2 |
| P8 | `validation.json`을 현재 소스와 다시 대조하는 명령이 없다. 증거 폴더 사본은 수작업으로 대조했다 | CLASS 증거 작성 과정 |
| P9 | `run()`, 해시, 결과 작성 코드가 세 파일에 중복돼 있다 | 1.1 |
| P10 | 파형 도구는 고정 폴더를 재사용하고 Python `assert`로 판정한다(`python -O`이면 판정이 사라진다) | 코드 |
| P11 | 메시지 없는 assert는 실패해도 TC를 가릴 수 없다. 줄 번호가 나오지 않는다 | 실험 V17, V18, S07 |

## 2. XSim 실험 요약

자세한 표는 [xsim_behavior.md](xsim_behavior.md)에 있다.

- xsim 종료 코드는 시뮬레이션 안의 모든 실패에서 0이다. 종료 코드로 알 수 있는 것은 컴파일·엘라보레이션 오류와 없는 스냅숏뿐이다.
- VHDL `finish(1)`·`stop(1)`의 status는 밖으로 나오지 않는다. 따라서 TB 판정은 콘솔 문구로만 전달된다.
- `severity error`, `$error`, 즉시·동시 assertion 실패는 시뮬레이션을 멈추지 않는다. `severity failure`와 `$fatal`은 즉시 멈추지만 그 전에 출력된 PASS 문구는 남는다.
- 시간 초과로 끝낸 실행에는 `Exiting xsim` 줄이 없다. 프로세스 그룹을 끝내면 남는 프로세스가 없다.

## 3. 상태 집합 (제안)

| 상태 | 뜻 | 판정 조건 | 성공으로 셈 | 누가 고치나 |
|---|---|---|---|---|
| PASS | 시험 통과 | 4절 규칙을 모두 통과 | 예 | |
| FAIL | TB가 실패를 보고 | `TEST FAIL`, `Error:`·`Failure:`·`Fatal:` 줄, `ERROR: Assertion failed`, PASS·FAIL 문구 동시 | 아니오 | 설계 또는 TB |
| TIMEOUT | 외부 시간 제한 초과 | 시험별 `timeout_s`를 넘어 프로세스 그룹을 끝냄 | 아니오 | TB 또는 제한값 |
| COMPILE_ERROR | 컴파일 실패 | xvhdl·xvlog 종료 코드 ≠ 0 또는 `ERROR:` | 아니오 | 소스 |
| ELAB_ERROR | 엘라보레이션 실패 | xelab 종료 코드 ≠ 0 또는 `ERROR:` | 아니오 | 소스 |
| SIM_ERROR | 시뮬레이터 비정상 | xsim 종료 코드 ≠ 0(신호 종료 포함), `Exiting xsim` 없음, assertion이 아닌 `ERROR:`·`FATAL`, 입력 파일 열기 실패 | 아니오 | 환경·입력 |
| INCOMPLETE | 판정에 이르지 못함 | 정상 종료했으나 PASS 문구가 없거나, PASS 문구 뒤 `$finish`·`$stop` 줄이 없음 | 아니오 | TB |
| SKIP | 실행하지 않음 | 선택에서 빠짐, `--fail-fast`로 중단, 공통 컴파일 실패로 실행 불가 | 아니오 | |

- 공통 컴파일은 모든 시험이 한 번에 하므로, 컴파일이 실패하면 전체 상태를 COMPILE_ERROR로 하고 모든 시험을 SKIP(사유 : 컴파일 실패)으로 적는다.
- 전체 상태 : 등록된 모든 시험이 PASS일 때만 PASS다.
  - SKIP이 하나라도 있거나 `--test`로 일부만 고르면 전체는 PASS가 아니다(`selection: partial`). 게이트는 PASS가 아니면 표시를 남기지 않는다.
  - 프로세스 종료 코드는 전체 PASS일 때만 0이다. `run_simulations.tcl`과 `gates.py`는 지금처럼 종료 코드만 본다. 바꿀 필요가 없다.
- 결함 주입에서의 쓰임 : FAIL·TIMEOUT·SIM_ERROR·INCOMPLETE는 검출로 센다. COMPILE_ERROR·ELAB_ERROR는 결함 주입 자체가 잘못된 것(무효 결함)으로 따로 센다.

### 3.1 PASS로 판정하지 않아야 하는 경우와 막는 규칙

| 경우 | 상태 | 규칙 (4절 번호) | 실험 |
|---|---|---|---|
| 종료 코드 0이지만 assertion 실패 | FAIL | R6, R7 | V08, V17, S04, S07, S08, S15 |
| PASS 문구 뒤 오류 | FAIL | R6, R7 | V10, V11, S09, S17 |
| PASS·FAIL 문구 모두 없음 | INCOMPLETE | R9 | V12, S10 |
| 기대 결과(입력 파일) 누락 | SIM_ERROR | R5, 실행 전 입력 확인 | S16 |
| 오래된 결과 파일 | 판정에 쓰지 않음 | 새 폴더 + 현재 프로세스 출력만 판정, `verify`가 해시 대조 | 7절 시험 |
| 컴파일·엘라보레이션 실패 | COMPILE_ERROR, ELAB_ERROR | R1, R2 | 3절 |
| 시뮬레이터 비정상 종료 | SIM_ERROR, TIMEOUT | R3, R4 | V14, S12, V16 |

## 4. 판정 규칙 (위에서부터 처음 맞는 규칙으로 정한다)

| 번호 | 단계 | 조건 | 상태 |
|---|---|---|---|
| R1 | 컴파일 | 종료 코드 ≠ 0 또는 줄 머리 `ERROR:` | COMPILE_ERROR |
| R2 | 엘라보레이션 | 종료 코드 ≠ 0 또는 줄 머리 `ERROR:` | ELAB_ERROR |
| R3 | 실행 | 외부 시간 제한 초과 | TIMEOUT |
| R4 | 실행 | 종료 코드 ≠ 0, 또는 `Exiting xsim` 줄 없음 | SIM_ERROR |
| R5 | 실행 | `ERROR: Assertion failed`가 아닌 줄 머리 `ERROR:`·`FATAL`, 또는 `WARNING: File … cannot be opened` | SIM_ERROR |
| R6 | 실행 | `ERROR: Assertion failed`, 또는 줄 머리 `Error:`·`Failure:`·`Fatal:` (위치 무관) | FAIL |
| R7 | 실행 | `TEST FAIL` 포함 (PASS 문구와 같이 있어도) | FAIL |
| R8 | 실행 | `TEST PASS <시험 이름>` 뒤가 단어 경계인 줄이 없음 | INCOMPLETE |
| R9 | 실행 | 마지막 PASS 줄 뒤에 `$finish called` 또는 `$stop called`가 없음 | INCOMPLETE |
| R10 | 실행 | 그 밖 | PASS |

- `Warning:`·`Note:`·`Info:` 줄은 판정에 쓰지 않는다. 개수만 결과에 적는다. 현 회귀 34개 콘솔에는 0개다.
- R5 대소문자 : 실행 오류와 동시 assertion은 대문자 `ERROR:`로 나오고, TB의 assert·`$error`는 `Error:`로 나온다(xsim_behavior.md 4절 5번).
- 시제품 확인 : 이 규칙을 작은 Python 함수로 만들어 기록된 콘솔에 적용했다(프로젝트 코드 아님). 실험 35경우는 미리 정한 기대 상태와 35개 모두 같았고, 현 회귀 PASS 콘솔 34개는 34개 모두 PASS였다.
- 한계 : 규칙은 실험 결과를 본 뒤 만들었다. 따라서 독립 확인은 구현 뒤 7절 자체 시험과 결함 주입 재실행으로 한다.
- 승인 요청 (R9) : 종료 문장 없이 이벤트가 소진되어 끝난 경우(V05, S14)를 INCOMPLETE로 본다. 현 TB 34개는 모두 `$finish`·`$stop`으로 끝나므로 영향은 없다.

## 5. 시간 제한

| 구분 | 기준 시간 | 위치 | 결과 상태 | 현재 |
|---|---|---|---|---|
| TB 내부 | 시뮬레이션 시간 | TB의 timeout 프로세스, 유한 `repeat`·`wait … for` | FAIL (`TEST FAIL …` 또는 `Failure:`) | TB마다 다름 |
| 외부 | 벽시계 시간 | 실행기, 단계마다 | TIMEOUT | 없음 |

TB 내부 시간 초과 장치는 다음과 같다(`timeout_proc` 이름으로 검색한 결과).

- 있음 : VHDL 실행기 시험 10개, tb_pwm_scope_vhdl(2 ms), SV 단위 6개, SV 동등 1개
- 없음 : 나머지 TB
  - tb_reset_sync_vhdl과 tb_mac_pe_vhdl은 대기 문장을 모두 확인했다. 자유 동작 클럭의 에지 대기와 시간 대기뿐이라 유한하다.
  - 일부 대기 문장만 본 4개(tb_fft_npu_native_vhdl, tb_unsigned_divider, tb_mac_pe_equivalence, tb_reset_sync)에서는 `repeat`·`wait until … for` 같은 유한 대기를 확인했다.
  - 나머지 TB의 모든 대기가 유한한지는 확인하지 않았다. 외부 제한이 안전망이다.

외부 제한값은 측정값으로 정한다(제안).

- `timeout_s = max(60, ceil(5 × 측정 최댓값))`
  - 측정값 : 구현 단계에서 시험마다 3회 측정한 xsim 벽시계 시간의 최댓값
  - 60초 : 빈 TB 한 번의 시작 비용(4.9 ~ 6.7초)의 약 9 ~ 12배
  - 5배 : 기계 부하 변동에 대한 여유
- 컴파일·엘라보레이션도 같은 식으로 정한다. 한 번 측정에서 컴파일은 1.7초 이하, xelab은 5.44초 이하였다.
- 시험 등록 자료에 `timeout_s`와 측정 날짜·측정값을 같이 적는다. 새 시험은 등록할 때 측정해 정한다.
- 1회 측정값으로 계산하면 60초를 넘는 것은 다음 7개이고, 나머지 27개는 60초다.

| 시험 | 측정 (초) | 제한 (초) |
|---|---|---|
| tb_axi_vibration_top_equivalence | 38.74 | 194 |
| tb_mpu_reg_spi_equivalence | 21.53 | 108 |
| tb_unsigned_divider_equivalence | 15.91 | 80 |
| tb_unsigned_divider | 14.22 | 72 |
| tb_vibration_core_equivalence | 13.24 | 67 |
| tb_encoder_speed_hybrid_equivalence | 13.28 | 67 |
| tb_encoder_quadrature_equivalence | 12.02 | 61 |

- 시간 초과 처리 : 새 세션으로 띄운 프로세스 그룹 전체를 끝낸다(실험에서 남은 프로세스 0). 그때까지의 출력은 로그로 남긴다.

## 6. 대표 TB

| 항목 | tb_reset_sync_vhdl | tb_mac_pe_vhdl | tb_pwm_scope_vhdl |
|---|---|---|---|
| 회귀 | VHDL 실행기 | VHDL 실행기 | 없음 (파형 도구만) |
| TC / assert | 3 / 8 | 5 / 5 | 4 / 9 |
| 메시지 없는 assert | 0 | 0 | 6 |
| 메시지 형태 | `TCn FAIL: 설명` (기대·실제값 없음) | 같음 | 메시지 있는 3개도 TC 번호 없음 |
| 검사 위치 | TC 본문 | TC 본문 | 1개가 procedure `check_pwm` 안 |
| 종료 | `stop` | `stop` | `finish` |
| 내부 시간 초과 | 없음 (클럭 에지·시간 대기뿐) | 없음 (클럭 에지·시간 대기뿐) | 2 ms, 메시지에 `TEST FAIL` 없음 |
| TC 사이 의존 | TC2·TC3이 앞 TC의 리셋 상태에서 이어짐 | 누산값이 TC2 → TC3 → TC4로 이어짐 | 연속 이상 횟수가 TC1 → TC2 → TC3로 쌓이고 TC4가 래치 해제 |
| 실패 처리 | 즉시 중단 유지 | 즉시 중단 유지 | 즉시 중단 유지 |
| xsim 시간 | 6.10초 | 5.12초 | 5.07초 |

- 실패 누적은 세 TB 모두 맞지 않는다. 앞 TC의 결과 상태가 뒤 TC의 전제여서 첫 실패 뒤의 실패는 정보가 되지 않는다. 독립 TC로 이루어진 TB에서만 누적을 검토한다. 승인된 표준 TB `tb_encoder_speed_hybrid`는 이미 `error_count` 누적과 마지막 판정을 쓴다.
- tb_reset_sync_vhdl, tb_mac_pe_vhdl : 바꿀 필요가 없다.
  - 모든 assert에 TC 번호가 있고 TC 본문에 있다.
  - 실제값을 메시지에 더하는 것은 선택 사항이다. 서식 작업 종료 지시에 따라 이번 계획에 넣지 않는다.
- tb_pwm_scope_vhdl 편입 방법
  1. 첫 단계 : TB는 그대로 두고 `run_vhdl_validation.py`의 `TESTS`에 한 줄을 더한다.
     - 실험 실행에서 PASS 문구가 실행기 판정과 맞았다. `finish`로 끝나 R9도 만족한다.
     - 추가 시간은 xelab 2.03초 + xsim 5.07초다.
  2. 둘째 단계 (TB 변경, 별도 승인)
     - 메시지 없는 assert 6개와 TC 번호 없는 메시지 3개에 TC 번호, 기대값, 실제값을 넣는다.
     - `check_pwm`은 HIGH 클럭 수만 세어 out 인자로 돌려주게 바꾼다. assert는 TC 본문으로 옮긴다.
     - 측정 구간, 자극, `measured_high_clocks` 대입 시각은 그대로 둔다. assert는 procedure가 돌아온 같은 시각·같은 델타에서 실행된다.
     - 확인 방법 : 변경 전후 VCD의 신호 값이 모두 같아야 한다.
  3. 메시지 초안 (승인 전 초안)

| 위치 | 초안 |
|---|---|
| TC1-1 | `"TC1-1 FAIL : armed expected '1' actual " & std_logic'image(armed) & ", requested_duty expected 2048 actual " & integer'image(to_integer(unsigned(requested_duty)))` |
| TC1-2, TC1-4, TC2-2, TC4-3 | `"TCn-m FAIL : PWM HIGH clocks expected " & integer'image(기대) & " actual " & integer'image(high_clocks)` |
| TC1-3 | warning, derated, fault의 기대값 `'1' '0' '0'`과 실제값 |
| TC2-1 | derated 기대 `'1'`, requested_duty 기대 1024와 실제값 |
| TC3-1 | fault, armed, pwm, cause 기대 `'1' '0' '0' "01"`과 실제값 |
| TC3-2 | `"TC3-2 FAIL : pwm expected '0' actual '1' at sample " & integer'image(sample_index)` |
| TC4-1, TC4-2 | fault·pwm, fault·armed 기대값과 실제값 |
| 시간 초과 | `"TEST FAIL tb_pwm_scope_vhdl timeout 2 ms at phase " & integer'image(phase)` |

## 7. 설계 : 공통 모듈 하나와 실행기별 컴파일 계층

```
tools/sim_runner.py (신규, 공통)
  Test(path, timeout_s)                       등록 자료형 : 경로와 외부 제한값
  execute(cmd, cwd, log, limit)               새 세션으로 실행, 시간 초과 시 프로세스 그룹 종료
                                              → 종료 코드, 출력, 벽시계 시간, 시간 초과 여부
  classify(stage, result, name)               4절 규칙 → 상태와 사유 한 줄
  run_tests(tests, folder, suffix, fail_fast) 시험마다 xelab → xsim → classify, 기본은 끝까지 실행
  hash_inputs(paths), write_report(...)       결과 파일 작성 (실패해도 작성)
  verify(report_path)                         결과 파일을 현재 소스와 다시 대조
run_vhdl_validation.py  VHDL_ORDER, 기준 모델 복사, 컴파일 명령, TESTS (+ tb_pwm_scope_vhdl)
run_sv_regression.py    rtl.f, 이름 바꾼 사본, 상수 검사, 컴파일 명령, TESTS
capture_vhdl_waveforms.py  execute·classify만 재사용 (선택)
vivado/run_simulations.tcl, tools/gates.py  변경 없음
```

- 언어 차이는 실행기별 컴파일 계층에만 둔다. 공통 모듈은 xelab·xsim·판정·시간 제한·집계·해시·결과만 맡는다.
- 시험 추가는 `TESTS`에 `Test(경로, timeout_s)` 한 줄을 더하는 것으로 끝난다. 실행기 코드는 고치지 않는다.
- 새 틀(클래스 계층, 설정 파일 형식, 플러그인)은 만들지 않는다. 함수 여섯 개와 자료형 하나다.
- `validation.json`의 기존 키(timestamp_utc, tool, status, note, tests, source_sha256, sv_modules, vhdl_renamed)는 그대로 둔다.
  - `tests`는 지금처럼 PASS 문구 줄을 담는다.
  - 더하는 키는 다음과 같다.
    - `results` : 시험마다 status, reason, stage, wall_s, timeout_s, sim_end, warnings, console_sha256
    - `selection` : all 또는 partial
    - `run_folder`
- `verify` : 결과 파일의 `source_sha256`을 현재 파일과 대조한다. 함께 확인하는 것은 다음과 같다.
  - 모든 등록 시험의 존재와 상태
  - `selection: all`
  - 실행 폴더 콘솔 로그의 해시
  - 불일치가 하나라도 있으면 0이 아닌 종료 코드를 낸다. CLASS 증거처럼 증거 폴더에 복사한 결과도 이 명령으로 대조한다.
- 결함 주입 : 새 실행기를 만들지 않는다.
  - 지금처럼 트리를 복사해 그 사본의 실행기를 부른다.
  - 끝까지 실행과 시험별 상태가 생기므로 `results`가 곧 검출 표가 된다.

## 8. 실행기 자체 시험

| 입력 | 만드는 방법 | 기대 |
|---|---|---|
| 정상 | 고정 시험용 TB, PASS 뒤 `$finish` | PASS, 종료 코드 0 |
| 의도적 assertion 실패 | `$error`·`severity error` 뒤 PASS, PASS 뒤 `$fatal` | FAIL |
| 시간 초과 | 끝나지 않는 TB, `timeout_s` 10초 | TIMEOUT, 남은 프로세스 0 |
| 컴파일 실패 | 구문 오류 파일 | COMPILE_ERROR, 나머지 SKIP |
| 엘라보레이션 실패 | 없는 모듈 인스턴스 | ELAB_ERROR, 다른 시험은 계속 실행 |
| 결과 누락 | 판정 문구 없는 TB / 결과 파일·콘솔 로그 삭제 뒤 verify | INCOMPLETE / verify 실패 |
| 잘못된 소스 해시 | 결과 파일의 해시 한 개 변조 / 소스 한 줄 변경 뒤 verify | verify 실패, 해당 파일 이름 출력 |
| PASS·FAIL 충돌 | 두 문구 모두 출력 | FAIL |
| 이전 결과 재사용 | 실행 폴더에 이전 PASS 콘솔을 미리 둔 뒤 엘라보레이션 실패 시험 실행 / 이전 결과 파일 verify | ELAB_ERROR (이전 파일 무시) / verify 실패 |

- 두 층으로 나눈다.
  - `classify()` 단위 시험 : 이번 실험 콘솔 35개 + 오류 7개를 고정 입력으로 쓴다. Vivado가 필요 없다.
  - 실제 XSim 통합 시험 : 위 표를 실행한다.
- 고정 시험용 TB는 이 폴더의 실험 TB를 옮겨 쓴다. 위치(예 : `tools/selftest/`)는 구현 승인 때 정한다.

## 9. 변경 계획

| 단계 | 내용 | 바뀌는 파일 | 확인 |
|---|---|---|---|
| 1 | 공통 모듈, VHDL 실행기 적용 | `tools/sim_runner.py` (신규), `tools/run_vhdl_validation.py` | 13개 PASS, 판정 결과·시간 전후 비교 |
| 2 | SV 실행기 적용 | `tools/run_sv_regression.py` | 20개 PASS |
| 3 | 자체 시험 | 고정 시험용 TB, 자체 시험 스크립트 | 8절 표 모두 기대대로 |
| 4 | tb_pwm_scope_vhdl 편입 (TB 그대로) | `tools/run_vhdl_validation.py` 한 줄 | 14개 PASS |
| 5 | 시간 제한값 확정 | `TESTS`의 `timeout_s` | 3회 측정 표 |
| 6 | 결함 주입 재실행 | 작업 사본만 | 기존 18개, CLASS 11개 검출 유지 |
| 7 | tb_pwm_scope_vhdl 메시지·검사 위치 (별도 승인) | `fourier/tb_vhdl/tb_pwm_scope_vhdl.vhd` | VCD 전후 동일, VSG 0, 결함 주입으로 메시지 확인 |
| 8 | 파형 도구 정리 (선택) | `tools/capture_vhdl_waveforms.py` | 5개 PASS, WDB/VCD 생성 |

RTL, `vivado/*.tcl`, `tools/gates.py`, Project08은 바꾸지 않는다.

## 10. 완료 판정 기준

| 기준 | 측정 방법 | 현재 (측정) | 목표 |
|---|---|---|---|
| VHDL 회귀 | 실행기 | 13개 PASS | 14개 PASS (tb_pwm_scope_vhdl 포함) |
| SV 회귀 | 실행기 | 20개 PASS | 20개 PASS |
| false PASS | 실험 35경우를 새 실행기로 | VHDL 논리 10 (+자연 종료 2), SV 논리 3 (+2) | 0 |
| 무한 대기 | V14, S12 | 끝나지 않음 | TIMEOUT 2/2, 남은 프로세스 0 |
| 오류 분류 | 3절 오류 7경우 | 예외 하나 | COMPILE_ERROR·ELAB_ERROR·SIM_ERROR로 구분 |
| 첫 실패 뒤 | 실패 시험 하나를 섞은 실행 | 나머지 미실행 | 모두 실행, 상태 기록 |
| 실패 실행의 결과 파일 | 같음 | 없음 | 상태와 함께 작성 |
| 외부 시간 제한 | 등록 자료 | 0/33 | 34/34 |
| 기존 결함 검출 | 결함 주입 재실행 | 18/18 (지정 시험 + 새 tb_axi), CLASS 11/11 | 유지 |
| 해시 대응 | verify | 수작업 대조 | 불일치 0, 변조는 검출 |
| 표준 유지 | TB 변경분 검토, VSG | | 위반 0 |
| RTL 변경 | `git diff -- fourier/vhdl fourier/rtl reference ip/*/rtl` | | 빈 결과 |
| 실행 시간 | 실행기 기록 | VHDL 106.94초, SV 274.31초 (1회) | 측정해 보고 (판정 계산 증가분, tb_pwm_scope_vhdl 약 7초) |

## 11. 승인이 필요한 결정

1. 상태 집합 8개와 3절 정의
2. R9 : 종료 문장 없는 자연 종료를 INCOMPLETE로 본다
3. R5 : 입력 파일 열기 실패 경고를 SIM_ERROR로 본다
4. 외부 시간 제한식 `max(60, ceil(5 × 3회 측정 최댓값))`
5. 기본 동작을 끝까지 실행으로 바꾸고 `--fail-fast`를 선택으로 둔다
6. 공통 모듈 `tools/sim_runner.py` 신설과 9절 1 ~ 6단계 구현
7. 9절 7단계 tb_pwm_scope_vhdl TB 변경 (메시지 초안 포함)
8. 이 설계 문서와 실험 TB의 로컬 커밋

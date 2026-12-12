# F2 구현 1단계 : 공통 실행기와 VHDL 실행기 적용 (2026-12-11)

상태 : 2026-12-11에 제출했다. 2026-12-12 재시험(9절)을 거쳐 로컬 커밋을 승인받았다. 2단계 이후의 진행은 승인 전이다.

설계는 [f2_runner_design_2026-12-11](../f2_runner_design_2026-12-11/README.md)에 있다. 12-11 자체 시험의 전체 출력은 [selftest_output.txt](selftest_output.txt)에, 12-12 재시험의 전체 출력은 [selftest_output_2026-12-12.txt](selftest_output_2026-12-12.txt)에 있다.

## 1. 변경 범위

| 파일 | 변경 |
|---|---|
| `tools/sim_runner.py` | 신규 (468줄, 12-11 제출 때 431줄). 공통 함수와 등록 자료형 `Test` 하나 |
| `tools/run_vhdl_validation.py` | `TESTS`를 `Test(경로, elab_s, sim_s)`로 바꿈. 엘라보레이션·실행·판정·결과 작성을 공통 모듈에 맡기고, 데이터 파일 사전 검사와 `--fail-fast`를 더함 |
| `tools/selftest/tb_selftest_vhdl.vhd`, `tb_selftest_sv.sv` | 신규. 자체 시험 B·C용 고정 TB (이 폴더의 사본과 같음) |
| `tools/selftest/selftest_sim_runner.py` | 신규 (2026-12-12). 자체 시험 A ~ D 전체를 다시 돌리는 스크립트 (9절) |

바꾸지 않은 것은 다음과 같다.

- RTL, 모든 TB
- `run_sv_regression.py`, `capture_vhdl_waveforms.py`, `synthesize_vhdl_units.py`
- `gates.py`, `vivado/*.tcl`
- Project08

다른 도구가 `run_vhdl_validation`에서 가져다 쓰는 이름은 `ROOT`, `VHDL_ORDER`, `VIVADO_BIN` 셋이다. 셋 다 그대로 남겼고, 세 도구 모두 import가 되는 것을 확인했다.

## 2. 대표 코드

시험 등록 : 경로와 외부 제한값을 한 줄에 둔다. 새 시험은 이 줄 하나만 더하면 된다.

```python
TESTS = {
    'tb_fft_npu_vhdl': Test('fourier/tb_vhdl/tb_fft_npu_vhdl.sv', 60, 60),
    ...
}
```

시뮬레이션 판정은 `sim_runner.judge_simulation`이 한다. 규칙을 위에서부터 차례로 보고, 처음 맞는 규칙으로 상태를 정한다.

| 순서 | 조건 | 상태 |
|---|---|---|
| 1 | 벽시계 제한 초과 (프로세스 그룹 종료) | TIMEOUT |
| 2 | 종료 코드 ≠ 0, 또는 5초 뒤에도 남은 하위 프로세스 | SIM_ERROR |
| 3 | `The simulator has terminated in an unexpected manner`, `Simulation engine not responding` (종료 코드 0으로 끝나는 비정상 종료) | SIM_ERROR |
| 4 | `Exiting xsim` 줄 없음 | SIM_ERROR |
| 5 | `ERROR: Assertion failed`를 뺀 `ERROR:`·`FATAL` (줄 안 어디든), `WARNING: File … cannot be opened` | SIM_ERROR |
| 6 | `ERROR: Assertion failed` (동시 assertion) | FAIL |
| 7 | 줄 머리 `Error:`·`Failure:`·`Fatal:`, 또는 `TEST FAIL` (PASS 줄 앞뒤 어디든) | FAIL |
| 8 | `TEST PASS <이름>` 줄이 없거나 2개 이상 | INCOMPLETE |
| 9 | PASS 줄 뒤에 `$finish`·`$stop` 줄 없음 | INCOMPLETE |
| 10 | 위에 걸리지 않음 | PASS |

12-11 제출 때는 5번과 6번의 순서가 반대였다. 바뀐 내용과 재시험은 9절에 있다.

공통 모듈의 함수는 다음과 같다.

| 함수 | 하는 일 |
|---|---|
| `execute` | 도구를 새 세션으로 실행한다. 제한을 넘으면 프로세스 그룹 전체를 끝낸다. 끝난 뒤 그룹에 남은 프로세스를 확인한다 |
| `judge_tool` | 컴파일·엘라보레이션 판정. 기존 조건(종료 코드, `ERROR:`, `FATAL`)과 시간 초과 |
| `missing_data_files` | 컴파일할 HDL 소스가 따옴표로 부르는 데이터 파일(`"w0.mem"` 등)이 실행 폴더에 있는지 본다. 없으면 컴파일 전에 멈춘다. 실행 상태는 SIM_ERROR, 시험은 모두 SKIP이다 |
| `run_tests` | 시험마다 이전 로그를 지운 뒤 xelab → xsim → 판정한다. 실패해도 다음 시험을 계속한다 |
| `make_report` | 기존 키 뒤에 시험별 상태, 사유, 시간, 제한, 해시, 경고, 로그 해시를 더한다 |
| `write_report` | 임시 이름으로 쓴 뒤 이름을 바꾼다. 쓰다 만 파일이 `validation.json` 이름으로 남지 않는다 |
| `verify` | 저장된 결과를 현재 트리와 대조한다. `python3 tools/sim_runner.py verify <validation.json>` |

### 2.1 설계에서 달라진 점

설계 문서 4절의 R1 ~ R10과 다른 점은 다음과 같다. 자체 시험에서 드러난 공백 때문에 바꾼 것이 1·2번이다.

1. 비정상 종료 문구 규칙(위 표 3번)을 더했다. xsimk를 강제로 끝냈더니 xsim이 이 문구를 출력하고도 종료 코드 0과 `Exiting xsim` 줄을 남겼다. 원래 규칙으로는 INCOMPLETE로 분류됐다(PASS는 아니었다).
2. 데이터 파일 사전 검사를 더했다. VHDL에서 실행 중 `file_open`으로 없는 파일을 열어도 XSim은 아무 메시지 없이 지나갔다. 콘솔 판정만으로는 막을 수 없다.
3. PASS 줄이 2개 이상이면 INCOMPLETE로 본다. 현 회귀 34개 콘솔은 모두 정확히 1개다.
4. 결과 파일의 새 키 이름을 `compile`에서 `setup`으로 바꿨다. 데이터 파일 누락도 담기 때문이다.
5. SKIP 사유는 같은 것끼리 한 줄로 묶어 출력한다(`SKIP 13: …`).

## 3. 시간 제한 (3회 실측)

새 실행기를 3회 실행해 단계별 벽시계 시간을 측정했다. 3회 모두 13개 PASS였고, 시험마다 시뮬레이션 종료 시각이 3회 모두 같았다.

- 제한값 = `max(60, ceil(5 × 3회 최댓값))`. 모든 단계가 60초로 정해졌다.
- 컴파일 : xvhdl 최댓값 1.56초, xvlog 1.71초 → 제한 60초 (`sim_runner.COMPILE_S`)

| 시험 | xelab 3회 (초) | 최댓값 | 제한 | xsim 3회 (초) | 최댓값 | 제한 | 시뮬레이션 종료 시각 |
|---|---|---|---|---|---|---|---|
| tb_fft_npu_vhdl | 3.65, 2.04, 2.60 | 3.65 | 60 | 4.95, 4.93, 6.04 | 6.04 | 60 | 164,240 ns |
| tb_mac | 1.62, 1.67, 1.58 | 1.67 | 60 | 5.05, 6.20, 5.25 | 6.20 | 60 | 1,310,790 ns |
| tb_core | 2.16, 2.20, 2.95 | 2.95 | 60 | 4.92, 6.32, 4.88 | 6.32 | 60 | 167,480 ns |
| tb_axi | 3.86, 2.94, 2.70 | 3.86 | 60 | 5.49, 6.52, 4.91 | 6.52 | 60 | 43,820 ns |
| tb_spi | 1.69, 2.11, 2.72 | 2.72 | 60 | 4.99, 6.19, 4.82 | 6.19 | 60 | 11,490 ns |
| tb_fault_latch | 1.62, 2.24, 1.66 | 2.24 | 60 | 4.92, 5.98, 6.02 | 6.02 | 60 | 770 ns |
| tb_safety_supervisor | 2.88, 1.72, 1.70 | 2.88 | 60 | 4.88, 4.82, 4.81 | 4.88 | 60 | 2,590 ns |
| tb_core_equivalence | 3.86, 2.86, 2.52 | 3.86 | 60 | 5.03, 6.39, 5.01 | 6.39 | 60 | 167,520 ns |
| tb_pid_equivalence | 1.92, 2.66, 1.86 | 2.66 | 60 | 5.06, 5.88, 5.05 | 5.88 | 60 | 300,230 ns |
| tb_motor_equivalence | 2.93, 2.81, 3.77 | 3.77 | 60 | 5.70, 5.56, 5.58 | 5.70 | 60 | 618,070 ns |
| tb_reset_sync_vhdl | 1.53, 1.53, 2.04 | 2.04 | 60 | 6.40, 4.79, 6.00 | 6.40 | 60 | 55,001 ps |
| tb_mac_pe_vhdl | 1.58, 1.55, 1.56 | 1.58 | 60 | 4.83, 4.80, 4.89 | 4.89 | 60 | 60 ns |
| tb_fft_npu_native_vhdl | 1.97, 1.93, 2.96 | 2.96 | 60 | 4.93, 4.85, 4.92 | 4.93 | 60 | 164,240 ns |

- 3회 측정은 데이터 파일 사전 검사, 비정상 종료 규칙, SKIP 묶음을 더하기 전의 코드로 했다. 셋 다 시험마다 걸리는 시간과는 상관없는 변경이다.
- 최종 코드로 두 번 더 실행했다. 둘 다 13개 PASS였다.
- 시간 초과 처리 확인 : 프로세스 그룹을 끝낸 뒤 남은 xsim·xsimk 프로세스는 0개였다(자체 시험 B 1경우, C 2경우, 사본의 tb_mac 1경우).

### 3.1 TB 내부 시간 초과

두 장치는 따로 둔다.

| 구분 | 기준 시간 | 주는 것 |
|---|---|---|
| TB 내부 | 시뮬레이션 시간 | 어느 TC에서 기다리다 멈췄는지 알려 준다 (FAIL) |
| 외부 | 벽시계 시간 | 실행기를 끝까지 진행시키는 안전망 (TIMEOUT) |

| 시험 | 내부 장치 | 제한 (시뮬레이션 시간) | 실제 종료 | 필요성 판단 |
|---|---|---|---|---|
| tb_fft_npu_vhdl | timeout_proc | 1,000,000 ns | 164,240 ns | 있음. DUT 완료를 기다린다 |
| tb_mac | timeout_proc | 5,000,000 ns | 1,310,790 ns | 있음 |
| tb_core | timeout_proc | 1,000,000 ns | 167,480 ns | 있음 |
| tb_axi | timeout_proc | 2,000,000 ns | 43,820 ns | 있음 |
| tb_spi | timeout_proc | 100,000 ns | 11,490 ns | 있음 |
| tb_fault_latch | timeout_proc | 300,000 ns | 770 ns | 있음 |
| tb_safety_supervisor | timeout_proc | 300,000 ns | 2,590 ns | 있음 |
| tb_core_equivalence | timeout_proc | 1,000,000 ns | 167,520 ns | 있음 |
| tb_pid_equivalence | timeout_proc | 1,000,000 ns | 300,230 ns | 있음 |
| tb_motor_equivalence | timeout_proc | 1,000,000 ns | 618,070 ns | 있음 |
| tb_reset_sync_vhdl | 없음 | | 55,001 ps | 필요 없음. 대기 문장 20개 가운데 19개가 자유 동작 클럭의 에지 대기나 시간 대기이고, 나머지 1개는 `stop` 뒤의 `wait;`다 |
| tb_mac_pe_vhdl | 없음 | | 60 ns | 필요 없음. 대기 문장 8개 가운데 7개가 클럭 에지·시간 대기이고, 나머지 1개는 `stop` 뒤의 `wait;`다 |
| tb_fft_npu_native_vhdl | 대기마다 제한 | `fft_done` 20 us, `npu_done` 1 us | 164,240 ns | 충분. DUT를 기다리는 대기 2개에 각각 제한이 있다 |
| tb_pwm_scope_vhdl (회귀 밖) | timeout_proc | 2 ms | 757,070 ns | 있음. 메시지에 `TEST FAIL`·TC 번호가 없다(별도 승인 항목) |

VHDL 회귀 13개에는 TB 변경이 필요 없다. SV 회귀 20개는 2단계에서 같은 방식으로 기록한다.

## 4. 경고의 구분

| 경고 | 처리 | 근거 |
|---|---|---|
| TB가 낸 `Note:`·`Info:`·`Warning:` | 개수만 기록 | TB 작성자가 고른 심각도다. VHDL TB 3개는 PASS 문구를 `Note:`로 낸다 |
| `WARNING: File … cannot be opened` (`$readmemh` 파일 없음) | SIM_ERROR | 기대값·입력 누락이다 (실험 S16) |
| 그 밖의 도구 `WARNING:` (컴파일·엘라보레이션·실행) | 허용, 원문을 `elab_warnings`·`sim_warnings`·`setup.compile_logs`에 기록 | 현 회귀 34개의 컴파일·엘라보레이션·실행 로그에 0건이다. 새로 생기면 결과 파일에 원문이 남는다 |

XSim이 아무 메시지도 내지 않아 실행기가 볼 수 없는 경우가 있다.

| 경우 | 자체 시험 | 대응 |
|---|---|---|
| VHDL 실행 중 `file_open`으로 없는 파일 열기 | B v3 | 실행 전 데이터 파일 검사 |
| `$readmemh` 파일의 단어가 배열보다 적음 | B s22 (남은 값 x) | TB가 읽은 값을 확인해야 한다 |
| `$readmemh` 파일의 x·z 숫자 | B s23 (z가 그대로 들어감) | 표준상 허용되는 값이다. TB가 확인해야 한다 |

프로젝트 RTL은 데이터 파일을 엘라보레이션 때 VHDL 함수로 읽는다. 그래서 w0.mem을 지우면 이전 실행기에서도 xelab 오류(`VRFC 10-2551 failed to open VHDL file 'w0.mem'`)가 났다(D3). TB의 `$readmemh` 데이터 확인은 CLASS 작업의 tb_axi TC4처럼 TB 쪽 과제로 남긴다.

## 5. 자체 시험 결과

| 부분 | 내용 | 결과 |
|---|---|---|
| A | 기록된 실험 콘솔 35개 + 오류 6개에 최종 판정 함수를 적용 | 41 / 41 |
| B | 판정 규칙 작성에 쓰지 않은 새 XSim 사례 18개 (고정 TB `tb_selftest_vhdl.vhd`, `tb_selftest_sv.sv`) | 첫 실행 13 / 18 → 규칙 보완 뒤 18 / 18. 실행 중 강제 종료 2경우 추가 |
| C | 실행기 수준 23항목 | 23 / 23 |
| D | 실제 프로젝트 사본 5경우 (6절) | 모두 의도한 상태 |

B 첫 실행에서 맞지 않은 5경우와 조치는 다음과 같다.

| 경우 | 관찰 | 원인 | 조치 |
|---|---|---|---|
| v10k xsimk 강제 종료 | 종료 코드 0, `Exiting xsim` 있음. INCOMPLETE로 판정 | 규칙 공백 | 비정상 종료 문구 규칙 추가. 시작 뒤 7초·12초 강제 종료 모두 SIM_ERROR |
| v3 VHDL `file_open` 없는 파일 | 메시지 없음. PASS로 판정 | XSim이 알리지 않음 | 데이터 파일 사전 검사 추가 (사전 검사가 이 파일을 찾아냄) |
| s22 `$readmemh` 단어 부족 | 메시지 없음 | XSim이 알리지 않음 | TB 쪽 과제로 기록 (4절) |
| s23 `$readmemh` z 숫자 | 메시지 없음 | 표준상 허용. 기대값이 잘못됨 | 기대값을 PASS로 고침 |
| v7 0으로 나누기 | ELAB_ERROR | 나눗수가 상수라 엘라보레이션에서 잡힘. 고정 TB 설계 문제 | 나눗수를 실행 중 값으로 바꿈 → `ERROR: File … Line …`, SIM_ERROR |

B의 새 사례에서 확인한 것은 다음과 같다.

- 0 지연 되먹임 : `FATAL_ERROR: Iteration limit 10000 is reached` → SIM_ERROR
- PASS 줄 2번 → INCOMPLETE
- 다른 시험 이름이 붙은 PASS 줄 → INCOMPLETE
- `report … severity error` → FAIL
- `finish` 뒤의 PASS 문장(실행되지 않음) → INCOMPLETE
- PASS 20 ns 뒤 다른 프로세스의 failure → FAIL
- `$finish` 뒤 final 블록의 `$error` → FAIL
- PASS 10 ns 뒤 다른 initial의 `$fatal` → FAIL
- TB가 일부러 출력한 `Error:`로 시작하는 줄 → FAIL (보수적 판정, 아래 7절)
- 줄바꿈 없는 PASS 출력 → INCOMPLETE

C의 23항목은 다음과 같다.

- 컴파일 오류 : 모든 시험 SKIP, 결과 파일·로그 남음
- PASS·FAIL·ELAB_ERROR·PASS·TIMEOUT이 섞인 등록에서 끝까지 실행, 실행 상태는 순서 규칙대로
- `--fail-fast`
- 이전 실행의 PASS 콘솔과 `validation.json`을 미리 둔 폴더 : 이전 콘솔은 지워지고 판정에 쓰이지 않음
- 부분 선택 → INCOMPLETE
- 실행 중 입력 변경 → INCOMPLETE
- verify : 원본, 잘린 파일, 해시 변조, 결과 누락, 콘솔 변경, PASS 안의 SKIP 위조, 로그 삭제, 이전 형식, 등록되지 않은 시험, 쓰다 만 파일만 있음, 실행 상태 FAIL, 부분 선택, 명령 종료 코드 0·1

## 6. 기존 실행기와 새 실행기의 판정 비교

| 사례 | 기존 실행기 | 새 실행기 |
|---|---|---|
| 정상 트리 | 13개 PASS, 106.94초 (1회) | 13개 PASS 5회, 101.79 ~ 109.66초. PASS 문구 13개가 기존과 같음 |
| 실험 35경우 | false PASS 12 (VHDL 실행기 논리) | false PASS 0. 기존이 PASS가 아니라고 본 경우를 새 실행기가 PASS로 본 경우 0 |
| D2 `mac_pe` 누산 `+` → `-` | tb_fft_npu_vhdl에서 예외로 중단. 나머지 12개 결과 없음. 10.12초 | FAIL 7 (tb_fft_npu_vhdl, tb_mac, tb_core, tb_axi, tb_core_equivalence, tb_mac_pe_vhdl, tb_fft_npu_native_vhdl), PASS 6. 101.23초 |
| D3 `data/w0.mem` 삭제 | xelab 오류 예외. 4.50초 | 사전 검사 SIM_ERROR, SKIP 13. 0.07초 |
| D4 RTL 구문 오류 | xvhdl 예외. 1.53초 | COMPILE_ERROR, SKIP 13, 결과 파일 작성. 1.56초 |
| D5 실제 tb_mac, xsim 제한 2초 | (제한 없음) | TIMEOUT, 남은 xsimk 0 |
| D1 저장된 결과의 verify | (기능 없음) | 같은 소스의 사본 : PASS. `mac_pe_rtl.vhd`를 바꾼 사본 : 그 파일만 보고. `w0.mem`을 지운 사본 : 그 파일만 보고 |

- D2 결과는 SKIP 묶음 출력을 더하기 전의 코드로 얻었다. 그 변경은 출력 형식만 바꾼다.
- D3·D4·D5는 최종 코드로 다시 실행했다.
- 기존 실행기와 새 실행기는 사본 트리에서 실행기 파일만 다르다(`diff -rq`로 확인).

## 7. 호환성

| 항목 | 결과 |
|---|---|
| `validation.json` 기존 키 | timestamp_utc, tool, status, note, tests, source_sha256 순서 그대로. 새 키 : runner, selection, counts, setup, results, problems |
| `tests` 내용 | PASS 문구 13개가 기존 실행과 같다. 실패한 실행에도 PASS한 시험만 담는다 |
| `source_sha256` | 64개 → 65개 (`tools/sim_runner.py` 추가). 값이 달라진 것은 `tools/run_vhdl_validation.py` 하나 |
| `validation.json`을 읽는 코드 | 저장소에 없다 (검색 결과) |
| 게이트 | `run_simulations.tcl`은 종료 코드만 본다. PASS면 0, 아니면 1로 기존과 같다. 게이트 자체는 실행하지 않았다. 게이트가 부르는 실행기를 직접 실행했다 |
| 게이트 표시 파일 | `reports/matlab.pass`·`sim.pass`는 2026-09-17 것이다. 1단계 변경 전 트리의 digest와도 맞지 않는다(계산으로 확인). 지금 `tools/run.py sim`은 `gate check matlab`에서 멈춘다. 1단계와 무관한 기존 상태이며, 통합 게이트 제안 때 같이 다룬다 |
| 콘솔 출력 | PASS 줄과 마지막 줄 `PASS: 13 checks. Evidence: …`가 기존과 같다. 실패 출력은 `상태 시험: 사유 [로그]` 형식이다 |
| 바뀐 동작 | `--test`로 일부만 고른 실행은 이제 INCOMPLETE, 종료 코드 1이다 (기존 0). 전체 회귀가 아니라는 뜻이다 |
| 실패한 실행 | 기존 : `validation.json` 없음. 새 실행기 : 상태와 함께 작성 |
| 이전 형식 결과 파일 | `verify`는 "older format"으로 보고하고 통과시키지 않는다 |

## 8. 남은 한계와 후속

- 12-11 자체 시험 스크립트는 작업 PC의 임시 폴더에 있다가 지워졌다. 그래서 12-12 재시험 때 같은 기대값으로 다시 써서 `tools/selftest/selftest_sim_runner.py`로 넣었다(9절).
  - 12-11에 제안한 "3단계에서 `tools/test_sim_runner.py`로 넣기"는 이것으로 대신한다. 이름과 위치를 바꿀지, 게이트에 넣을지는 3단계에서 정한다.
- TB가 일부러 `Error:`로 시작하는 줄을 출력하면 FAIL로 본다(보수적 판정). 현 TB 34개에는 그런 줄이 없다.
- `$write`로 줄바꿈 없이 PASS 문구를 내면 INCOMPLETE로 본다. 현 TB는 모두 줄바꿈으로 끝난다.
- SV 실행기, 파형 도구, 게이트는 그대로다. 게이트에는 지금도 VHDL 회귀만 있다. SV·VHDL 통합 게이트는 별도 단계로 제안한다.
- 결함 주입 실행기는 저장소에 없다.
  - 기존 결함 18개, CLASS 결함 11개의 재실행은 6단계 범위다.
  - 이번 D2는 결함 하나로 '끝까지 실행'만 확인했다.
- 제한값 60초는 이 기계에서 3회 측정한 값으로 정했다. 기계가 바뀌면 다시 측정한다.

## 9. 2026-12-12 재시험

### 9.1 12-11 제출 뒤 바뀐 코드

12-11 06:16에 이 README를 제출했다. 그 뒤 `tools/run_vhdl_validation.py`(06:44)와 `tools/sim_runner.py`(06:45)가 바뀌었다. 이 README를 쓴 작업에서 바꾼 것이 아니어서, 커밋 전에 현재 코드로 자체 시험 전체를 다시 했다.

| 위치 | 바뀐 점 |
|---|---|
| `judge_simulation` | 실행 중 오류(`ERROR:`·`FATAL`·입력 파일 경고, 동시 assertion 줄은 뺌)를 동시 assertion 실패보다 먼저 본다(2절 표 5·6번). 둘이 함께 있는 콘솔은 12-11 코드에서 FAIL, 지금은 SIM_ERROR다 |
| `make_report` | 인수 `folder`를 받아 결과에 `run_folder`(저장소 기준 상대 경로)를 적는다. 읽는 사람을 위한 기록이고 `verify`는 보지 않는다 |
| `verify` | 검사 4개 추가 : 컴파일 로그 해시, `counts`와 시험별 결과의 일치, setup 상태가 PASS가 아닌데 실행 상태가 PASS인 경우, 실행 상태가 PASS가 아닌데 `problems`가 빈 경우 |
| `run_vhdl_validation.py` | `make_report`에 실행 폴더를 넘긴다 |

### 9.2 재시험 방법

12-11 자체 시험 스크립트는 지워졌다. 그래서 같은 기대값(`selftest_output.txt`의 최종 판정)으로 `tools/selftest/selftest_sim_runner.py`를 다시 썼다. 사례마다 "준비 → 실행 → 기대값 비교"가 한 블록으로 읽히게 풀어 썼다.

12-11과 다른 점은 다음과 같다.

- A : 12-11에는 저장해 둔 실험 콘솔에 판정 함수를 적용했다. 이번에는 그 콘솔이 없어서 실험 TB(`tb_xexp_vhdl`, `tb_xexp_sv`)를 XSim으로 다시 돌렸다. 시간 초과 경우(V14, S12)의 제한은 8초다(12-11은 20초).
- A3 (새 항목) : 정한 콘솔 줄 8개로 판정 순서를 확인했다. 바뀐 순서를 직접 보는 항목은 "동시 assertion 실패와 실행 중 ERROR → SIM_ERROR"다.
- C : 12-11 C의 verify 변조 항목은 D1로 옮겨, 실제 회귀 결과 폴더의 사본에서 확인했다.
- D1 (새 항목) : verify에 추가된 검사 4개(m ~ p)와, `run_folder`를 바꿔도 verify가 통과하는지(q)를 확인했다.

### 9.3 결과

전체 출력은 [selftest_output_2026-12-12.txt](selftest_output_2026-12-12.txt)에 있다.

| 부분 | 내용 | 결과 |
|---|---|---|
| A | 실험 TB 35경우, 도구 오류 6경우, 판정 순서 8경우, 컴파일·엘라보레이션 확인 3개 | 52 / 52 |
| B | 새 사례 17경우, xsimk 강제 종료 2경우(7초·12초)와 남은 xsimk, 사전 검사, 컴파일·엘라보레이션 확인 3개 | 25 / 25 |
| C | 실행기 흐름 6경우 | 30 / 30 |
| D | 실제 트리 회귀, verify 변조 17경우와 명령 종료 코드, 사본 트리 결함 4경우 | 38 / 38 |
| 합계 | | 145 / 145, 643초 |

- 실험 TB 35경우의 판정이 12-11 기록과 모두 같다. 실험 경우 중에는 동시 assertion 실패와 실행 중 오류가 함께 나는 경우가 없어서, 판정 순서 변경이 기존 판정을 바꾸지 않았다.
- 실제 트리 : 13개 PASS, 101.5초. PASS 문구 13개가 12-11 최종 실행(run_iv9sk2hc)과 같다. 결과 파일 `verify` 통과.
- D2 `mac_pe` 누산 `+` → `-` : FAIL 7, PASS 6. FAIL 목록이 6절과 같다. 98.1초.
- D3 `data/w0.mem` 삭제 : SIM_ERROR, SKIP 13. D4 RTL 구문 오류 : COMPILE_ERROR, SKIP 13. D5 tb_mac 제한 2초 : TIMEOUT, 남은 xsimk 0.
- 스크립트를 저장소로 옮기기 전, 경로만 다른 사본으로 한 번 더 돌린 결과도 145 / 145였다(실제 트리 회귀 95.2초).

### 9.4 남은 점

- 동시 assertion 실패와 실행 중 오류가 한 콘솔에 함께 나는 경우는 실제 XSim 실행으로 만들지 않았다. 정한 콘솔 줄(A3)로만 확인했다.
- 자체 시험은 실제 트리 회귀를 포함해 약 11분 걸린다. 사본 트리를 만들므로 작업 폴더는 저장소 밖이어야 한다(스크립트가 확인한다).

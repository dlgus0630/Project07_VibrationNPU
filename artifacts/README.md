# artifacts 색인

2026-09 보드 검증에서 나온 보드 이미지, MATLAB 패키지, Vivado 보고서와 그날의 기록이다.

- 파일은 옮기지 않는다. 측정 JSON, 기록 문서, 도구가 `artifacts/<이름>` 경로를 그대로 쓴다.
- 해시는 SHA-256이다. 표에는 앞 16자리만 적는다.
- "인용"은 파일 이름과 해시 앞 16자리 둘 다로 `git grep`해 찾은 곳이다. 경로는 저장소 루트 기준이다.

## 보드 이미지

| 파일 | SHA-256 앞 16자리 | 무엇인가 | 인용 |
|---|---|---|---|
| `fourier.bit` | `96ab94c7ae845546` | 현재 보드 이미지. 2026-09-17 Verilog 참조 구현 최종 빌드 | `HANDOFF.md:164`, `STATUS.md:23`, `artifacts/program_zybo.tcl:18`, `tools/capture_dataset.py:177` |
| `fourier.xsa` | `3f52e11f1d3c3c2c` | 같은 빌드의 XSA | `HANDOFF.md:165` |
| `fourier_app.elf` | `768d9acf5979e7f4` | 같은 빌드의 ARM 앱 | `HANDOFF.md:166`, `artifacts/program_zybo.tcl:32`, `tools/capture_dataset.py:178` |
| `fsbl.elf` | `528b43028ed835d5` | 같은 빌드의 FSBL | `HANDOFF.md:167` |
| `fourier_pre_latch.bit` | `6a1fcd2477a063ea` | fault latch 넣기 전. 실측 모델을 처음 올린 이미지(2026-09-14) | `HANDOFF.md:97`, `HANDOFF.md:169`, `artifacts/hardware_validation_2026-09-14.md:12`, `artifacts/real_model_gate_state_2026-09-14.json:18` |
| `fourier_pre_latch.xsa` | `70e2122d94bc560a` | 같은 시점 XSA | `HANDOFF.md:99`, `artifacts/hardware_validation_2026-09-14.md:13` |
| `fourier_app_pre_latch.elf` | `8bd647a3f71f0b02` | 같은 시점 ARM 앱 | `HANDOFF.md:101`, `artifacts/hardware_validation_2026-09-14.md:14`, `artifacts/real_model_gate_state_2026-09-14.json:19` |
| `fsbl_pre_latch.elf` | `d5a001a590b69b58` | 같은 시점 FSBL. `5efb3b3` 직전의 `fsbl.elf`와 바이트까지 같다 | 이름·해시 인용 없음. `HANDOFF.md:169`의 "`*_pre_latch.*` 이름으로 보존"이 가리킨다 |
| `fourier_pre_fault_injection.bit` | `ee5f552961476521` | fault injection 넣기 전. 2026-09-12 보드 이미지(당시 이름 `fourier.bit`) | `measurements/normal_01.json:18` ~ `normal_03.json:18`, `measurements/pilots/abnormal_pilot_01.json:18`, `measurements/rejected_wrong_supply_13v_do_not_train/normal_01.json:18`, `normal_02.json:18`, `artifacts/HANDOFF_2026-09-12.md:37`, `artifacts/hardware_replay_summary_2026-09-12.json:6`, `artifacts/mpu6500_hardware_summary_2026-09-13.json:34` |
| **`fourier_pre_real_model.bit`** | **`98ea0a59087d08f5`** | **50 % 데이터셋을 모은 이미지.** 실측 모델 넣기 전. 같은 바이트의 옛 이름 `fourier_fault_injection.bit`는 `cbb8a89`에서 지웠다 | `measurements/final_50pct/*.json` 6개의 18줄, `measurements/dataset_50pct/dataset.json:50` 외 5곳, `data/dataset_source.json:50` 외 5곳, `measurements/pilots/fault_ripple_pilot_01.json:18`, `measurements/pilots/normal_50pct_pilot_01.json:18`, `artifacts/hardware_validation_2026-09-14.md:15`, `artifacts/real_dataset_summary_2026-09-14.json:21` |
| `fourier_app_pre_real_model.elf` | `175fa0cf42e1ff9e` | 위 두 이미지와 함께 쓴 ARM 앱 | 위 두 행의 측정 JSON 14개의 19줄, `measurements/dataset_50pct/dataset.json:51` 외 5곳, `data/dataset_source.json:51` 외 5곳, `artifacts/hardware_validation_2026-09-14.md:16`, `artifacts/mpu6500_hardware_summary_2026-09-13.json:35`, `artifacts/real_dataset_summary_2026-09-14.json:22` |
| `fourier_safety_supervisor.bit` | `a57f472a1c4f31c3` | safety supervisor 시험 이미지(2026-09-15) | `HANDOFF.md:210`, `artifacts/safety_supervisor_hardware_2026-09-15.md:17`, `artifacts/CONTINUATION_GUIDE_2026-09-15.md:205`, `artifacts/program_zybo_safety.tcl:20`, `docs/README_VALIDATION_HISTORY.md:101` |
| `fourier_safety_supervisor.xsa` | `344c6a754543682b` | 같은 시험의 XSA | `HANDOFF.md:211`, `artifacts/safety_supervisor_hardware_2026-09-15.md:18`, `artifacts/CONTINUATION_GUIDE_2026-09-15.md:206` |
| `fourier_safety_supervisor.elf` | `be278a0fe3efc8fd` | 같은 시험의 ARM 앱 | `HANDOFF.md:212`, `artifacts/safety_supervisor_hardware_2026-09-15.md:19`, `artifacts/CONTINUATION_GUIDE_2026-09-15.md:207`, `artifacts/program_zybo_safety.tcl:34` |

측정 JSON은 이미지를 해시로만 가리킨다. 이름으로 인용되지 않아도 지우지 않는다.

- 2026-09 기록 문서의 `artifacts/fourier.bit`, `fourier.xsa`, `fourier_app.elf`, `fsbl.elf`는 그날 그 이름에 있던 파일이다. 해시로 구별한다.
  - `artifacts/hardware_validation_2026-09-14.md:12-14`의 세 해시는 지금의 `*_pre_latch.*`다.
  - `artifacts/latch_build_2026-09-14.md:27-30`의 네 해시는 `5efb3b3` 판이다. 지금 `artifacts/`에는 없다. `git show 5efb3b3:artifacts/fourier.bit`처럼 꺼낸다.

## MATLAB 패키지

| 파일 | SHA-256 앞 16자리 | 상태 | 인용 |
|---|---|---|---|
| `matlab_input_v6.zip` | `5ddb2c31b07ab0e7` | 현재. 정수 Golden | `README.md:439`, `tools/package_matlab.py:15` |
| `matlab_measured_input_v6.zip` | `2b8d735816323117` | 현재. 실측 | `README.md:440`, `tools/package_measured.py:75`, `tools/package_research.py:65`, `docs/MATLAB_SIMULINK_MEASURED.md:56` |
| `matlab_research_input_v5.zip` | `2b1c414c353f926c` | 현재. 6자유도 연구 | `README.md:441`, `tools/package_research.py:19`, `docs/MATLAB_SIMULINK_RESEARCH.md:120` |
| `matlab_input_v4.zip` | `3fdbb7840856524d` | 옛 판. 증거가 인용해 남긴다 | `docs/evidence/ila_pwm_2026-12-03/validation.json:85` |
| `matlab_research_input_v4.zip` | `088b6b799e6025c9` | 옛 판. 증거가 인용해 남긴다 | `docs/evidence/ila_pwm_2026-12-03/validation.json:86` |
| `matlab_results.zip` | `59a06415f3807f41` | 2026-09-14 MATLAB 검사 결과 묶음 | `artifacts/latch_build_2026-09-14.md:33`, `artifacts/real_model_gate_state_2026-09-14.json:4` |

- 현재 판은 `README.md:439-441`과 `tools/package_*.py`의 기본 출력 이름이 정한다.
- `RUN_MATLAB_CHECKS.m:70`은 같은 이름의 새 결과 묶음을 `reports/`에 만든다. `artifacts/matlab_results.zip`은 그 2026-09-14 사본이다.
- 지운 옛 판 12개는 아래 "지운 파일"에 있다.

## 그 밖

### 보고서, 스크립트, 옛 결과

| 파일 | 내용 |
|---|---|
| `timing.rpt`, `utilization.rpt`, `drc.rpt`, `check_timing.rpt` | 2026-09-14 fault latch 최종 빌드의 Vivado 보고서다. 생성 시각은 2026-09-14 13:42다(`artifacts/timing.rpt:4`). WNS +0.039 ns, WHS +0.013 ns와 LUT 11,265, 레지스터 7,272, BRAM 1, DSP 5가 `artifacts/latch_build_2026-09-14.md:14-19`와 같다. 그 빌드의 비트스트림(`cc48b9e7577f06f7`, `artifacts/latch_build_2026-09-14.md:27`)은 지금 `artifacts/`에 없다. 경로로 인용하는 문서는 없다. README의 자원·타이밍 수치는 `docs/evidence/2026-09-17_*.rpt`를 쓴다(`README.md:352`, `STATUS.md:25`). |
| `postroute_fourier_timing.tcl` | 기본 배선의 −0.161 ns setup 위반을 `phys_opt_design`과 `route_design`으로 고친 절차 기록이다(5 ~ 10줄). 출력은 `reports/fourier_postroute/`로 간다(12줄). 위 네 보고서의 6줄 `Command`도 이 폴더를 적는다. |
| `hardware_replay_summary_v5.json`, `hardware_replay_summary_2026-09-12.json` | **타이머 환산 버그가 있던 시점의 값이다**(cpu_us 847 ~ 852, e2e_us 26 ~ 27). 이 두 파일의 수치를 인용하지 않는다. 현재 기준값은 cpu_us 평균 3,391.43 µs, e2e_us 평균 107.56 µs다(`HANDOFF.md:467-472`). |
| `uart_benchmark_100_v5.csv` | replay 100회 benchmark의 UART 원본이다. cpu_us, PL·NPU 클럭, e2e_us의 최솟값·중앙값·최댓값이 `hardware_replay_summary_v5.json`과 같다. 같은 버그 시점 값이다([성능 문서](../docs/PERFORMANCE.md) 14줄). |
| `matlab_reference.mat`, `fourier_npu_algorithm.slx` | 2026-09-13 MATLAB 검사 결과다. `cb955e5` 판 `matlab_results.zip` 안의 같은 이름 파일과 바이트까지 같다. 지금은 `RUN_MATLAB_CHECKS.m:50`(모델), `:65`(MAT)가 같은 이름을 `reports/`에 만든다. `artifacts/` 경로로 읽는 도구는 없다. |
| `program_zybo.tcl`, `program_zybo_safety.tcl`, `ps7_init.tcl` | 2026-09 보드 올리기 스크립트다. `program_zybo.tcl`은 `fourier.bit`와 `fourier_app.elf`(18, 32줄)를, `program_zybo_safety.tcl`은 `fourier_safety_supervisor.*`(20, 34줄)를 올린다. 둘 다 `ps7_init.tcl`을 부른다(25줄, 27줄). |
| `HANDOFF_2026-09-12.md`, `CONTINUATION_GUIDE_2026-09-15.md` | 옛 인수인계다. 현재 판은 루트 [HANDOFF.md](../HANDOFF.md)다. 이름으로 인용하는 곳은 없다. 기록이므로 남긴다. |

### 날짜가 붙은 기록

그날의 기록이다. 고치지 않는다. 설명은 각 파일의 제목 줄이나 첫 내용에서 옮겼다.

| 파일 | 내용 |
|---|---|
| `uart_mpu6500_init_2026-09-13.csv` | UART 원본. 센서 초기화와 `WHO_AM_I,0x70` |
| `uart_mpu6500_stationary_2026-09-13.csv` | UART 원본. 정지 상태 X축 `SAMPLE` |
| `uart_mpu6500_sensor_infer_2026-09-13.csv` | UART 원본. 실센서 추론 `RESULT,sensor` |
| `uart_replay_mpu6500_firmware_2026-09-13.csv` | UART 원본. 저장 프레임 재생 `RESULT,replay_normal` |
| `mpu6500_hardware_summary_2026-09-13.json` | MPU-6500 연결 시험 요약. 위 CSV 네 개를 37 ~ 40줄에 적는다 |
| `hardware_validation_2026-09-14.md` | 실측 모델 Zybo 하드웨어 검증 기록 |
| `real_dataset_summary_2026-09-14.json` | 실측 데이터셋과 FP32·INT8 정확도 요약. 수집에 쓴 이미지 해시가 21 ~ 22줄에 있다 |
| `real_model_gate_state_2026-09-14.json` | gate 단계별 결과와 산출물 해시. 14 ~ 17줄은 fault latch 빌드의 해시다 |
| `latch_build_2026-09-14.md` | Fault latch 최종 빌드 기록 |
| `latch_hardware_summary_2026-09-14.json` | fault latch 실물 시험 요약. 연속 이상 판정, 차단, clear·재arm |
| `safety_supervisor_hardware_2026-09-15.md` | Safety supervisor hardware validation — 2026-09-15 |
| `single_board_integration_2026-09-16.md` | 단일보드 통합 실물 시험 — 2026-09-16 |
| `single_board_integration_2026-09-17.md` | 2026-09-17: PI 런타임 확장 · 시스템 식별 · encoder C2 quadrature |

[성능 문서](../docs/PERFORMANCE.md) 14줄에 따르면 2026-09-12와 2026-09-14 기록의 `cpu_us`·`e2e_us`는 타이머 버그로 약 4분의 1로 출력된 값이다.

### 하위 폴더

| 폴더 | 파일 수 | 내용 |
|---|---:|---|
| `experiments/` | 16 | PI·외란·시스템 식별 실험 CSV다. 이름 끝의 `_v2` ~ `_v5`는 같은 시험을 다시 한 순서다(`artifacts/single_board_integration_2026-09-16.md:262-300`, `artifacts/single_board_integration_2026-09-17.md:120`). `tools/check_matlab_modules.py:106`과 `matlab/measured/load_measured_motor.m:31`이 이 폴더를 읽는다. `tools/check_vhdl_preservation.py:19-20`의 보호 범위에 들어 있다. |
| `safety_logs_2026-09-15/` | 12 | safety supervisor 시험의 UART·JTAG 원본이다(`artifacts/CONTINUATION_GUIDE_2026-09-15.md:214`). 같은 내용의 다른 이름 하나를 `05ba3de`에서 지웠다. |

## 지운 파일

| 커밋 | 지운 파일 | 까닭 |
|---|---|---|
| `cbb8a89` | `fourier_fault_injection.bit` | `fourier_pre_real_model.bit`와 바이트까지 같다(`98ea0a59087d08f5`) |
| `c37427d` | `matlab_input.zip`, `matlab_input_v2.zip`, `matlab_input_v3.zip`, `matlab_input_v5.zip`, `matlab_measured_input.zip`, `matlab_measured_input_v2.zip`, `matlab_measured_input_v3.zip`, `matlab_measured_input_v4.zip`, `matlab_measured_input_v5.zip`, `matlab_research_input.zip`, `matlab_research_input_v2.zip`, `matlab_research_input_v3.zip` | 쓰지 않는 옛 판 12개다. 크기와 해시는 커밋 메시지에 있다 |
| `05ba3de` | `safety_logs_2026-09-15/safety_normal_01_initial_watchdog_trip.csv` | 남은 `safety_normal_01_cause2.csv`와 바이트까지 같다(`6a3c5c29e449aee2`) |

- 2026-09 기록 문서 두 개는 지운 `matlab_input.zip`을 아직 이름으로 적는다. 당시 기록이라 고치지 않는다.
  - `artifacts/CONTINUATION_GUIDE_2026-09-15.md:26`, `:31`, `:304`
  - `artifacts/latch_build_2026-09-14.md:32`. 이 줄의 해시 `fc2c20174e803ef6`은 지운 마지막 판(`0fdffe4831dc7a58`)과 다르다. 이 해시의 파일은 `git show 5efb3b3:artifacts/matlab_input.zip`으로 꺼낸다.
- 다른 지운 이름은 이 색인 밖에서 인용되지 않는다.
- 지운 파일의 마지막 판은 `git show <삭제 커밋>^:<경로>`로 꺼낸다. 예 : `git show c37427d^:artifacts/matlab_input.zip > matlab_input.zip`

## ZIP을 새 판으로 바꿀 때

새 판 ZIP을 만든 커밋에서 이전 판을 `git rm`하고 이 표를 고친다. 이전 판을 증거(`docs/evidence/**`)가 인용하면 남기고 표에 그 이유를 적는다.

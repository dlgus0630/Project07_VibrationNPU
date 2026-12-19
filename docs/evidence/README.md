# docs/evidence 색인

검증과 정리 작업마다 남긴 증거다. 주제와 날짜가 붙은 폴더 21개와 바로 아래 파일 20개(이 README 제외)가 있다.

- 표의 증거 경로는 이 폴더 기준이다. 도구 경로는 저장소 루트 기준이다.
- 보드 이미지와 2026-09 보드 기록은 [artifacts 색인](../../artifacts/README.md)에 있다.

## 지우거나 고치면 안 되는 곳

도구가 아래 파일을 기준선으로 읽는다. `before/` 사본은 현재 파일과 바이트까지 같아도 지우지 않는다.

| 경로 | 읽는 도구 |
|---|---|
| `matlab_modules_2026-12-03/` (특히 `before/`) | `tools/audit_matlab_interfaces.py:9`, `tools/check_matlab_modules.py:22` |
| `matlab_readability_2026-12-02/before/` | `tools/check_matlab_readability.py:27` |
| `readability_complete_2026-11-15/before/` | `tools/check_firmware_equivalence.py:19`, `tools/check_vhdl_preservation.py:47` |
| `golden_model_readability_2026-11-15/golden_before.c` | `tools/check_golden_equivalence.py:21`. SHA-256도 `:22`에 고정돼 있다 |
| `capture_manifest.json`과 그 안에 해시로 적힌 파일 전부 | `tools/check_vhdl_preservation.py:63-65`. 해시가 하나라도 바뀌면 실패한다 |
| `2026-09-17_matlab_reference.mat` | `tools/render_readme_npu_reference.py:20` |
| `gui_2026-12-03/` (`.vcd.gz`, `.wdb`) | `tools/check_portfolio_waveforms.py:8,13`, `gui_2026-12-03/open_wave_view.tcl:12,24` |
| `f2_runner_design_2026-12-11/` | `tools/selftest/selftest_sim_runner.py:34` |
| `f2_stage1_2026-12-11/selftest_output.txt` | `tools/selftest/selftest_sim_runner.py:12`. 이 줄이 기대값을 이 파일의 최종 판정이라고 적는다. 도구가 파일을 읽지는 않는다 |

- `capture_manifest.json`은 파일 42개의 해시를 적는다. 이 폴더 바로 아래 파일 19개와 `build/`, `reports/`, `data/`, `tools/`, `docs/images/`, `measurements/`의 파일 23개다.

## 폴더 목록

제목은 각 폴더 `README.md`의 제목 줄이다. 날짜 순서다.

| 폴더 | 제목 |
|---|---|
| [`golden_model_readability_2026-11-15/`](golden_model_readability_2026-11-15/README.md) | C 골든 모델 함수 분리 검증 |
| [`readability_complete_2026-11-15/`](readability_complete_2026-11-15/README.md) | 실행 코드·검증 코드 가독성 정리 기록 |
| [`vhdl_2026-11-15/`](vhdl_2026-11-15/README.md) | 2026-11-15 VHDL 전환 검증 |
| [`vhdl_pid_readability_2026-11-15/`](vhdl_pid_readability_2026-11-15/README.md) | PI 계산식 정리 후 검증 |
| [`vhdl_structure_2026-11-15/`](vhdl_structure_2026-11-15/README.md) | 2026-11-15 VHDL 모듈·프로세스 구조 검증 |
| [`matlab_readability_2026-12-02/`](matlab_readability_2026-12-02/README.md) | MATLAB 함수 구조 정리와 수치 비교 |
| [`gui_2026-12-03/`](gui_2026-12-03/README.md) | 2026-12-03 실제 Vivado/XSim GUI 캡처 |
| [`ila_pwm_2026-12-03/`](ila_pwm_2026-12-03/README.md) | PWM ILA 블록 디자인 검증 — 2026-12-03 |
| [`matlab_modules_2026-12-03/`](matlab_modules_2026-12-03/README.md) | MATLAB 전체 모듈 가독성 정리 |
| [`vivado_layout_2026-12-04/`](vivado_layout_2026-12-04/README.md) | Vivado VHDL 블록 디자인 배치 검증 |
| [`host_tests_2026-12-07/`](host_tests_2026-12-07/README.md) | 펌웨어 가상 BSP 시험과 PC 수집 시험 재실행 (2026-12-07) |
| [`reference_move_2026-12-07/`](reference_move_2026-12-07/README.md) | Verilog 참조 이동 뒤 회귀 (2026-12-07) |
| [`sv_migration_2026-12-07/`](sv_migration_2026-12-07/README.md) | SystemVerilog 이전 회귀 (2026-12-07) |
| [`constants_2026-12-08/`](constants_2026-12-08/README.md) | 공통 상수 생성 (W1-7, 2026-12-08) |
| [`sv_style_2026-12-09/`](sv_style_2026-12-09/README.md) | SystemVerilog 작성 형식 정리 (main, 2026-12-09) |
| [`vhdl_style_2026-12-10/`](vhdl_style_2026-12-10/README.md) | VHDL 대표 파일 작성 형식 정리 (main, 2026-12-10) |
| [`class_verification_2026-12-11/`](class_verification_2026-12-11/README.md) | CLASS 레지스터 검증 공백 보완 (2026-12-11) |
| [`f2_runner_design_2026-12-11/`](f2_runner_design_2026-12-11/README.md) | F2 검증 자동화 : 분석, 실험, 설계 (2026-12-11) |
| [`f2_stage1_2026-12-11/`](f2_stage1_2026-12-11/README.md) | F2 구현 1단계 : 공통 실행기와 VHDL 실행기 적용 (2026-12-11) |
| [`vhdl_style_2026-12-11/`](vhdl_style_2026-12-11/README.md) | VHDL 작성 표준 확대 적용 (main, 2026-12-11) |
| [`baseline_threshold_2026-12-19/`](baseline_threshold_2026-12-19/README.md) | 단순 기준선 : 특징 하나와 임계값 하나 (2026-12-19) |

## 바로 아래 파일

| 파일 | 내용 |
|---|---|
| `2026-09-17_*` 16개 (`.rpt` 4개, `tb_*.log` 9개, `matlab.pass`, `matlab_reference.mat`, `fourier_npu_algorithm.slx`) | 2026-09-17 Verilog 참조 구현 전체 빌드 기록(README 자원·타이밍 표의 근거) |
| `capture_manifest.json` | 2026-09-25 GUI 캡처 때 남긴 입력 파일 해시 목록. 위 표대로 도구가 읽는다 |
| `capture_timing_summary.rpt` | 2026-09-25 GUI에서 다시 낸 타이밍 요약. WNS·WHS가 `2026-09-17_timing.rpt`와 같다(`docs/SCREENSHOT_PROVENANCE.md:63`) |
| `motor_safety.wcfg`, `motor_safety_detail.wcfg` | XSim 파형 표시 설정(`docs/SCREENSHOT_PROVENANCE.md:82`) |

이 20개는 모두 `capture_manifest.json` 자신이거나 그 안에 해시로 적혀 있다.

## 새 증거를 넣을 때

새 증거는 `<주제>_<날짜>/` 폴더에 README와 함께 넣고 이 목록에 한 줄을 더한다. 이미 있는 증거 파일은 고치지 않는다.

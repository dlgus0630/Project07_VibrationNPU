# Project07 VibrationNPU

### Programmable INT8 NPU for Vibration-Based Motor Protection, in SystemVerilog (v2)

Zybo Z7-20에서 모터 진동을 분류하는 프로그래머블 INT8 NPU를 SystemVerilog로 설계합니다. 같은 RTL을 FPGA(Vivado)와 오픈소스 ASIC 흐름(OpenROAD, SKY130)으로 구현해 비교합니다.

이 브랜치(main)는 v2입니다. 보드에서 끝낸 v1은 [`v1.0` 태그](https://github.com/dlgus0630/Project07_VibrationNPU/tree/v1.0)에 고정돼 있습니다. 요약은 [아래](#v1-요약)에 있습니다.

## 현재 상태

| 단계 | 내용 | 상태 | 근거 |
|---|---|---|---|
| 0-1 | 도구별 SystemVerilog 문법 지원 시험과 사용 범위 결정 | 끝남 (2026-12-13 승인) | [SV 사용 범위](docs/sv_subset.md), [실행 증거](docs/evidence/sv_matrix_2026-12-13/README.md) |
| 0-2 | 작은 모듈 두 개(`mac_pipe`, `async_fifo`)로 린트 → 시뮬레이션 → 형식 검증 → FPGA → ASIC 흐름 시험 | 진행 중. 설계 문서, TB, 형식 검사기, 실행기는 준비됐고 RTL은 작성 전이다 | [0-2 설계](docs/0-2_flow_test_design.md), [실행기](flow/flow02/README.md) |
| 1 | 요구사항, 성능 모델, 코어 RTL | 진행 중. 요구사항과 구조 초안(결정 CA1, CA4 ~ CA25 승인), 비트 정확 기준 모델(1-3), 성능 모델 v0(1-4), 단일 사양 파일과 생성기(1-2, 값은 1-1 뒤에 채움), 코어 이식성 검사가 준비됐다. 계산값(1-1)과 코어 RTL은 다음이다 | [요구사항](docs/requirements.md), [구조](docs/architecture.md), [기준 모델](model/ref/README.md), [성능 모델](model/perf/README.md), [사양](spec/README.md), [이식성 검사](flow/lint/README.md) |
| 2 | 비트 폭·파이프라인 탐색, 검증 강화 | 예정 | — |
| 3 | 컴파일러와 모델 교체, 센서 입력, PS 소프트웨어 | 예정 | — |
| 4 | 클럭 도메인 분리, ASIC 전체 흐름, 에너지 | 예정 | — |
| 5 | 보드 실측 하루 : 데이터 수집 → 학습 → 적재 → 실시간 측정 | 예정 | — |

## 폴더 구조

| 폴더 | 설계 단계 | 내용 |
|---|---|---|
| [`docs/`](docs/) | 요구 → 구조 | 설계 문서, 결정 기록, 실행 증거(`docs/evidence/`), [경로 표](docs/path_map_2026-12.md) |
| `rtl/` | RTL | `rtl/common/`, `rtl/core/`. RTL이 들어올 때 생긴다 |
| [`tb/`](tb/) | 검증 | 자가 판정 시뮬레이션 TB |
| [`formal/`](formal/) | 검증 | SymbiYosys 형식 검증 검사기와 `.sby` |
| [`constraints/`](constraints/) | 구현 | FPGA `.xdc`, ASIC `.sdc` |
| [`flow/`](flow/) | 구현 | FPGA(Vivado), ASIC(ORFS), 0-2 흐름 실행기, SV 호환 시험, 코어 이식성 검사(`flow/lint/`), 공용 실행 도구(`flow/common/`) |
| [`spec/`](spec/) | 기준 | 단일 사양 파일(`accel_spec.toml`)과 생성기. RTL·기준 모델·PS가 쓸 SV 패키지, Python 모듈, C 헤더를 만든다 |
| [`model/`](model/) | 기준 | v1 실측 데이터셋과 단순 기준선(`model/baseline/`), 비트 정확 기준 모델과 시험 벡터 생성(`model/ref/`), 성능 모델(`model/perf/`) |

## 재현 방법

| 도구 | 판 |
|---|---|
| OSS CAD Suite (Verilator, SymbiYosys, Yosys + slang) | `20261211` |
| Vivado / XSim | 2024.2 |
| OpenROAD-flow-scripts + SKY130 HD | ORFS `16b0cb56` |
| KLayout | 0.30.7 |
| Python | 3.12 |

도구 위치와 설치 방법은 각 실행기 README에 있습니다. 저장소 루트에서 부릅니다.

```
python3 flow/sv_matrix/run_sv_matrix.py   # SV 문법 호환 시험
python3 flow/flow02/run_flow02.py         # 0-2 흐름 시험 (린트, TB, 형식 검증, FPGA, 넷리스트 시뮬레이션)
python3 flow/asic/run_asic.py --design mac_pipe --mul-stages 1   # ASIC 흐름 (ORFS). 설계마다 한 번
python3 flow/asic/run_asic.py --design async_fifo
python3 -B -m unittest discover -s model/ref -p 'test_*.py'    # 기준 모델 시험
python3 -B -m unittest discover -s model/perf -p 'test_*.py'   # 성능 모델 시험
python3 -B -m unittest discover -s model/baseline -p 'test_*.py'   # 단순 기준선과 run 간 편차 시험
python3 -B -m unittest discover -s spec -p 'test_*.py'         # 사양 생성기 시험
python3 -B -m unittest discover -s flow/lint -p 'test_*.py'    # 이식성 검사 시험
python3 -B flow/lint/check_portability.py rtl/core             # 코어 RTL 이식성 검사 (rtl/core가 없으면 종료 코드 2)
```

RTL 파일이 없으면 그 파일이 필요한 작업만 ERROR(`source missing`)로 끝나고 나머지는 그대로 돕니다. 넷리스트 시뮬레이션(gls)은 같은 실행의 FPGA 작업이 만든 넷리스트를 쓰므로, FPGA 작업이 RTL 없이 끝나면 ERROR(`netlist missing`)가 됩니다. 선택 인수는 [0-2 실행기](flow/flow02/README.md), [ASIC 흐름](flow/asic/README.md), [SV 호환 시험](flow/sv_matrix/README.md)에 있습니다.

## v1 요약

v1은 64점 FFT와 고정 INT8 MLP 가속기, PI·PWM 모터 제어, 안전 회로를 Zybo Z7-20에 올린 진동 기반 모터 보호 시스템입니다. 2026-09에 Verilog로 보드 검증을 했고, 2026-11에 같은 설계를 VHDL로 다시 구현해 클럭 단위 동등성을 확인했습니다. 아래 보드 수치는 2026-09 Verilog 구현의 결과입니다.

- 저장 입력 100/100에서 CPU 기준 모델과 PL의 결과가 같았습니다.
- 이상 판정이 이어지면 PWM이 50% → 25% → LOW로 바뀌는 것을 JD1에서 오실로스코프로 확인했습니다.
- XSim 회귀 13개가 통과했고, C 정수 모델은 10,651개 입력으로 비교했습니다.
- FFT·특징 추출·INT8 추론이 ARM 3.391 ms에서 PL 0.108 ms가 됐습니다(31.5배, ARM D-cache OFF 조건).
- 검증 120창에서 INT8 118/120이었습니다. 같은 분할에서 RMS 임계값 하나도 120/120이라, 이 데이터만으로는 MLP가 단순 기준선보다 낫다고 말할 수 없습니다.

| 보드 구성 | PWM 25% 제한 (JD1) | 래치 정지 LOW (JD1) |
|---|---|---|
| ![Zybo Z7-20, 모터 드라이버, 엔코더 모터와 오실로스코프](https://raw.githubusercontent.com/dlgus0630/Project07_VibrationNPU/v1.0/docs/images/npu_hardware_main.png) | ![JD1 25% 듀티 실측](https://raw.githubusercontent.com/dlgus0630/Project07_VibrationNPU/v1.0/measurements/scope_captures_2026-09-15/jd1_pwm_derated_25pct.jpg) | ![JD1 정적 LOW 실측](https://raw.githubusercontent.com/dlgus0630/Project07_VibrationNPU/v1.0/measurements/scope_captures_2026-09-15/jd1_pwm_latched_0pct.jpg) |
| `v1.0` 태그의 `docs/images/npu_hardware_main.png` | `v1.0` 태그의 `measurements/scope_captures_2026-09-15/jd1_pwm_derated_25pct.jpg` | `v1.0` 태그의 `measurements/scope_captures_2026-09-15/jd1_pwm_latched_0pct.jpg` |

자세한 내용은 [v1 README](https://github.com/dlgus0630/Project07_VibrationNPU/blob/v1.0/README.md), 고정 시점의 상태는 [v1 STATUS](https://github.com/dlgus0630/Project07_VibrationNPU/blob/v1.0/STATUS.md)에 있습니다. v1을 고칠 일이 생기면 [`v1` 브랜치](https://github.com/dlgus0630/Project07_VibrationNPU/tree/v1)에 커밋하고 새 태그(`v1.1`)를 붙입니다.

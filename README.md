# Project07_VibrationNPU | Zynq FFT·INT8 NPU와 모터 제어 RTL 설계·검증

모터 하우징의 진동을 읽어 정상 운전과 **주입한 32 Hz 토크 리플**을 분류하고, 이상이 이어지면 PWM 출력을 제한한다. ARM은 센서 수집과 로그를 담당한다. **100 MHz PL**에는 64점 FFT·INT8 NPU, 엔코더 기반 PI·PWM, ARM 정지를 감시하는 watchdog을 VHDL로 구현했다.

**Zybo Z7-20 · Zynq-7000 XC7Z020 · VHDL RTL / ARM C · Vivado/XSim 2024.2 · MATLAB/Simulink**

| 확인 항목 | 결과 | 근거 |
|---|---|---|
| RTL 기능·프로토콜 | XSim **13개 시험 통과**. 기준 벡터, AXI backpressure, BRAM 전송, reset·fault 검사 | [검증 흐름](#검증-흐름) |
| NPU 처리 지연 | 고정소수점 NPU **18클럭 (180 ns)**, Golden 20개 입력의 정수 중간값 일치 | [NPU 처리 파형](#npu-처리-파형) |
| SoC 통합 디버깅 | AXI로 watchdog 카운터를 읽고 ARM 정지 시 trip 조건을 보드에서 확인 | [watchdog 디버깅](#watchdog-디버깅) |
| 보드 계측 | 저장 입력 100/100 CPU–PL 결과 일치. 이상 판정에 따른 **50% → 25% → LOW**를 JD1에서 확인 | [실물 측정 결과](#실물-측정-결과) |

![Zybo Z7, 모터 드라이버와 엔코더 모터, 전원 공급기, 오실로스코프로 구성한 시험 장비](docs/images/npu_hardware_main.png)

## SoC 아키텍처

PS가 SPI 레지스터를 통해 MPU-6500 X축 데이터를 읽고, signed INT16 샘플 64개를 듀얼 포트 BRAM에 쓴다. AXI4-Lite로 `START`를 보내면 PL이 FFT와 분류를 실행하고 BRAM에 결과를 기록한다. 분류 결과는 `class_valid`와 함께 PL의 모터 보호 회로에 직접 전달된다.

![Vivado에서 연 실제 Zynq PS, AXI, BRAM, 가속기와 모터 제어 IP 연결](docs/images/vivado_block_design.png)

Vivado에서 저장된 `system.bd`를 연 화면이다. 현재 VHDL 포트명·폭·전달 방향은 신호 구조도에서 확대해 볼 수 있다. [Vivado 원본 SVG](docs/images/vivado_block_design.svg) · [모듈·신호 구조도](docs/architecture/README.md) · [FSM 4장과 동작도 7장](docs/state_diagrams/README.md)

| 경로 | 설계 판단 |
|---|---|
| [SPI FSM](fourier/vhdl/mpu_spi_fsm.vhd) · [ARM 센서 수집](fourier/firmware/sensor_spi.c) | CS를 유지한 채 두 바이트를 읽어 16비트 샘플을 완성한다. ARM이 수집 순서와 프레임 구성, UART 로그를 담당한다. |
| [AXI 레지스터](fourier/vhdl/axi_registers_rtl.vhd) · [BRAM 처리 FSM](fourier/vhdl/vibration_core_fsm.vhd) | 주소와 데이터를 독립적으로 받는다. BUSY 중 START는 거부하고, 입력 읽기부터 결과 11워드 기록까지 완료한 뒤 DONE을 올린다. |
| [FFT·특징 추출](fourier/vhdl/fft64_features_fsm.vhd) · [INT8 NPU](fourier/vhdl/npu_2pe_fsm.vhd) | radix-2 FFT의 6개 단계마다 1비트 스케일링한다. 네 대역의 `abs(Re)+abs(Im)` 합을 양자화하고, MAC PE 2개를 재사용해 `4 → 4 ReLU → 2`를 계산한다. |
| [엔코더 속도](fourier/vhdl/encoder_speed_rtl.vhd) · [PI FSM](fourier/vhdl/pid_controller_fsm.vhd) | 100 Hz 제어 tick에서 PL이 속도 추정과 PI·anti-windup을 처리한다. C1은 속도 추정, C1/C2는 방향과 직교 위상 오류 진단에 사용한다. |
| [안전 회로](fourier/vhdl/safety_supervisor_rtl.vhd) · [PWM](fourier/vhdl/pwm_period_rtl.vhd) | 분류 완료 때 연속 이상을 센다. 한 번이면 경고, 두 번이면 듀티 최대 25%, 세 번이면 차단을 래치한다. 구동 중 heartbeat 단절도 독립적으로 감시하며 SW0 OFF → ON으로 정지를 해제하고 재arm한다. |

### AXI4-Lite와 공유 BRAM

| 주소 | 주요 계약 |
|---|---|
| `0x43C00000` 제어 영역 | `+0x00` START·clear, `+0x04` BUSY·DONE·오류·안전 상태, `+0x08/+0x0C/+0x10` class와 처리 클럭 |
| `0x43C00040` ~ `0x43C00064` | SPI 명령·응답, heartbeat, 속도·PWM telemetry, watchdog 카운터 |
| `0x43C00068` ~ `0x43C00080` | open-loop 설정, PI 게인·anti-windup, quadrature 진단 |
| `0x40000000` BRAM | word 0~63에 INT16 샘플, word 256~266에 feature·hidden·logits·class |

B/R 수신 측이 준비될 때까지 응답을 유지한다. 아래 쓰기 파형에서 AW는 **55 ns**, W는 **95 ns**에 수신된다. `BREADY=0`인 동안 `BVALID`는 유지되고 **135 ns** 수신 에지에서 응답이 완료된다. [레지스터 정의](fourier/vhdl/vibration_regs.vhd) · [수치·주소 계약](DESIGN.md)

![AW와 W의 독립 수신 및 B 채널 backpressure를 보여 주는 XSim 파형](docs/images/gui_2026-12-03/axi_handshake.png)

## Watchdog 디버깅

| 단계 | 확인한 내용 |
|---|---|
| 관측 | 500 ms로 설계한 watchdog이 초기 ARM 정지 시험에서 모터 전류·LED 관측 기준 약 1.5 s 뒤에 동작하는 것처럼 보였다. |
| 계측 경로 추가 | PL의 `watchdog_count`를 AXI 읽기 주소 `0x43C00064`에 연결했다. ARM을 halt한 뒤 JTAG로 카운터와 fault 상태를 직접 읽었다. |
| 재확인 | 두 시험에서 카운터 증가율은 100 MHz 기준 오차 0.06% 이내였다. 카운터가 **49,999,999**에 도달했을 때 watchdog·fault latch가 함께 설정됐다. ARM 정지 시점 기준 관측값은 452 ms와 508 ms였다. 마지막 heartbeat 시점과 약 50 ms의 폴링 간격이 관측값에 영향을 준다. |
| 통합 타이밍 | 참조 구현에서 AXI 관측 경로를 추가한 뒤 여유가 작던 PI 적분 가산·포화 경로와 엔코더 곱셈·clamp 경로를 찾아 레지스터로 나눴다. 정수 결과를 유지하며 통합 타이밍을 다시 검증했다. |

[원본 카운터 로그와 타이밍 분석](artifacts/single_board_integration_2026-09-16.md) · [현행 VHDL watchdog TB](fourier/tb_vhdl/tb_safety_supervisor.sv)

센서 재고정 전 검출률이 15%로 낮아졌을 때는 CPU–PL 중간값, 샘플 간격, 주파수 대역 에너지를 차례로 비교했다. 재고정 후 별도 실시간 시험의 주입 이상은 **60/60**, 정상은 **28/30**이었다. [센서 위치와 대역 변화 기록](docs/README_VALIDATION_HISTORY.md) · [실시간 분류 기록](artifacts/hardware_validation_2026-09-14.md)

## 검증 흐름

**MATLAB·C 정수 기준값 → XSim 자동 판정 → Vivado 단위 합성·BD 검증 → 저장된 보드 계측과 대조**

| XSim 시험 | 자동 판정 조건 |
|---|---|
| [FFT·NPU](fourier/tb_vhdl/tb_fft_npu_vhdl.sv) · [VHDL 단독 TB](fourier/tb_vhdl/tb_fft_npu_native_vhdl.vhd) | 기준 프레임 20개의 특징·은닉값·logits·class, NPU 18클럭 |
| [MAC 전수 시험](fourier/tb_vhdl/tb_mac.sv) · [MAC 단독 TB](fourier/tb_vhdl/tb_mac_pe_vhdl.vhd) | signed INT8 곱 65,536조합, bias·hold·wrap과 reset·clear 우선순위 |
| [가속기 코어](fourier/tb_vhdl/tb_core.sv) · [코어 동등성](fourier/tb_vhdl/tb_core_equivalence.sv) | BRAM 소유권, 결과 11워드, busy 유지와 reset abort, 클럭별 출력 비교 |
| [AXI](fourier/tb_vhdl/tb_axi.sv) · [SPI](fourier/tb_vhdl/tb_spi.sv) | AW/W 순서, backpressure, byte strobe, BUSY 중 START 거부, 두 바이트 원자적 수신 |
| [모터 동등성](fourier/tb_vhdl/tb_motor_equivalence.sv) · [PI 동등성](fourier/tb_vhdl/tb_pid_equivalence.sv) | 모터 출력·telemetry의 클럭별 비교, PI 입력 2,000회 |
| [Reset](fourier/tb_vhdl/tb_reset_sync_vhdl.vhd) · [Fault latch](fourier/tb_vhdl/tb_fault_latch.sv) · [Safety](fourier/tb_vhdl/tb_safety_supervisor.sv) | 비동기 reset 인가와 동기 해제, warning·derate·classifier/watchdog 차단 |

회귀 13개는 모두 통과했다. C 정수 모델은 실측 360개를 포함한 10,651개 입력으로 비교했고, ARM 앱 시험은 명령 20개 시나리오와 Cortex-A9 빌드를 포함한다. [XSim 로그·코드 지문](docs/evidence/readability_complete_2026-11-15/) · [C 기준 모델](docs/evidence/readability_complete_2026-11-15/golden_equivalence.json) · [펌웨어 검증](docs/evidence/readability_complete_2026-11-15/firmware_equivalence.json)

### NPU 처리 파형

![XSim에서 npu_busy부터 npu_done까지 18클럭과 정수 분류 결과를 확인한 파형](docs/images/gui_2026-12-03/npu_18cycles.png)

`npu_busy`가 올라간 8,065 ns부터 `npu_done`이 올라간 8,245 ns까지 **180 ns**다. 100 MHz에서 18클럭이며, `cycles=18`과 함께 은닉 활성값·logits·class를 확인한다. [NPU·AXI·SPI 파형 읽는 법](docs/PORTFOLIO_WAVEFORMS.md) · [WDB와 시뮬레이션 로그](docs/evidence/gui_2026-12-03/)

## 타이밍과 자원 사용률

| Vivado 결과 | LUT | FF | DSP | BRAM 타일 | 타이밍 |
|---|---:|---:|---:|---:|---|
| [VHDL 가속기 단위 합성](docs/evidence/gui_2026-12-03/accelerator_utilization.rpt) | 7,298 (13.72%) | 2,893 (2.72%) | 4 | 0 | 단위 합성 자원 |
| [VHDL 모터 제어 단위 합성](docs/evidence/gui_2026-12-03/motor_utilization.rpt) | 790 (1.48%) | 813 (0.76%) | 4 | 0 | 단위 합성 자원 |
| [2026-09-17 전체 참조 구현](docs/evidence/2026-09-17_timing.rpt) | 12,201 (22.93%) | 8,187 (7.69%) | 8 | 1 | **WNS +0.091 ns / WHS +0.020 ns** |

위 두 단위 합성은 2026-12-03 XC7Z020 대상 VHDL out-of-context 결과다. 전체 시스템 수치는 PS·AXI 연결과 공용 BRAM을 포함한 **2026-09-17 Verilog 참조 구현**의 배치배선 기록이다. 전체 참조 구현의 100 MHz 제약에서 TNS·THS는 0.000 ns이며 DRC는 오류 0건, 경고 23건이다. [전체 자원](docs/evidence/2026-09-17_utilization.rpt) · [DRC](docs/evidence/2026-09-17_drc.rpt) · [제약 예외](docs/evidence/2026-09-17_check_timing.rpt)

<details>
<summary>Vivado 타이밍과 VHDL 단위 합성 화면</summary>

![전체 참조 구현의 Vivado Timing Summary](docs/images/vivado_timing_summary.png)

| 가속기 Vivado Utilization | 모터 제어 Vivado Utilization |
|---|---|
| ![가속기 단위 합성 화면](docs/images/gui_2026-12-03/accelerator_utilization.png) | ![모터 단위 합성 화면](docs/images/gui_2026-12-03/motor_utilization.png) |

</details>

## 실물 측정 결과

### JD1 PWM과 VHDL 파형

2026-09-15 보드 시험에서 저장된 이상 프레임을 PL에 세 번 입력하고 오실로스코프로 JD1을 측정했다.

| 정상 50% | 제한 25% | 래치 정지 LOW |
|---|---|---|
| ![JD1 50% 듀티 실측](measurements/scope_captures_2026-09-15/jd1_pwm_baseline_50pct.jpg) | ![JD1 25% 듀티 실측](measurements/scope_captures_2026-09-15/jd1_pwm_derated_25pct.jpg) | ![JD1 정적 LOW 실측](measurements/scope_captures_2026-09-15/jd1_pwm_latched_0pct.jpg) |

![현재 VHDL에서 PWM 50%, 경고, 25%, 래치 LOW, 재arm을 확인한 XSim 파형](docs/images/gui_2026-12-03/pwm_overview.png)

현재 VHDL의 PWM 시험도 **100 MHz / 5,000클럭 주기(20 kHz, 50 µs)**에서 실행했다. 첫 이상 판정은 경고를 올리고 HIGH 2,500클럭(25 µs)을 유지한다. 두 번째 판정은 HIGH 1,250클럭(12.5 µs)으로 줄이며, 세 번째 판정은 `fault=1`과 함께 연속 15,000클럭의 LOW를 확인했다. 보드의 정지 사진에서는 평탄한 LOW 파형으로 차단을 확인한다. [오실로스코프 시험 원본](artifacts/safety_supervisor_hardware_2026-09-15.md) · [조건별 사진·파형 비교](docs/PWM_SCOPE_COMPARISON.md) · [자동 판정 TB](fourier/tb_vhdl/tb_pwm_scope_vhdl.vhd)

### 분류와 제어 계측

| 시험 범위 | 관측 결과 |
|---|---|
| 기록 데이터 평가 | 정상·주입 이상 각 3 run, 총 360 windows. 각 조건의 run 1·2로 학습하고 run 3으로 검증해 FP32 119/120, **INT8 118/120 (98.33%)**. INT8은 정상 58/60, 주입 이상 60/60. |
| 저장 데이터 보드 재생 | CPU–PL 결과 **100/100 일치**. BRAM 입력·결과 기록을 포함한 PL 구간 833클럭(8.33 µs), NPU 18클럭(100 MHz). |
| 속도 추종·정지 | 지령 2048, 측정 2040~2045로 오차 0.4% 이내. classifier 정지 때 전류 0.13 A → 0.01 A, 명시적 재arm 후 0.13 A. |
| 외란·PI 게인 비교 | 12→9→12 V 외란 2회에서 속도 최대 −14.6%, 약 1.5~2 s 회복. PI 비교에서는 overshoot 11.10% → 3.68%, 후보 게인의 상승 응답은 느려졌다. |

[데이터 분리·정확도](docs/REAL_DATASET.md) · [저장 데이터 벤치마크](docs/PERFORMANCE.md) · [보드 통합 계측](artifacts/single_board_integration_2026-09-16.md) · [PI·quadrature 추가 계측](artifacts/single_board_integration_2026-09-17.md) · [실측 CSV](artifacts/experiments/)

<details>
<summary>이전 통합 파형과 제어 실험 세부 조건</summary>

![참조 RTL의 XSim 모터 안전 통합 파형](docs/images/xsim_motor_safety.png)

2026-09-17 참조 RTL의 저장된 XSim WDB를 연 화면이다. 시간축은 TB의 축약 시간 설정을 따른다. 개별 실험 조건과 자료 지문은 [화면·보고서 출처](docs/SCREENSHOT_PROVENANCE.md)에서 확인할 수 있다.

- 저장된 성능 기록에는 전송·비교를 포함한 가속기 구간 26.38 µs와 ARM 정수 계산 847 µs의 비교가 있다. [벤치마크 조건과 이력](docs/README_VALIDATION_HISTORY.md)
- 외란에 대한 duty는 64.2%에서 85.8%까지 증가했다. 식별 모델은 gain 71.36 RPM/duty-pu, 시정수 0.620 s, 지연 0.060 s이며 test fit은 40.3%였다. [제어 확장 원본](artifacts/single_board_integration_2026-09-17.md)
- 게인 비교에서 기존 overshoot는 단일 encoder spike를 제외한 분석값이다. Anti-windup의 동작 차이는 포화 조건의 XSim에서 확인했다. 실물 step의 duty는 최대 약 85%였다. Quadrature overflow는 경계 프리셋 뒤 실제 전이로 3번 확인했다. [실험·분석 조건](docs/CONTROL_EXTENSION_EXPERIMENT.md)

</details>

## MATLAB 기준값과 Simulink

![MATLAB에서 저장한 정수 NPU Simulink 모델의 내장 미리보기](docs/images/simulink_npu_verified_thumbnail.png)

샘플 64개 → 정수 FFT Re/Im → 네 대역 특징 → ReLU 활성값 4개 → signed INT8 logits 2개를 단계별로 확인한다. Golden 입력은 **실측 검증 프레임 16개와 산술 경계값 4개**다. 아래 두 그래프는 저장된 MATLAB 기준 배열을 시각화한 결과다. [저장된 Simulink 모델](docs/evidence/2026-09-17_fourier_npu_algorithm.slx) · [MATLAB 기준 배열](docs/evidence/2026-09-17_matlab_reference.mat) · [생성 코드와 출처](docs/SCREENSHOT_PROVENANCE.md#5-matlab-기준-데이터와-그림-생성)

<details>
<summary>FFT 입력·스펙트럼과 INT8 중간값 그래프</summary>

![실측 입력 64개와 저장된 정수 FFT 결과](docs/images/matlab_saved_fft.png)

위 패널은 정상과 주입 이상의 raw 64샘플, 아래 패널은 정수 FFT의 bin 1~31이다. 주파수축은 명목 1 kHz 기준으로 bin 간격이 15.625 Hz이며 크기는 `FFT/64`의 count 단위다. FFT 입력에는 DC를 포함한다.

![실측 프레임 16개의 특징, 은닉값, logits heatmap](docs/images/matlab_saved_npu_tensors.png)

각 행이 같은 실측 프레임이다. 왼쪽부터 특징 4개, 은닉 활성값 4개, 출력 점수 2개이며 logits가 큰 쪽으로 분류한다. 동점은 class 0이다. 대역 bin은 1~6, 7~12, 13~20, 21~31이다. [정수 연산 계약](DESIGN.md) · [MATLAB 코드 읽는 순서](matlab/README.md)

</details>

<details>
<summary>실측 전용 Simulink 재생과 3차원 스펙트럼</summary>

`RUN_MEASURED_STUDY`는 진동 **360개 window**와 모터 telemetry **5개 CSV·19,381 records**를 원래 순서대로 재생한다. 진동 모델은 다음 신호를 기록한다. [실측 재현 가이드](docs/MATLAB_SIMULINK_MEASURED.md) · [모델 생성 코드](matlab/measured/build_measured_models.m)

| 모델 블록 | 확인할 값 |
|---|---|
| `01_Verified_recorded_windows` | 실측 raw 64개, `dt_us`, label, host 시각 |
| `02_FPGA_integer_FFT_features` | FFT Re/Im와 네 대역 특징 |
| `03_Existing_trained_INT8_NPU` | hidden 4개, logits 2개, class |
| `04_Measured_frame_quality` · `05_Recorded_label_comparison` | AC RMS, DC, 샘플 간격과 저장 label 대비 예측 |
| `06_Exact_replay_logs` | MATLAB 기준 배열과 비교할 원본·정수 중간값 |

모터 모델 `measured_motor_telemetry_replay`는 지령·실제 속도·PWM·적분·arm/fault를 기록 단위로 재생한다. 모터 시각은 수집 코드의 명목 `sample/100`초다.

![실측 X축의 프레임별 3차원 스펙트럼](docs/images/measured_python_preview_3d.png)

위 화면은 실측 X축의 **주파수 × 프레임 × 크기**를 그린 Python 검증 미리보기다. MATLAB의 `measured_spectrum_3d.png` 출력은 periodic-Hann PSD [counts²/Hz]를 사용한다. 원시 프레임, 샘플 간격 품질, 혼동행렬, 모터 telemetry 그림도 생성한다. [실측 코드 검증](tools/check_measured_replay.py) · [MATLAB 정수 계산의 1,651프레임 비교 기록](docs/evidence/matlab_modules_2026-12-03/)

</details>

## ILA와 관련 프로젝트

- **PWM 관측 옵션**은 class·연속 이상 횟수·듀티·출력을 포함한 12개 신호, 총 32비트를 100 MHz에서 16,384샘플(163.84 µs) 저장하도록 구성했다. `FOURIER_ILA_PROFILE=pwm`의 Native ILA 블록 디자인과 생성 포트를 Vivado에서 검증했다. [트리거와 빌드 설정](docs/ILA_PWM_EXPERIMENTS.md) · [BD·포트 검증 기록](docs/evidence/ila_pwm_2026-12-03/)
- **모터 제어 기준선**은 엔코더 속도 추정·고정소수점 PI·UART 계측과 보드의 계단 응답을 다룬다. [Project07_MotorControl](https://github.com/dlgus0630/Project07_MotorControl#readme)
- **독립 ILA 시연**은 저장한 실측 프레임으로 NPU와 PWM 동작을 재생한다. 배치배선한 bit/LTX 쌍과 실행 가이드를 제공한다. [시연 프로젝트](https://github.com/dlgus0630/Project07_MotorControl/tree/main/artifacts/ila_demo)

## 재현 방법

<details>
<summary>VHDL 회귀, MATLAB 검증, Vivado/Vitis 실행</summary>

저장소 루트에서 실행한다.

```bash
python3 -m pip install -r requirements.txt
python3 tools/run_vhdl_validation.py
python3 tools/check_vhdl_preservation.py
```

MATLAB에서 `RUN_MATLAB_CHECKS`를 실행해 현재 소스의 정수 기준 모델과 Simulink 결과를 확인한다. 공식 sim/build는 이 실행의 소스 지문을 확인한다. Vivado 2024.2와 Zybo Z7-20 board files가 필요하다.

```bash
python3 tools/offline_check.py
python3 tools/run.py sim
python3 tools/run.py build
```

[Zynq 연결·Vitis·UART 명령](docs/VITIS_2024_2.md) · [핀과 배선](docs/HARDWARE.md) · [VHDL 모듈과 프로세스](fourier/vhdl/README.md)

</details>

<details>
<summary>MATLAB Online 패키지와 그림 내보내기</summary>

| 다운로드 | 실행 범위 |
|---|---|
| [정수 Golden ZIP](artifacts/matlab_input_v4.zip) | `RUN_MATLAB_CHECKS` |
| [실측 전용 ZIP](artifacts/matlab_measured_input_v6.zip) | `RUN_VIBRATION_FRAME` 또는 `RUN_MEASURED_STUDY` |
| [6자유도 연구 ZIP](artifacts/matlab_research_input_v4.zip) | `RUN_RESEARCH_STUDY('ripple')`, 가정한 질량·강성·감쇠 기반 [모델·입력 설명](docs/MATLAB_SIMULINK_RESEARCH.md) |

전체 저장소에서 MATLAB 그림과 Simulink 계층도를 내보내는 순서는 다음과 같다.

```matlab
RUN_MATLAB_CHECKS
RUN_MEASURED_STUDY
EXPORT_README_FIGURES
```

내보내기는 실측 replay 비교 결과를 확인한 뒤 `docs/images/matlab_exports/`에 저장하도록 구성했다. 내보내기 코드는 정적 구문 검사로 검증했으며, 창별 정수 재생의 비교 근거는 실측 가이드에 있다. [내보내기 코드](EXPORT_README_FIGURES.m) · [MATLAB 함수별 역할](matlab/MODULE_INDEX.md)

</details>

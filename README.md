<div align="center">

# 📈 Zybo Z7 NPU 가속기 : 진동 분류 기반 모터 제어 시스템

### FPGA FFT and INT8 NPU for Vibration-Based Motor Control on Zynq-7000

<br>

<img src="https://img.shields.io/badge/SoC-Zybo_Z7--20-2C3E50?style=for-the-badge&labelColor=4A5568" alt="Zybo Z7-20" />
<img src="https://img.shields.io/badge/Device-Zynq--7000_XC7Z020-34495E?style=for-the-badge&labelColor=4A5568" alt="XC7Z020" />
<img src="https://img.shields.io/badge/Language-VHDL-3D5A80?style=for-the-badge&labelColor=4A5568" alt="VHDL" />
<img src="https://img.shields.io/badge/Tool-Vivado_2024.2-46627F?style=for-the-badge&labelColor=4A5568" alt="Vivado 2024.2" />

<br>

<img src="https://img.shields.io/badge/Bus-AXI4--Lite-7DA0C4?style=flat-square&labelColor=5A6C7D" alt="AXI4-Lite" />
<img src="https://img.shields.io/badge/Input-MPU--6500-7DA0C4?style=flat-square&labelColor=5A6C7D" alt="MPU-6500" />
<img src="https://img.shields.io/badge/Accelerator-FFT64_%2B_INT8_NPU-7DA0C4?style=flat-square&labelColor=5A6C7D" alt="64점 FFT와 INT8 NPU" />
<img src="https://img.shields.io/badge/Control-PI_%2B_20_kHz_PWM-7DA0C4?style=flat-square&labelColor=5A6C7D" alt="PI와 20 kHz PWM" />

<br><br>

<img src="./docs/images/npu_hardware_main.png" alt="Zybo Z7-20, 모터 드라이버, 엔코더 모터와 오실로스코프 구성" width="820" />

</div>

<br>

모터 하우징의 진동을 읽어 정상 운전과 주입한 32 Hz 토크 리플을 분류합니다. 이상이 이어지면 FPGA가 경고를 보내고, PWM 듀티를 제한한 뒤 모터 출력을 차단합니다.

ARM Cortex-A9는 센서 수집과 UART 로그를 담당합니다. 100 MHz PL에는 64점 FFT·INT8 NPU, 엔코더 기반 PI·PWM, ARM 정지를 감시하는 watchdog을 VHDL로 구현했습니다.

언어 이력 : Verilog로 만들어 Zybo에서 보드 검증(2026-09) → 안전 분야 FPGA에서 많이 쓰는 VHDL 설계 경험을 쌓으려고 같은 설계를 VHDL로 다시 구현하고, 클럭 단위 동등성 시험으로 동작이 같음을 확인(2026-11) → 반도체 RTL 설계 관행에 맞춰 SystemVerilog로 통일하는 중이며, Verilog 참조와 클럭 단위 동등성으로 다시 확인할 예정입니다. 보드 수치는 2026-09 Verilog 구현의 Zybo 결과이며, VHDL은 아직 Zybo 전체 시스템에서 실행하지 않았습니다.

| 확인 항목 | 결과 | 출처 | 근거 |
|---|---|---|---|
| ARM 대비 가속 | 64점 FFT·특징 추출·INT8 추론 3.391 ms → 0.108 ms (31.5배, ARM D-cache OFF). PL 경로는 PS의 입력 쓰기·완료 폴링·결과 읽기와 비교 포함 | Zybo 보드, Verilog 참조 (2026-09) | [CPU와 PL 처리 시간](#cpu와-pl-처리-시간) |
| RTL 기능·프로토콜 | XSim 13개 시험 통과. 기준 벡터, AXI backpressure, BRAM 전송, reset·fault 검사 | XSim, VHDL (2026-11) | [검증 흐름](#14-검증-및-성능-분석) |
| NPU 처리 지연 | 고정소수점 NPU 18클럭 (180 ns), Golden 20개 입력의 정수 중간값 일치 | XSim, VHDL (2026-11) | [NPU 처리 파형](#npu-처리-파형) |
| SoC 통합 디버깅 | AXI로 watchdog 카운터를 읽고 ARM 정지 시 trip 조건을 보드에서 확인 | Zybo 보드, Verilog 참조 (2026-09) | [watchdog 디버깅](#watchdog-디버깅) |
| 보드 계측 | 저장 입력 100/100 CPU–PL 결과 일치. 이상 판정에 따른 50% → 25% → LOW를 JD1에서 확인 | Zybo 보드, Verilog 참조 (2026-09) | [실물 측정 결과](#14-3-실물-계측) |

<br>

## 0. 목차

1. [동작 시나리오](#1-동작-시나리오)
2. [핵심 기술 요약](#2-핵심-기술-요약)
3. [프로젝트 개요](#3-프로젝트-개요)
4. [주요 기능](#4-주요-기능)
5. [시스템 구성](#5-시스템-구성)
6. [아키텍처](#6-아키텍처)
7. [FFT와 INT8 NPU 데이터 형식](#7-fft와-int8-npu-데이터-형식)
8. [AXI4-Lite 인터페이스](#8-axi4-lite-인터페이스)
9. [모터·안전 제어](#9-모터안전-제어)
10. [처리 순서와 상태 전이](#10-처리-순서와-상태-전이)
11. [실행 구조와 소스 구성](#11-실행-구조와-소스-구성)
12. [핵심 설계 포인트](#12-핵심-설계-포인트)
13. [Troubleshooting](#13-troubleshooting)
14. [검증 및 성능 분석](#14-검증-및-성능-분석)
15. [빌드와 소프트웨어 연동](#15-빌드와-소프트웨어-연동)

<br>

## 1. 동작 시나리오

| 단계 | 입력과 처리 | 출력 |
|---|---|---|
| 센서 수집 | ARM이 SPI를 통해 MPU-6500 X축을 읽습니다 | signed INT16 × 64 |
| 가속기 실행 | PS가 BRAM에 프레임을 쓰고 AXI `START`를 보냅니다 | FFT·네 대역 특징·INT8 추론 |
| 결과 전달 | PL이 결과 11워드를 쓰고 `DONE`을 올립니다 | feature·hidden·logits·class |
| 출력 보호 | `class_valid`마다 연속 이상 횟수를 갱신 | 1회 경고, 2회 최대 25%, 3회 정지 래치 |
| 재가동 | SW0 OFF → ON으로 정지 해제 후 재arm | PWM 구동 허용 |

<br>

## 2. 핵심 기술 요약

| 분류 | 핵심 기술 |
|---|---|
| SoC 연결 | Cortex-A9, AXI4-Lite 레지스터, 듀얼 포트 BRAM, IRQ |
| 정수 연산 | 64-point radix-2 FFT, Q1.15 twiddle, 2-PE INT8 MLP |
| 실시간 제어 | 하이브리드 엔코더 추정, 100 Hz PI·anti-windup, 20 kHz PWM |
| 검증 | MATLAB·C 정수 모델, XSim 자동 판정, Vivado 보고서와 보드 계측 |

<br>

## 3. 프로젝트 개요

| 항목 | 내용 |
|---|---|
| 프로젝트 | Project07_VibrationNPU |
| 보드·소자 | Digilent Zybo Z7-20 / XC7Z020-1CLG400C |
| 입력과 시험 조건 | MPU-6500 X축, 정상·주입 토크 리플 각 3 run, 총 360 windows |
| 모터 계통 | L298N, Hall 엔코더 DC 모터 |
| 개발 도구 | Vivado/XSim 2024.2, Vitis, MATLAB/Simulink, Python |

<br>

## 4. 주요 기능

- 정수 추론은 FFT, feature, hidden, logits를 단계별로 비교할 수 있습니다.
- 연속 진동 감시는 새 센서 프레임마다 PL로 분류합니다. 센서 또는 PL 응답이 끊기면 heartbeat를 중단해 구동 중인 모터를 PL watchdog으로 차단합니다.
- 폐루프 제어는 PL에서 속도를 추정하고 PI·PWM을 실행합니다. AXI로 PI 게인과 open-loop 설정을 변경하고 상태를 읽을 수 있습니다.
- 안전 회로는 연속 이상과 500 ms heartbeat 단절을 각각 확인하고 출력 차단을 래치합니다.
- 실측 재생은 저장된 진동 프레임과 모터 telemetry를 MATLAB·Simulink에서 재현합니다.

<br>

## 5. 시스템 구성

[![VHDL 모듈과 신호의 전체 구조. AXI·BRAM, 센서 SPI, 모터 제어·보호 경로](docs/architecture/01_system_signals.png)](docs/architecture/01_system_signals.svg)

실제 BD와 VHDL 포트에 맞춰 AXI·BRAM 버스, 보드 입출력, 모듈 간 신호, 클럭·리셋을 표시했습니다. 가속기와 모터 사이에서 같은 방향으로 전달되는 제어·계측 신호는 한 경로로 묶었습니다. 이미지를 열면 신호명과 비트 폭을 확대할 수 있습니다. [전체 신호표](docs/architecture/README.md) · [모터 상세도](docs/architecture/02_motor_signals.svg) · [FFT/NPU 상세도](docs/architecture/03_fft_npu_signals.svg)

<br>

## 6. 아키텍처

### 6-1. Zynq PS/PL Block Design

[![Vivado에서 가속기와 모터 제어를 한 계층으로 묶어 배선을 재배치한 Zynq 시스템](docs/images/vivado_vhdl_bd_top.png)](docs/images/vivado_vhdl_bd_top.svg)

출처 : Vivado 블록 디자인, VHDL (2026-12-04)

현재 VHDL 프로젝트의 Vivado BD 복사본에서 `accelerator`와 `motor`를 `vibration_and_motor` 계층에 묶었습니다. 분류·운전 명령·telemetry 연결 27개가 계층 안에 들어가면서 상위 신호 net이 47개에서 20개로 줄었습니다. 굵은 파란색 경로를 따라가면 PS → SmartConnect → AXI 제어 레지스터와 BRAM Port A를, 가속기의 `M_BRAM`에서 BRAM Port B를 확인할 수 있습니다. [상위 BD 확대 SVG](docs/images/vivado_vhdl_bd_top.svg) · [가속기·모터 내부 핀 SVG](docs/images/vivado_vhdl_bd_internal.svg) · [원본 대비 연결·주소 검증](docs/evidence/vivado_layout_2026-12-04/)

#### 기존 전체 Vivado 화면

![기존 참조 구현의 전체 시스템 블록 디자인 화면](docs/images/vivado_block_design.png)

출처 : Vivado 블록 디자인, Verilog 참조 (2026-09)

[기존 Vivado 벡터 도면](docs/images/vivado_block_design.svg)

| 경로 | 설계 판단 |
|---|---|
| [SPI FSM](fourier/vhdl/mpu_spi_fsm.vhd) · [ARM 센서 수집](fourier/firmware/sensor_spi.c) | CS를 유지한 채 두 바이트를 읽어 16비트 샘플을 완성합니다. ARM이 수집 순서와 프레임 구성, UART 로그를 담당합니다. |
| [AXI 레지스터](fourier/vhdl/axi_registers_rtl.vhd) · [BRAM 처리 FSM](fourier/vhdl/vibration_core_fsm.vhd) | 주소와 데이터를 독립적으로 받습니다. BUSY 중 START는 거부하고, 입력 읽기부터 결과 11워드 기록까지 완료한 뒤 DONE을 올립니다. |
| [FFT·특징 추출](fourier/vhdl/fft64_features_fsm.vhd) · [INT8 NPU](fourier/vhdl/npu_2pe_fsm.vhd) | radix-2 FFT의 6개 단계마다 1비트 스케일링합니다. 네 대역의 `abs(Re)+abs(Im)` 합을 양자화하고, MAC PE 2개를 재사용해 `4 → 4 ReLU → 2`를 계산합니다. |
| [엔코더 속도](fourier/vhdl/encoder_speed_rtl.vhd) · [PI FSM](fourier/vhdl/pid_controller_fsm.vhd) | 100 Hz 제어 tick에서 PL이 속도 추정과 PI·anti-windup을 처리합니다. C1은 속도 추정, C1/C2는 방향과 직교 위상 오류 진단에 사용합니다. |
| [안전 회로](fourier/vhdl/safety_supervisor_rtl.vhd) · [PWM](fourier/vhdl/pwm_period_rtl.vhd) | 분류 완료 때 연속 이상을 셉니다. 한 번이면 경고, 두 번이면 듀티 최대 25%, 세 번이면 차단을 래치합니다. 구동 중 heartbeat 단절도 독립적으로 감시하며 SW0 OFF → ON으로 정지를 해제하고 재arm합니다. |

### 6-2. MATLAB·Simulink 정수 모델과 실측 재생

![MATLAB에서 저장한 정수 NPU Simulink 모델의 내장 미리보기](docs/images/simulink_npu_verified_thumbnail.png)

출처 : MATLAB·Simulink, 정수 기준 모델 (2026-09-17)

샘플 64개 → 정수 FFT Re/Im → 네 대역 특징 → ReLU 활성값 4개 → signed INT8 logits 2개를 단계별로 확인합니다. Golden 입력은 실측 검증 프레임 16개와 산술 경계값 4개입니다. 아래 두 그래프는 저장된 MATLAB 기준 배열을 시각화한 결과입니다. [저장된 Simulink 모델](docs/evidence/2026-09-17_fourier_npu_algorithm.slx) · [MATLAB 기준 배열](docs/evidence/2026-09-17_matlab_reference.mat) · [생성 코드와 출처](docs/SCREENSHOT_PROVENANCE.md#5-matlab-기준-데이터와-그림-생성)

#### FFT 입력·스펙트럼과 INT8 중간값 그래프

![실측 입력 64개와 저장된 정수 FFT 결과](docs/images/matlab_saved_fft.png)

출처 : MATLAB 기준 배열, 정수 기준 모델 (2026-09-17)

위 패널은 정상과 주입 이상의 raw 64샘플, 아래 패널은 정수 FFT의 bin 1–31입니다. 주파수축은 명목 1 kHz 기준으로 bin 간격이 15.625 Hz이며 크기는 `FFT/64`의 count 단위입니다. FFT 입력에는 DC를 포함합니다.

![실측 프레임 16개의 특징, 은닉값, logits heatmap](docs/images/matlab_saved_npu_tensors.png)

출처 : MATLAB 기준 배열, 정수 기준 모델 (2026-09-17)

각 행이 같은 실측 프레임입니다. 왼쪽부터 특징 4개, 은닉 활성값 4개, 출력 점수 2개이며 logits가 큰 쪽으로 분류합니다. 동점은 class 0입니다. 대역 bin은 1–6, 7–12, 13–20, 21–31입니다. [정수 연산 계약](DESIGN.md) · [MATLAB 코드 읽는 순서](matlab/README.md)

#### 실측 전용 Simulink 재생과 3차원 스펙트럼

`RUN_MEASURED_STUDY`는 진동 360개 window와 모터 telemetry 5개 CSV·19,381 records를 원래 순서대로 재생합니다. 진동 모델은 다음 신호를 기록합니다. [실측 재현 가이드](docs/MATLAB_SIMULINK_MEASURED.md) · [모델 생성 코드](matlab/measured/build_measured_models.m)

| 모델 블록 | 확인할 값 |
|---|---|
| `01_Verified_recorded_windows` | 실측 raw 64개, `dt_us`, label, host 시각 |
| `02_FPGA_integer_FFT_features` | FFT Re/Im와 네 대역 특징 |
| `03_Existing_trained_INT8_NPU` | hidden 4개, logits 2개, class |
| `04_Measured_frame_quality` · `05_Recorded_label_comparison` | AC RMS, DC, 샘플 간격과 저장 label 대비 예측 |
| `06_Exact_replay_logs` | MATLAB 기준 배열과 비교할 원본·정수 중간값 |

모터 모델 `measured_motor_telemetry_replay`는 지령·실제 속도·PWM·적분·arm/fault를 기록 단위로 재생합니다. 모터 시각은 수집 코드의 명목 `sample/100`초입니다.

![실측 X축의 프레임별 3차원 스펙트럼](docs/images/measured_python_preview_3d.png)

출처 : Python 실측 재생 검사, 실측 데이터 (2026-09)

위 화면은 실측 X축의 주파수 × 프레임 × 크기를 그린 Python 검증 미리보기입니다. MATLAB의 `measured_spectrum_3d.png` 출력은 periodic-Hann PSD [counts²/Hz]를 사용합니다. 원시 프레임, 샘플 간격 품질, 혼동행렬, 모터 telemetry 그림도 생성합니다. [실측 코드 검증](tools/check_measured_replay.py) · [MATLAB 정수 계산의 1,651프레임 비교 기록](docs/evidence/matlab_modules_2026-12-03/)

<br>

## 7. FFT와 INT8 NPU 데이터 형식

| 단계 | 정수 형식 | 처리 |
|---|---|---|
| 입력 | signed INT16 × 64 | MPU-6500 X축, ±2 g, 16,384 count/g |
| FFT | signed INT16 Re/Im × 64 | bit-reversed load, 6단 butterfly, 단계별 `/2` |
| 특징 | 0–127 × 4 | 대역별 `abs(Re)+abs(Im)` 합을 5비트 우시프트 후 포화 |
| 은닉층 | INT8 weight, INT32 누산 | MAC, bias, shift, ReLU와 포화 |
| 출력 | signed INT8 logits × 2 | 재양자화 후 더 큰 점수 선택, 동점이면 class 0 |

[정수 연산 계약](DESIGN.md) · [C 기준 모델](fourier/firmware/golden.c) · [MATLAB 단일 프레임 실행](RUN_VIBRATION_FRAME.m)

<br>

## 8. AXI4-Lite 인터페이스

| 주소 | 주요 계약 |
|---|---|
| `0x43C00000` 제어 영역 | `+0x00` START·clear, `+0x04` BUSY·DONE·오류·안전 상태, `+0x08/+0x0C/+0x10` class와 처리 클럭 |
| `0x43C00040`–`0x43C00064` | SPI 명령·응답, heartbeat, 속도·PWM telemetry, watchdog 카운터 |
| `0x43C00068`–`0x43C00080` | open-loop 설정, PI 게인·anti-windup, quadrature 진단 |
| `0x40000000` BRAM | 워드 0–63에 INT16 샘플을, 워드 256–266에 feature·hidden·logits·class를 저장합니다. |

B/R 수신 측이 준비될 때까지 응답을 유지합니다. 아래 쓰기 파형에서 AW는 55 ns, W는 95 ns에 수신됩니다. `BREADY=0`인 동안 `BVALID`는 유지되고 135 ns 수신 에지에서 응답이 완료됩니다. [레지스터 정의](fourier/vhdl/vibration_regs.vhd) · [수치·주소 계약](DESIGN.md)

![AW와 W의 독립 수신 및 B 채널 backpressure를 보여 주는 XSim 파형](docs/images/gui_2026-12-03/axi_handshake.png)

출처 : XSim, VHDL (2026-12-03)

<br>

## 9. 모터·안전 제어

| 조건 | 출력 |
|---|---|
| 정상·arm | 엔코더 속도 오차로 계산한 PI 듀티를 20 kHz PWM에 적용 |
| 첫 이상 판정 | warning, 현재 듀티 유지 |
| 연속 이상 2회 | warning·derate, 듀티 최대 25% |
| 연속 이상 3회 | classifier fault 래치, PWM LOW |
| 구동 중 heartbeat 500 ms 단절 | watchdog fault 래치, PWM LOW |
| SW0 OFF → ON | 래치 해제와 재arm |

래치 전 정상 판정은 연속 이상 횟수를 지웁니다. 래치 뒤에는 정지를 유지합니다. JD1–3은 PWM·IN1·IN2, JD4·JD7은 엔코더 C1·C2, JE1–4는 센서 SPI입니다. [안전 회로의 전이 조건](docs/SAFETY_SUPERVISOR.md) · [핀 맵과 배선](docs/HARDWARE.md)

#### 연속 진동 감시와 입력 중단 처리

`i`로 센서를 초기화한 뒤 `a`를 보내면 64샘플 수집 → PL 분류 → 유효 프레임이 완료될 때마다 heartbeat를 반복합니다. 센서 샘플 사이에 UART 명령과 telemetry를 처리합니다. 모터의 구동 허용과 재arm은 보드 SW0가 담당합니다. [연속 감시 코드](fourier/firmware/app_monitor.c) · [UART 사용법](docs/VITIS_2024_2.md)

| 상황 | 동작 |
|---|---|
| 유효 프레임 완료 | PL 분류 결과를 사용하고 heartbeat를 갱신합니다. 연속 이상은 기존 경고 → 25% 제한 → 정지 경로로 전달됩니다. |
| 센서 통신·샘플 간격 오류, PL 실패 또는 400 ms 동안 유효 프레임 없음 | UART에 원인을 기록하고 heartbeat를 중단합니다. 구동 중 PL은 마지막 heartbeat부터 500 ms가 지나면 PWM을 LOW로 래치합니다. |
| PC에서 센서 원시 데이터 수집 | 보정된 MPU-6500 간격 2,800–5,200 µs를 받아 250 Hz로 기록합니다. 각 수집 run과 학습 데이터셋은 동일한 시간 기준을 사용합니다. |

<br>

## 10. 처리 순서와 상태 전이

```mermaid
flowchart LR
    I[IDLE] -->|START| L["입력 64워드 읽기"]
    L --> F["FFT64 → 4-band features"]
    F --> N["INT8 NPU"]
    N --> S["결과 11워드 기록"]
    S --> D["DONE · class_valid"]
    D --> I
```

`class_valid`는 완료된 프레임의 판정과 함께 전달됩니다. 모터 제어는 이 펄스에서 연속 이상을 갱신하고, heartbeat는 별도 카운터로 감시합니다. [코어·FFT·NPU·PI FSM과 시스템 동작도](docs/state_diagrams/README.md)

<br>

## 11. 실행 구조와 소스 구성

| 위치 | 내용 |
|---|---|
| [fourier/vhdl](fourier/vhdl/) | 연결용 `*_struct.vhd`, 상태기계 `*_fsm.vhd`, 기능 회로 `*_rtl.vhd` |
| [fourier/tb_vhdl](fourier/tb_vhdl/) | 정수·프로토콜·클럭별 비교, VHDL 단독 TB |
| [fourier/firmware](fourier/firmware/) | ARM 앱, 센서·추론·모터·텔레메트리 모듈, C 정수 기준 |
| [matlab](matlab/) · [measurements](measurements/) | 정수 Golden·실측 replay·Simulink, 원본 입력·사진 |
| [vivado](vivado/) · [docs/evidence](docs/evidence/) | BD·회귀·구현 Tcl, 검증 로그·WDB·보고서 |

<br>

## 12. 핵심 설계 포인트

- PS/PL 소유권. PS는 입력 샘플 쓰기를 마친 후 START를 보냅니다. PL이 결과 기록을 끝낸 뒤 PS가 읽습니다. [ARM 실행 코드](fourier/firmware/app_inference.c) · [코어 FSM](fourier/vhdl/vibration_core_fsm.vhd)
- 정수 비교 지점. MATLAB·C·RTL에서 feature, hidden, logits를 같은 기준으로 비교해 차이가 시작되는 단계를 좁힙니다. [MATLAB Golden 검증](RUN_MATLAB_CHECKS.m) · [NPU VHDL 시험](fourier/tb_vhdl/tb_fft_npu_native_vhdl.vhd)
- 입력 데이터의 독립성. 훈련·검증을 acquisition run 단위로 나눠 같은 run의 이웃 window가 섞이지 않게 했습니다. [데이터셋 기록](docs/REAL_DATASET.md)

<br>

## 13. Troubleshooting

### Watchdog 디버깅

| 단계 | 확인한 내용 | 출처 |
|---|---|---|
| 관측 | 500 ms로 설계한 watchdog이 초기 ARM 정지 시험에서 모터 전류·LED 관측 기준 약 1.5 s 뒤에 동작하는 것처럼 보였습니다. | Zybo 보드, Verilog 참조 (2026-09) |
| 계측 경로 추가 | PL의 `watchdog_count`를 AXI 읽기 주소 `0x43C00064`에 연결했습니다. ARM을 halt한 뒤 JTAG로 카운터와 fault 상태를 직접 읽었습니다. | Zybo 보드, Verilog 참조 (2026-09) |
| 재확인 | 두 시험에서 카운터 증가율은 100 MHz 기준 오차 0.06% 이내였습니다. 카운터가 49,999,999에 도달했을 때 watchdog·fault latch가 함께 설정됐습니다. ARM 정지 시점 기준 관측값은 452 ms와 508 ms였습니다. 마지막 heartbeat 시점과 약 50 ms의 폴링 간격이 관측값에 영향을 줍니다. | Zybo 보드, Verilog 참조 (2026-09) |
| 통합 타이밍 | 참조 구현에서 AXI 관측 경로를 추가한 뒤 여유가 작던 PI 적분 가산·포화 경로와 엔코더 곱셈·clamp 경로를 찾아 레지스터로 나눴습니다. 정수 결과를 유지하며 통합 타이밍을 다시 검증했습니다. | Vivado 배치배선, Verilog 참조 (2026-09) |

[원본 카운터 로그와 타이밍 분석](artifacts/single_board_integration_2026-09-16.md) · [현행 VHDL watchdog TB](fourier/tb_vhdl/tb_safety_supervisor.sv)

센서 재고정 전 검출률이 15%로 낮아졌을 때는 CPU–PL 중간값, 샘플 간격, 주파수 대역 에너지를 차례로 비교했습니다. 재고정 후 별도 실시간 시험의 주입 이상은 60/60, 정상은 28/30이었습니다. [센서 위치와 대역 변화 기록](docs/README_VALIDATION_HISTORY.md) · [실시간 분류 기록](artifacts/hardware_validation_2026-09-14.md)

출처 : Zybo 보드, Verilog 참조 (2026-09)

<br>

## 14. 검증 및 성능 분석

### 14-1. Self-checking RTL Simulation

MATLAB·C 정수 기준값 → XSim 자동 판정 → Vivado 단위 합성·BD 검증 → 저장된 보드 계측과 대조

| XSim 시험 | 자동 판정 조건 |
|---|---|
| [FFT·NPU](fourier/tb_vhdl/tb_fft_npu_vhdl.sv) · [VHDL 단독 TB](fourier/tb_vhdl/tb_fft_npu_native_vhdl.vhd) | 기준 프레임 20개의 특징·은닉값·logits·class, NPU 18클럭 |
| [MAC 전수 시험](fourier/tb_vhdl/tb_mac.sv) · [MAC 단독 TB](fourier/tb_vhdl/tb_mac_pe_vhdl.vhd) | signed INT8 곱 65,536조합, bias·hold·wrap과 reset·clear 우선순위 |
| [가속기 코어](fourier/tb_vhdl/tb_core.sv) · [코어 동등성](fourier/tb_vhdl/tb_core_equivalence.sv) | BRAM 소유권, 결과 11워드, busy 유지와 reset abort, 클럭별 출력 비교 |
| [AXI](fourier/tb_vhdl/tb_axi.sv) · [SPI](fourier/tb_vhdl/tb_spi.sv) | AW/W 순서, backpressure, byte strobe, BUSY 중 START 거부, 두 바이트 원자적 수신 |
| [모터 동등성](fourier/tb_vhdl/tb_motor_equivalence.sv) · [PI 동등성](fourier/tb_vhdl/tb_pid_equivalence.sv) | 모터 출력·telemetry의 클럭별 비교, PI 입력 2,000회 |
| [Reset](fourier/tb_vhdl/tb_reset_sync_vhdl.vhd) · [Fault latch](fourier/tb_vhdl/tb_fault_latch.sv) · [Safety](fourier/tb_vhdl/tb_safety_supervisor.sv) | 비동기 reset 인가와 동기 해제, warning·derate·classifier/watchdog 차단 |

회귀 13개는 모두 통과했습니다. C 정수 모델은 실측 360개를 포함한 10,651개 입력으로 비교했고, ARM 앱 시험은 명령 20개 시나리오와 Cortex-A9 빌드를 포함합니다. [XSim 로그·코드 지문](docs/evidence/readability_complete_2026-11-15/) · [C 기준 모델](docs/evidence/readability_complete_2026-11-15/golden_equivalence.json) · [펌웨어 검증](docs/evidence/readability_complete_2026-11-15/firmware_equivalence.json)

출처 : XSim, VHDL (2026-11) · C 기준 모델 비교와 가상 BSP 시험, C 펌웨어 (2026-11-15)

연속 감시의 가상 BSP 시험 8개에서 반복 추론, 센서 입력 중단, 샘플 간격 오류, PL 응답 지연, 유효 프레임 만료를 확인했습니다. 센서 입력을 중단했을 때 새 추론과 heartbeat가 발생하지 않았습니다. PC 수집 시험에서는 3,993 µs 입력이 250 Hz run에 기록되고 서로 다른 간격의 프레임은 거부됐습니다. XSim에서는 heartbeat 단절 후 PL의 watchdog 정지와 재arm을 검증했습니다. [펌웨어 시험](tools/check_firmware_equivalence.py) · [PC 수집 시험](tools/test_capture_dataset.py) · [모터 안전 TB](fourier/tb_vhdl/tb_motor_equivalence.sv)

출처 : 가상 BSP 시험, C 펌웨어 (2026-12-07) · PC 수집 시험, Python 수집 코드 (2026-12-07) · XSim, VHDL (2026-12-07) · [실행 기록](docs/evidence/host_tests_2026-12-07/README.md)

#### NPU 처리 파형

![XSim에서 npu_busy부터 npu_done까지 18클럭과 정수 분류 결과를 확인한 파형](docs/images/gui_2026-12-03/npu_18cycles.png)

출처 : XSim, VHDL (2026-12-03)

`npu_busy`가 올라간 8,065 ns부터 `npu_done`이 올라간 8,245 ns까지 180 ns입니다. 100 MHz에서 18클럭이며, `cycles=18`과 함께 은닉 활성값·logits·class를 확인합니다. [NPU·AXI·SPI 파형 읽는 법](docs/PORTFOLIO_WAVEFORMS.md) · [WDB와 시뮬레이션 로그](docs/evidence/gui_2026-12-03/)

#### 실측 프레임 한 건의 처리와 검증

`fault_ripple_03`의 첫 프레임(검증 벡터 `case 1`)으로 PS 입력부터 PL 판정까지 따라갑니다. [실측 원본](measurements/final_50pct/fault_ripple_03.csv) · [검증 입력 목록](data/cases.csv)

| 단계 | 데이터와 판정 기준 | 출처 |
|---|---|---|
| 입력 준비 | PS가 BRAM 워드 `0–63`에 MPU-6500 X축 샘플 64개를 씁니다. 첫 세 값은 `16508, 16572, 16508`입니다. | XSim, VHDL (2026-11) |
| 시작과 처리 | PS가 AXI `START`를 보냅니다. PL은 `BUSY`를 유지하면서 FFT·특징 추출·INT8 분류를 실행합니다. AXI 시험은 처리 중 재요청이 거부되는지 확인합니다. | XSim, VHDL (2026-11) |
| 결과 기록 | BRAM 워드 `256–259`에 특징 `[3, 1, 3, 4]`, `260–263`에 은닉값 `[0, 0, 0, 0]`, `264–265`에 signed logits `[-61, 60]`, `266`에 class `1`(주입 이상)을 기록합니다. | XSim, VHDL (2026-11) |
| 완료와 비교 | 마지막 워드를 기록한 뒤 `DONE`과 `class_valid`가 올라갑니다. 코어 시험은 결과 11워드의 정수값과 입력 보존을 확인합니다. 보드 재생 로그에서도 같은 정수값과 `match=1`을 확인했습니다. | XSim, VHDL (2026-11) · Zybo 보드, Verilog 참조 (2026-09) |

저장 프레임 재생의 100/100은 CPU 기준 모델과 PL이 같은 결과를 냈음을 뜻합니다. 118/120 (98.33%)은 별도 검증 데이터에서 예측 class가 기록 라벨과 일치한 횟수입니다. [코어 시험](fourier/tb_vhdl/tb_core.sv) · [AXI 시험](fourier/tb_vhdl/tb_axi.sv) · [보드 재생 로그](measurements/hw_validation_2026-09-14/hw_replay_real_model_b100.csv) · [데이터셋 평가](docs/REAL_DATASET.md)

출처 : Zybo 보드, Verilog 참조 (2026-09) · PC 평가, INT8 모델 (2026-09)

### 14-2. Timing·자원·성능 분석

#### CPU와 PL 처리 시간

ARM Cortex-A9에서 C로 실행하던 64점 고정소수점 FFT → 4대역 특징 추출 → INT8 MLP 분류를 PL로 옮겼습니다. Zybo 보드에서 저장 프레임을 번갈아 100회 재생해 C 기준과 PL의 처리 시간을 비교했습니다. ARM D-cache는 OFF, PL은 100 MHz 설정입니다. [벤치마크 기록과 측정 경계](docs/PERFORMANCE.md)

![저장된 100회 재측정 평균. ARM D-cache OFF에서 ARM C 기준 3.391ms, 전송·비교 포함 PL 경로 0.108ms, 31.5배](docs/images/cpu_pl_latency_benchmark.png)

출처 : Zybo 보드, Verilog 참조 (2026-09)

| 측정 구간 | 프레임당 지연 | 포함 작업 | 출처 |
|---|---:|---|---|
| ARM C 기준 | 3,391.43 µs | heartbeat 쓰기와 정수 FFT·특징·MLP 계산 | Zybo 보드, Verilog 참조 (2026-09) |
| PL 사용 경로 | 107.56 µs | BRAM 64개 입력 쓰기, START·완료 폴링, PL 처리, 결과 읽기·C 기준값 비교 | Zybo 보드, Verilog 참조 (2026-09) |
| PL 하드웨어 내부 | 8.33 µs (833클럭) | BRAM 입력 읽기, FFT·특징·NPU 계산, 결과 11워드 저장 | Zybo 보드, Verilog 참조 (2026-09) |
| NPU 연산 구간 | 0.18 µs (18클럭) | INT8 MLP의 MAC, ReLU·재양자화, logits와 class 결정 | Zybo 보드, Verilog 참조 (2026-09) |

가속 배율은 ARM D-cache OFF 조건에서 3,391.43 ÷ 107.56 = 31.5배로 계산했습니다. 이 비교는 저장된 한 프레임을 처리하는 구간을 기준으로 하며, 센서 수집 시간과 UART 출력 시간은 별도입니다. [펌웨어 측정 시작·종료 위치](fourier/firmware/app_inference.c) · [보드 재측정 기록](HANDOFF.md#다음-작업-순서--zybo-단일보드-완전-통합-2026-09-15-결정)

PL 사용 경로와 코어 내부의 시간 차이는 99.23 µs로, PL 사용 경로의 약 92%입니다. 이 값은 데이터 이동만이 아니라 PS 쪽 처리 전체(BRAM 입력 64회 쓰기, START·완료 폴링, 결과 11워드 읽기, C 기준값 비교)에 걸린 시간입니다. 완료 폴링은 반복할 때마다 `platform_ticks()`와 `platform_microseconds()`를 호출해 시간 초과를 확인하며(측정 당시 펌웨어도 같은 구조), 99.23 µs를 구간별로 나눈 측정은 아직 없습니다.

#### Vivado 자원 사용률

| Vivado 결과 | LUT | FF | DSP | BRAM 타일 | 타이밍 | 출처 |
|---|---:|---:|---:|---:|---|---|
| [VHDL 가속기 단위 합성](docs/evidence/gui_2026-12-03/accelerator_utilization.rpt) | 7,298 (13.72%) | 2,893 (2.72%) | 4 | 0 | 단위 합성 자원 | Vivado 단위 합성, VHDL (2026-12-03) |
| [VHDL 모터 제어 단위 합성](docs/evidence/gui_2026-12-03/motor_utilization.rpt) | 790 (1.48%) | 813 (0.76%) | 4 | 0 | 단위 합성 자원 | Vivado 단위 합성, VHDL (2026-12-03) |
| [2026-09-17 전체 참조 구현](docs/evidence/2026-09-17_timing.rpt) | 12,201 (22.93%) | 8,187 (7.69%) | 8 | 1 | WNS +0.091 ns / WHS +0.020 ns | Vivado 배치배선, Verilog 참조 (2026-09) |

위 두 단위 합성은 2026-12-03 XC7Z020 대상 VHDL out-of-context 결과입니다. 전체 시스템 수치는 PS·AXI 연결과 공용 BRAM을 포함한 2026-09-17 Verilog 참조 구현의 배치배선 기록입니다. 전체 참조 구현의 100 MHz 제약에서 TNS·THS는 0.000 ns이며 DRC는 오류 0건, 경고 23건입니다. [전체 자원](docs/evidence/2026-09-17_utilization.rpt) · [DRC](docs/evidence/2026-09-17_drc.rpt) · [제약 예외](docs/evidence/2026-09-17_check_timing.rpt)

#### Vivado 타이밍과 VHDL 단위 합성 화면

![전체 참조 구현의 Vivado Timing Summary](docs/images/vivado_timing_summary.png)

출처 : Vivado 배치배선, Verilog 참조 (2026-09)

| 가속기 Vivado Utilization | 모터 제어 Vivado Utilization |
|---|---|
| ![가속기 단위 합성 화면](docs/images/gui_2026-12-03/accelerator_utilization.png) | ![모터 단위 합성 화면](docs/images/gui_2026-12-03/motor_utilization.png) |

출처 : Vivado 단위 합성, VHDL (2026-12-03)

### 14-3. 실물 계측

#### JD1 PWM과 VHDL 파형

2026-09-15 보드 시험에서 저장된 이상 프레임을 PL에 세 번 입력하고 오실로스코프로 JD1을 측정했습니다.

| 정상 50% | 제한 25% | 래치 정지 LOW |
|---|---|---|
| ![JD1 50% 듀티 실측](measurements/scope_captures_2026-09-15/jd1_pwm_baseline_50pct.jpg) | ![JD1 25% 듀티 실측](measurements/scope_captures_2026-09-15/jd1_pwm_derated_25pct.jpg) | ![JD1 정적 LOW 실측](measurements/scope_captures_2026-09-15/jd1_pwm_latched_0pct.jpg) |

출처 : Zybo 보드, Verilog 참조 (2026-09)

![현재 VHDL에서 PWM 50%, 경고, 25%, 래치 LOW, 재arm을 확인한 XSim 파형](docs/images/gui_2026-12-03/pwm_overview.png)

출처 : XSim, VHDL (2026-12-03)

현재 VHDL의 PWM 시험도 100 MHz / 5,000클럭 주기(20 kHz, 50 µs)에서 실행했습니다. 첫 이상 판정은 경고를 올리고 HIGH 2,500클럭(25 µs)을 유지합니다. 두 번째 판정은 HIGH 1,250클럭(12.5 µs)으로 줄이며, 세 번째 판정은 `fault=1`과 함께 연속 15,000클럭의 LOW를 확인했습니다. 보드의 정지 사진에서는 평탄한 LOW 파형으로 차단을 확인합니다. [오실로스코프 시험 원본](artifacts/safety_supervisor_hardware_2026-09-15.md) · [조건별 사진·파형 비교](docs/PWM_SCOPE_COMPARISON.md) · [자동 판정 TB](fourier/tb_vhdl/tb_pwm_scope_vhdl.vhd)

#### 분류와 제어 계측

| 시험 범위 | 관측 결과 | 출처 |
|---|---|---|
| 기록 데이터 평가 | 정상·주입 이상 각 3 run, 총 360 windows. 각 조건의 run 1·2로 학습하고 run 3으로 검증해 FP32 119/120, INT8 118/120 (98.33%). INT8은 정상 58/60, 주입 이상 60/60. | PC 평가, INT8 모델 (2026-09) |
| 저장 데이터 보드 재생 | CPU–PL 결과 100/100 일치. BRAM 입력·결과 기록을 포함한 PL 구간 833클럭(8.33 µs), NPU 18클럭(100 MHz). | Zybo 보드, Verilog 참조 (2026-09) |
| 속도 추종·정지 | 지령 2048, 측정 2040–2045로 오차 0.4% 이내. classifier 정지 때 전류 0.13 A → 0.01 A, 명시적 재arm 후 0.13 A. | Zybo 보드, Verilog 참조 (2026-09) |
| 외란·PI 게인 비교 | 12→9→12 V 외란 2회에서 속도 최대 −14.6%, 약 1.5–2 s 회복. PI 비교에서는 overshoot 11.10% → 3.68%, 후보 게인의 상승 응답은 느려졌습니다. | Zybo 보드, Verilog 참조 (2026-09) |

[데이터 분리·정확도](docs/REAL_DATASET.md) · [저장 데이터 벤치마크](docs/PERFORMANCE.md) · [보드 통합 계측](artifacts/single_board_integration_2026-09-16.md) · [PI·quadrature 추가 계측](artifacts/single_board_integration_2026-09-17.md) · [실측 CSV](artifacts/experiments/)

#### 이전 통합 파형과 제어 실험 세부 조건

![참조 RTL의 XSim 모터 안전 통합 파형](docs/images/xsim_motor_safety.png)

출처 : XSim, Verilog 참조 (2026-09)

2026-09-17 참조 RTL의 저장된 XSim WDB를 연 화면입니다. 시간축은 TB의 축약 시간 설정을 따릅니다. 개별 실험 조건과 자료 지문은 [화면·보고서 출처](docs/SCREENSHOT_PROVENANCE.md)에서 확인할 수 있습니다.

아래 제어 실험의 출처 : Zybo 보드, Verilog 참조 (2026-09)

- 외란에 대한 duty는 64.2%에서 85.8%까지 증가했습니다. 식별 모델은 gain 71.36 RPM/duty-pu, 시정수 0.620 s, 지연 0.060 s이며 test fit은 40.3%였습니다. [제어 확장 원본](artifacts/single_board_integration_2026-09-17.md)
- 게인 비교에서 기존 overshoot는 단일 encoder spike를 제외한 분석값입니다. Anti-windup의 동작 차이는 포화 조건의 XSim에서 확인했습니다. 실물 step의 duty는 최대 약 85%였습니다. Quadrature overflow는 경계 프리셋 뒤 실제 전이로 3번 확인했습니다. [실험·분석 조건](docs/CONTROL_EXTENSION_EXPERIMENT.md)

### 14-4. ILA와 관련 프로젝트

- PWM 관측 옵션은 class·연속 이상 횟수·듀티·출력을 포함한 12개 신호, 총 32비트를 100 MHz에서 16,384샘플(163.84 µs) 저장하도록 구성했습니다. `FOURIER_ILA_PROFILE=pwm`의 Native ILA 블록 디자인과 생성 포트를 Vivado에서 검증했습니다. 이 구성의 합성·배치배선과 보드 캡처는 아직 실행하지 않았습니다. [트리거와 빌드 설정](docs/ILA_PWM_EXPERIMENTS.md) · [BD·포트 검증 기록](docs/evidence/ila_pwm_2026-12-03/)
- 모터 제어 기준선은 엔코더 속도 추정·고정소수점 PI·UART 계측과 보드의 계단 응답을 다룹니다. [Project07_MotorControl](https://github.com/dlgus0630/Project07_MotorControl#readme)

#### 실측 프레임 재생 ILA 시연

독립 시연 회로에서 저장된 실측 진동 프레임을 재생해 정상 50% → 경고 50% → 제한 25% → 정지 LOW를 ILA로 확인했습니다. 아래 파형은 두 번째 연속 이상으로 `derated=1`이 되고 PWM의 HIGH가 12.5 µs로 줄어든 구간입니다. [10초 시연 영상](https://github.com/dlgus0630/Project07_MotorControl/blob/main/artifacts/ila_demo/captures/2026-12-05/ila_demo_50_25_low.webm) · [시연 README와 ILA 원본](https://github.com/dlgus0630/Project07_MotorControl/blob/main/artifacts/ila_demo/README.md#실제-ila-시연-영상)

[![독립 ILA 시연에서 연속 이상 2회의 PWM 25% 제한을 확인한 Vivado 파형](https://raw.githubusercontent.com/dlgus0630/Project07_MotorControl/main/artifacts/ila_demo/captures/2026-12-05/vivado_derated_25pct.png)](https://github.com/dlgus0630/Project07_MotorControl/blob/main/artifacts/ila_demo/captures/2026-12-05/vivado_derated_25pct.png)

출처 : Basys 3 ILA, VHDL (2026-12-05)

<br>

## 15. 빌드와 소프트웨어 연동

### VHDL 회귀, MATLAB 검증, Vivado/Vitis 실행

저장소 루트에서 실행합니다.

```bash
python3 -m pip install -r requirements.txt
python3 tools/run_vhdl_validation.py
python3 tools/check_vhdl_preservation.py
python3 tools/test_capture_dataset.py
python3 tools/check_firmware_equivalence.py
```

MATLAB에서 `RUN_MATLAB_CHECKS`를 실행해 현재 소스의 정수 기준 모델과 Simulink 결과를 확인합니다. 공식 sim/build는 이 실행의 소스 지문을 확인합니다. Vivado 2024.2와 Zybo Z7-20 board files가 필요합니다.

```bash
python3 tools/offline_check.py
python3 tools/run.py sim
python3 tools/run.py build
```

[Zynq 연결·Vitis·UART 명령](docs/VITIS_2024_2.md) · [핀과 배선](docs/HARDWARE.md) · [VHDL 모듈과 프로세스](fourier/vhdl/README.md)

### MATLAB Online 패키지와 그림 내보내기

| 다운로드 | 실행 범위 |
|---|---|
| [정수 Golden ZIP](artifacts/matlab_input_v6.zip) | `RUN_MATLAB_CHECKS` |
| [실측 전용 ZIP](artifacts/matlab_measured_input_v6.zip) | `RUN_VIBRATION_FRAME` 또는 `RUN_MEASURED_STUDY` |
| [6자유도 연구 ZIP](artifacts/matlab_research_input_v5.zip) | `RUN_RESEARCH_STUDY('ripple')`, 가정한 질량·강성·감쇠 기반 [모델·입력 설명](docs/MATLAB_SIMULINK_RESEARCH.md) |

전체 저장소에서 MATLAB 그림과 Simulink 계층도를 내보내는 순서는 다음과 같습니다.

```matlab
RUN_MATLAB_CHECKS
RUN_MEASURED_STUDY
EXPORT_README_FIGURES
```

내보내기는 실측 replay 비교 결과를 확인한 뒤 `docs/images/matlab_exports/`에 저장하도록 구성했습니다. 내보내기 코드는 정적 구문 검사로 검증했으며, 창별 정수 재생의 비교 근거는 실측 가이드에 있습니다. [내보내기 코드](EXPORT_README_FIGURES.m) · [MATLAB 함수별 역할](matlab/MODULE_INDEX.md)

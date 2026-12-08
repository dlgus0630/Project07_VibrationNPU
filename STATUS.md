# 현재 상태

- 기준일 : 2026-12-07
- 기준 커밋 : `4a7254f`
- 언어 상태 : Verilog 참조 = Zybo 보드 검증(2026-09) / VHDL = 현재 설계(`fourier/vhdl`) / SystemVerilog = 이전 예정([원칙 9번](docs/PROJECT_RULES.md))
- Verilog 참조 위치 : `reference/verilog_2026-09/rtl/`(TB는 `reference/verilog_2026-09/tb/`). 2026-12-07 `fourier/rtl/*.v`, `common/reset_sync.v`, `fourier/tb/*.v`에서 내용 변경 없이 옮겼다. 옮긴 뒤 XSim 회귀 22개(Verilog 참조 단독 9개, Verilog↔VHDL 13개)가 이전 기록과 같은 결과로 통과했다([기록](docs/evidence/reference_move_2026-12-07/README.md)).

## 마일스톤

| 단계 | 내용 | 상태 |
|---|---|---|
| M0 | SystemVerilog 통일, 기존 결과 재검증, 계측·검증 기반 | 진행 중(SystemVerilog 이전 : reset_sync, mac_pe, npu_2pe, fft64_features, vibration_core, mpu_reg_spi, axi_vibration_top, encoder_quadrature, unsigned_divider, encoder_speed_hybrid 완료) |
| M1 | NPU 확장 | 시작 전 |
| M2 | RISC-V CPU(별도 지시서) | 시작 전 |
| M3 | 스트리밍 FFT | 시작 전 |
| M4 | SoC 통합·보드 확인 | 시작 전 |
| M5 | 측정된 병목에 따른 선택 고도화 | 시작 전 |

## 폴더 구조 (2026-12-07 사용자 결정)

상태 : 확정. `reference/verilog_2026-09/` 이동을 적용했고, 나머지 폴더는 SystemVerilog 설계·시험을 시작할 때 만든다.

```text
fourier/rtl/                  SystemVerilog 설계
  pkg/                        패키지 (생성 상수는 pkg/generated/)
  accel/                      데이터 영역
  motor/                      보호·제어 영역
  io/                         AXI·SPI·입력 동기화
  top/                        최상위, 스크립트로 생성한 BD 래퍼
fourier/tb/                   SystemVerilog 시험 (unit/, equivalence/, system/, sva/)
reference/verilog_2026-09/    보드 검증 Verilog (합성 안 함)
ip/<이름>/                    다른 설계에서 그대로 쓸 수 있는 모듈만
config/constants.json         상수 원본
```

`fourier/rtl/`, `fourier/tb/`, `ip/`는 모듈을 하나씩 SystemVerilog로 옮기면서 채운다. 진행은 아래 "SystemVerilog 이전" 표에 적는다.

## SystemVerilog 이전

모듈을 하나씩 옮기고, Verilog 참조·VHDL과 클럭 단위 동등성을 통과하면 `fourier/rtl/rtl.f`에 넣는다. 실행 : `python3 tools/run_sv_regression.py` (gate 밖 XSim). [회귀 기록](docs/evidence/sv_migration_2026-12-07/README.md) · [시험 대응표](docs/tb_migration_map.md)

| 순서 | 모듈 | SystemVerilog 위치 | 단위 시험 | Verilog 참조·VHDL 동등성 | 상태 |
|---:|---|---|---|---|---|
| 1 | reset_sync | `ip/reset_sync/rtl/reset_sync.sv` | PASS | PASS | 완료 |
| 2 | mac_pe | `fourier/rtl/accel/mac_pe.sv` (형 : `fourier/rtl/pkg/vibration_types_pkg.sv`) | PASS | PASS | 완료 |
| 3 | npu_2pe | `fourier/rtl/accel/npu_2pe.sv` (상수 : `fourier/rtl/pkg/npu_pkg.sv`) | PASS | PASS | 완료 |
| 4 | fft64_features | `fourier/rtl/accel/fft64_features.sv` (상수 : `fourier/rtl/pkg/fft_pkg.sv`) | PASS | PASS | 완료 |
| 5 | vibration_core | `fourier/rtl/accel/vibration_core.sv` (상수 : `fourier/rtl/pkg/core_pkg.sv`) | PASS | PASS | 완료 |
| 6 | mpu_reg_spi (SPI) | `fourier/rtl/io/mpu_reg_spi.sv` (상수 : `fourier/rtl/pkg/spi_pkg.sv`) | PASS | PASS | 완료 |
| 7 | AXI 레지스터 (axi_vibration_top) | `fourier/rtl/io/axi_vibration_top.sv` (폭 : `fourier/rtl/pkg/axi_regs_pkg.sv`, 명세 : `docs/modules/axi_vibration_top.md`) | PASS | PASS | 완료 |
| 8 | 직교 엔코더 (encoder_quadrature) | `fourier/rtl/motor/encoder_quadrature.sv` (상수 : `fourier/rtl/pkg/encoder_pkg.sv`) | PASS | PASS | 완료 |
| 9 | 나눗셈기 (unsigned_divider) | `fourier/rtl/motor/unsigned_divider.sv` (상수 : `fourier/rtl/pkg/divider_pkg.sv`) | PASS | PASS | 완료 |
| 10 | 속도 엔코더 (encoder_speed_hybrid) | `fourier/rtl/motor/encoder_speed_hybrid.sv` (상수 : `fourier/rtl/pkg/encoder_pkg.sv`) | PASS | PASS | 완료 |
| 11 | PI 제어기 (pid_fixed) | — | — | — | 다음 |

남은 순서 : PI(pid_fixed) → PWM(pwm_period) → 안전 감시(safety_supervisor, fault_latch) → 최상위(fourier_motor_control).

## 공통 상수 (W1-7)

`config/constants.json`이 원본이고 `python3 tools/generate_constants.py`가 SystemVerilog package(`fourier/rtl/pkg/generated/`), 펌웨어 C 헤더(`fourier/firmware/generated/`), Python 모듈(`tools/generated/`)을 만든다. [기록](docs/evidence/constants_2026-12-08/README.md)

| 항목 | 상태 |
|---|---|
| 원본과 생성기, 생성 파일 3개 | 완료 |
| 기존 값 대조 (펌웨어 42, Verilog 참조 17, VHDL 32, Vivado 4) | 95개 모두 같음 |
| SystemVerilog 설계·시험이 생성 package 사용 | 완료, 회귀 10개 PASS |
| SystemVerilog 회귀 실행기가 생성 파일 확인 | 완료 |
| `tools/gates.py`에서 생성 파일·펌웨어 값 검사 | 남음 |
| 펌웨어·Python 도구가 생성 파일 사용 | 남음 (그때까지 `--check`가 손으로 적은 펌웨어 값을 대조) |

## 빌드

| 구성 | build_id | 설계 ID | 커밋 | 비트스트림 SHA-256 | 상태 |
|---|---|---|---|---|---|
| S0 (SystemVerilog 기준선) | — | — | — | — | 미실행 |
| 2026-09 Verilog 참조 구현 (참고) | 기록 없음 | 기록 없음 | `6e0d1fb` (비트스트림을 기록한 커밋) | `96ab94c7ae845546146a015df6eda44db279baa734a3c3b6011eb45e0768d017` | 보드에서 확인 |

참고 행의 증거 : [타이밍](docs/evidence/2026-09-17_timing.rpt) · [자원](docs/evidence/2026-09-17_utilization.rpt) · [DRC](docs/evidence/2026-09-17_drc.rpt) · [산출물 해시와 보드 확인 기록](HANDOFF.md#gate와-artifact의-정확한-현재-상태)

## 보드 확인

보드 확인 계획서 작성 전. 보드 확인은 보드 재사용 시점에 일괄 진행한다.

## 재실행 기록

2026-12-07 재실행 : README 14-1의 연속 감시 가상 BSP 시험 8개와 PC 수집 시험(3,993 µs)은 저장된 실행 기록이 없어 보드 없이 다시 돌렸고 모두 통과했다([기록](docs/evidence/host_tests_2026-12-07/README.md)).

## 사용자 결정

결정됨

| 번호 | 항목 | 결정 |
|---|---|---|
| D-P0 | VHDL 이전 이유 | 안전 분야 FPGA에서 많이 쓰는 VHDL 설계 경험을 쌓으려고 같은 설계를 VHDL로 다시 구현했고, 클럭 단위 동등성 시험으로 동작이 같음을 확인했다. |
| D-P0 | VHDL판 태그 이름 | `vhdl-2026-11-15` (2026-12-07 결정). VHDL판을 작업 폴더에서 내리기 직전 커밋에 사용자가 직접 붙일 예정이며, 아직 붙이지 않았다. |
| — | 새 설계·시험 폴더 구조 | 위 "폴더 구조" 절 (2026-12-07 결정) |

대기

| 번호 | 항목 |
|---|---|
| D-P1 | 타이밍 여유 목표 |
| D-P2 | 스트리밍 FFT 시나리오 |
| D-P3 | 스트리밍 FFT의 정수 계약 방식 |
| D-P4 | 모델 고정 규칙 변경([원칙](docs/PROJECT_RULES.md) 5번) |
| D-P5 | DMA 규칙 변경([원칙](docs/PROJECT_RULES.md) 8번) |

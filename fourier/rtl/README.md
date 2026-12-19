# SystemVerilog 이전 (2026-12 중단)

상태 : 2026-12 중단. v1 빌드에 쓰지 않는다.

- Vivado 빌드는 `vivado/common.tcl`의 `source_paths` 목록에 있는 VHDL 소스만 읽는다.
- 이 폴더와 `fourier/tb/`, `ip/reset_sync/`의 SystemVerilog는 아래 XSim 회귀에서만 쓴다.
- v1의 동작 기준은 VHDL 설계(`fourier/vhdl`)다. 현재 상태는 [STATUS.md](../../STATUS.md)에 있다.

## 옮긴 10개 모듈

모듈마다 Verilog 참조·VHDL과 클럭 단위 동등성을 통과한 뒤 `rtl.f`에 넣었다.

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

## 옮기지 않은 5개 모듈

pid_fixed, pwm_period, safety_supervisor, fault_latch, fourier_motor_control. 2026-12 중단으로 옮기지 않는다.

## 실행과 증거

- 실행 : `python3 tools/run_sv_regression.py` (gate 밖 XSim)
- [회귀 기록](../../docs/evidence/sv_migration_2026-12-07/README.md) · [시험 대응표](../../docs/tb_migration_map.md)

## `rtl.f` 주석

`rtl.f` 2줄의 "Vivado 빌드도 SystemVerilog 이전 중에 같은 목록을 읽게 한다"는 2026-12 이전의 계획이다. 이 파일은 gate digest에 들어가므로 고치지 않았다.

## v2와의 관계

v2(`v2/`)는 이 폴더의 파일을 빌드나 시험에서 읽지 않는다. v2의 SV 부분집합 시험 사례 하나(`v2/flow/sv_matrix/cases/r07_sat_add.sv`)는 이 폴더의 함수 형식을 따라 썼다고 주석에 적는다. v2가 이 코드를 더 참고하면 그 사실은 v2 문서에 적는다.

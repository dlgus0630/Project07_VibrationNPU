# 2026-12-03 실제 Vivado/XSim GUI 캡처

현재 VHDL을 XSim 2024.2에서 실행해 WDB/VCD를 기록하고, Vivado의 실제 파형 창을 캡처했습니다.
자원 화면은 현재 VHDL의 두 단독 합성 DCP를 GUI에서 열어 `report_utilization -name`으로 확인했습니다.
이미지는 실제 응용 프로그램 영역의 X11 캡처이며, 픽셀 수정·합성·수치 덧그리기를 하지 않았습니다.

- [PWM 실측 사진과 비교](../../PWM_SCOPE_COMPARISON.md)
- [NPU·AXI·SPI·자원 사용률 설명](../../PORTFOLIO_WAVEFORMS.md)
- [이미지·입력·원본 사진 지문](capture_manifest.json)
- [대표 XSim 시험 5개 결과](simulation_validation.json)
- [실제 VCD에서 계산한 듀티·시각](waveform_observations.json)
- [합성 범위·입력·결과 확인](synthesis_validation.json)

## 파형 원본

| 시험 | 검사 내용 | 원본 |
|---|---|---|
| `tb_pwm_scope_vhdl` | 20 kHz, 50%, 첫 경고 후 유지, 25%, 래치 LOW, 명시적 재arm | [WDB](tb_pwm_scope_vhdl.wdb) · [VCD.gz](tb_pwm_scope_vhdl.vcd.gz) · [로그](tb_pwm_scope_vhdl.log) |
| `tb_fft_npu_native_vhdl` | 기존 20개 Golden와 NPU 18클럭 | [WDB](tb_fft_npu_native_vhdl.wdb) · [VCD.gz](tb_fft_npu_native_vhdl.vcd.gz) · [로그](tb_fft_npu_native_vhdl.log) |
| `tb_axi` | 독립 AW/W, backpressure, 레지스터·상태 | [WDB](tb_axi.wdb) · [VCD.gz](tb_axi.vcd.gz) · [로그](tb_axi.log) |
| `tb_spi` | 읽기·쓰기, 16비트 원자적 반영, reset abort | [WDB](tb_spi.wdb) · [VCD.gz](tb_spi.vcd.gz) · [로그](tb_spi.log) |
| `tb_safety_supervisor` | 경고·제한·래치·watchdog | [WDB](tb_safety_supervisor.wdb) · [VCD.gz](tb_safety_supervisor.vcd.gz) · [로그](tb_safety_supervisor.log) |

기존 대표 TB 4개와 PWM 사진 비교용 TB를 각각 실행했습니다. 공개 재현 도구
`tools/capture_vhdl_waveforms.py`는 같은 5개 시험을 한 번에 기록합니다.
WCFG는 신호·진법·확대 범위·커서 설정이고, WDB/VCD는 실제 시뮬레이션 데이터입니다.
`open_wave_view.tcl`은 저장소 위치에 맞춘 임시 WCFG를 만들어 보관 원본을 엽니다.

## 단위 합성 원본

| 설계 | DCP | 보고서 |
|---|---|---|
| 가속기 | [axi_vibration_top.dcp](axi_vibration_top.dcp) | [자원](accelerator_utilization.rpt) · [계층별 자원](axi_vibration_top_hierarchy.rpt) |
| 모터 | [fourier_motor_control.dcp](fourier_motor_control.dcp) | [자원](motor_utilization.rpt) · [계층별 자원](fourier_motor_control_hierarchy.rpt) |

대상은 `xc7z020clg400-1`, 모드는 `out_of_context`입니다. 실제 수행한
[Tcl](synthesize.tcl)과 [Vivado 로그](synthesis.log)를 보관했습니다.
두 `synth_design` 명령은 모두 완료되었으며 DCP를 GUI에서 다시 열어 보고서와 수치를 확인했습니다.
종료 시 관측된 실행기 반환값 143은 `synthesis_validation.json`에 별도로 보존했습니다.
전체 routed 시스템 보고서는 2026-09-17 보관 자료를 그대로 사용합니다.

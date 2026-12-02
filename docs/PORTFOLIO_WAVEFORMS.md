# 대표 시뮬레이션 파형과 자원 사용률

현재 VHDL을 Vivado/XSim 2024.2에서 실행하고 실제 GUI를 캡처했다.
PWM 사진과의 비교는 [50%·25%·래치 LOW 설명](PWM_SCOPE_COMPARISON.md)에 정리했다.

## NPU 처리 완료와 18클럭

![NPU 18클럭 실제 XSim 화면](images/gui_2026-12-03/npu_18cycles.png)

`fft_done` 뒤에 완성된 특징 4개를 넣어 `npu_start`를 인가한다.
`npu_busy`는 8,065 ns에 올라가고, `npu_done`은 8,245 ns에 올라간다.
클럭 주기 10 ns에서 `(8245 - 8065) / 10 = 18클럭`이며, `cycles=18`도 함께 확인된다.
완료 시 은닉값·점수·클래스가 준비된다. 이 TB는 기존 Golden 입력 20개를 모두 비교한다.

## AXI-Lite 주소·데이터 독립 수신과 응답 유지

![AXI-Lite 실제 XSim 화면](images/gui_2026-12-03/axi_handshake.png)

첫 쓰기에서 주소는 55 ns, 데이터는 95 ns의 클럭 에지에 수신된다.
서로 다른 시각에 도착한 AW·W 채널을 보관한 뒤 응답한다.
120 ns 커서에서는 `bvalid=1`, `bready=0`이고, 응답은 135 ns의 수신 에지까지 유지된다.
따라서 CPU가 즉시 응답을 받지 않아도 완료 응답이 보존되는 모습을 볼 수 있다.

## SPI 2바이트 읽기와 완료 시 원자적 반영

![SPI 16비트 읽기 실제 XSim 화면](images/gui_2026-12-03/spi_atomic_read.png)

`read_two=1`일 때 CS를 LOW로 유지하며 명령 8비트와 데이터 16비트를 전송한다.
완료 시각 11.295 μs에 `read_word=0x81FE`, `done=1`이 함께 나타난다.
상위·하위 바이트를 모두 받은 뒤 16비트 결과를 반영한다.
화면 뒤쪽의 초기화는 같은 TB가 이어서 수행하는 전송 중 reset 검사다.

## 현재 VHDL 단위 합성 자원

대상 디바이스는 **XC7Z020-CLG400-1**이다.
아래는 각각의 모듈을 `out_of_context`로 합성한 결과이며, PS·AXI 연결·공용 BRAM을 포함한
전체 시스템 routed 수치와 분석 범위가 다르다.

| 모듈 | LUT | FF | DSP | BRAM tile |
|---|---:|---:|---:|---:|
| `axi_vibration_top` | 7,298 / 53,200 (13.72%) | 2,893 / 106,400 (2.72%) | 4 / 220 (1.82%) | 0 / 140 |
| `fourier_motor_control` | 790 / 53,200 (1.48%) | 813 / 106,400 (0.76%) | 4 / 220 (1.82%) | 0 / 140 |

![가속기 실제 Vivado Utilization 화면](images/gui_2026-12-03/accelerator_utilization.png)

![모터 제어 실제 Vivado Utilization 화면](images/gui_2026-12-03/motor_utilization.png)

LUT는 조합 논리, FF는 상태·데이터 저장, DSP는 전용 곱셈·누산 자원이다.
퍼센트는 해당 FPGA가 제공하는 자원 수에 대한 사용 비율이다.
표의 BRAM 0은 해당 모듈의 단독 합성 범위를 나타낸다. 전체 시스템의 AXI BRAM은 별도다.

[가속기 보고서](evidence/gui_2026-12-03/accelerator_utilization.rpt) ·
[모터 보고서](evidence/gui_2026-12-03/motor_utilization.rpt) ·
[캡처·소스 지문](evidence/gui_2026-12-03/capture_manifest.json)

## 다시 열기

Vivado Tcl Console에서 저장된 WDB와 표시 설정을 연다.

```tcl
set capture_view pwm_overview
source docs/evidence/gui_2026-12-03/open_wave_view.tcl
```

`capture_view`는 `pwm_50pct`, `pwm_25pct`, `pwm_latched_low`, `npu_18cycles`,
`axi_handshake`, `spi_atomic_read`로 바꿀 수 있다.

체크포인트의 자원 표는 다음과 같이 다시 연다.

```tcl
open_checkpoint docs/evidence/gui_2026-12-03/axi_vibration_top.dcp
report_utilization -name VHDL_Accelerator_Unit
```

현재 소스에서 파형을 다시 기록하려면 다음 명령을 사용한다.

```bash
python3 tools/capture_vhdl_waveforms.py
python3 tools/check_portfolio_waveforms.py
```

새로 기록한 WDB/VCD는 `build/portfolio_capture_2026-12-03/simulation/`에 저장된다.
단위 합성 재현 명령은 `python3 tools/synthesize_vhdl_units.py`다.

보관된 압축 VCD만으로 듀티와 NPU 지연을 다시 확인하려면
`python3 tools/check_portfolio_waveforms.py --archived`를 실행한다.

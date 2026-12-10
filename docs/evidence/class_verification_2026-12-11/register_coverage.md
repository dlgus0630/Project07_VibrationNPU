# AXI 레지스터 28개 요구사항·검증 대응표 (VHDL판 `tb_axi`)

- 요구사항 : `docs/modules/axi_vibration_top.md` 3절 레지스터 표(주소·접근·리셋), 2절 타이밍, 7절 알려진 한계.
  표에 없는 주소와 정렬되지 않은 주소는 읽기·쓰기 모두 SLVERR, 읽기 데이터 0이다. 읽기 전용 주소에 쓰면 strobe와 관계없이 SLVERR이다.
- 대상 TB : `fourier/tb_vhdl/tb_axi.sv` (DUT는 VHDL판 `axi_vibration_top`).
- 기대값 근거 :
  - 명세 : 레지스터 표의 값과 응답.
  - 고정 입력 : TB가 상태 입력에 묶은 상수에서 비트 배치로 계산한 값.
  - 정수 모델 : `data/class.mem`. `tools/train_export.py`의 정수 모델이 window별로 계산한 값이고, `tools/offline_check.py`가 모델과 C 구현으로 다시 계산해 대조한다.
  - DUT : DUT가 BRAM에 쓴 결과. DUT 출력끼리 비교하는 순환 검증이다.

| offset | 이름 | 접근 | 리셋 | 개선 전 `tb_axi`가 확인하는 것 | 개선 후 추가 | 기대값 근거 | 남은 공백 |
|---|---|---|---|---|---|---|---|
| 0x000 | CONTROL | rw | — | strobe 0 쓰기 무시(OKAY), start(W 먼저) OKAY, 처리 중 start SLVERR, clear 뒤 STATUS 0·irq 0 | TC4-4·4-5 start OKAY | 명세 | 읽기 값 0 |
| 0x004 | STATUS | r | 0 | [2:0]만 : 0, 101, 110, 0 | — | 명세 | bit 3 ~ 6, 쓰기 SLVERR |
| 0x008 | CLASS | r | 0 | 없음 | TC4-1 ~ 4-6 (아래) | 정수 모델, 명세 | 아래 참고 |
| 0x00C | TOTAL_CYCLES | r | 0 | 없음 | — | — | 833 미확인 |
| 0x010 | NPU_CYCLES | r | 0 | 없음 | — | — | 18 미확인 |
| 0x020 | FEATURE_0 | r | 0 | BRAM word 256과 같음 | — | DUT (순환) | 독립 기대값 없음 |
| 0x024 | FEATURE_1 | r | 0 | 없음 | — | — | 미확인 |
| 0x028 | FEATURE_2 | r | 0 | 없음 | — | — | 미확인 |
| 0x02C | FEATURE_3 | r | 0 | 없음 | — | — | 미확인 |
| 0x030 | LOGIT_0 | r | 0 | BRAM word 264와 같음 | — | DUT (순환) | 독립 기대값 없음 |
| 0x034 | LOGIT_1 | r | 0 | 없음 | — | — | 미확인 |
| 0x040 | SPI_COMMAND | w | — | 명령 OKAY, 전송 중 명령 SLVERR | — | 명세 | 읽기 SLVERR, 부분 strobe |
| 0x044 | SPI_STATUS | r | 0 | done까지 읽고 [16:0] = 0 | — | 명세, 고정 입력 (MISO 0) | 읽은 값이 0이라 데이터 비트를 구별하지 못함 |
| 0x048 | HEARTBEAT | rw | — | bit 0 쓰기 → `ps_heartbeat` 1클럭 1번 | — | 명세 | 읽기 값 0 |
| 0x04C | SAFETY_DETAIL | r | 입력 | 0x1234_0B02 | — | 고정 입력 | — |
| 0x050 | SPEED_REFERENCE | r | 입력 | 없음 | — | — | 입력이 0으로 묶여 있음 |
| 0x054 | SPEED_MEASURED | r | 입력 | 없음 | — | — | 같음 |
| 0x058 | MOTOR_DUTY | r | 입력 | 없음 | — | — | 같음 |
| 0x05C | PID_INTEGRAL | r | 입력 | 없음 | — | — | 같음 |
| 0x060 | MOTOR_ARMED | r | 입력 | 없음 | — | — | 같음 |
| 0x064 | WATCHDOG_COUNT | r | 입력 | 없음 | — | — | 같음 |
| 0x068 | CONTROL_2 | rw | 0b10 | 리셋값 0x2, 1 쓰기 → 읽기·출력 | — | 명세 | 부분 strobe |
| 0x06C | OPEN_LOOP_DUTY | rw | 0 | 2500 쓰기 → 읽기·출력 | — | 명세 | 리셋값, 13비트 경계 |
| 0x070 | KP_GAIN | rw | 58982 | 리셋값, 12345 쓰기 → 읽기·출력 | — | 명세 | 부분 strobe 무시, 18비트 부호 경계 |
| 0x074 | KI_GAIN | rw | 3932 | 리셋값, -500 쓰기 → 읽기·출력 | — | 명세 | 같음 |
| 0x078 | QUAD_STATUS | r | 입력 | 0xF | — | 고정 입력 | 네 비트가 모두 1이라 비트 순서를 구별하지 못함 |
| 0x07C | QUAD_POSITION | rw | wr_value 0 | 읽기 12345(입력), 쓰기 값과 펄스 해제 | — | 고정 입력, 명세 | 펄스 폭 |
| 0x080 | QUAD_ILLEGAL | r | 입력 | 7 | — | 고정 입력 | — |

정렬 안 된 주소 : 개선 전에는 0x003 쓰기와 0x002 읽기가 SLVERR인지만 본다. 개선 후 0x009 읽기를 더하고, 데이터 0도 확인한다.
빈 주소 : 개선 전에는 없다. 개선 후 0x014, 0x018, 0x01C 읽기가 SLVERR이고 데이터가 0인지 확인한다.

## CLASS 요구사항과 TC4 대응

| 요구사항 (모듈 문서) | 확인 | 관측 시점 | 기대값 |
|---|---|---|---|
| 리셋값 0 (3절 표) | TC4-6 | `aresetn` 4클럭 0 뒤 첫 읽기 (직전 값 1) | 0x0000_0000, OKAY |
| 읽기 응답 OKAY, bit 0 = 마지막 class, 나머지 0 (3절) | TC4-1, 4-4, 4-5 | done(irq) 뒤 읽기 | 리터럴 1·0·1, 앞에서 `class.mem`의 window 0·2·19와 같은지 확인 |
| 정상 처리 결과 (window 0) | TC4-1 | TC2의 irq 뒤 | 1 |
| `class_id` 출력 = 그 처리의 class (1절 표, `class_valid` 클럭) | TC4-1, 4-4, 4-5 | `class_valid` = 1인 클럭 | 1, 0, 1 |
| `class_valid`는 처리마다 한 클럭 (1절 표) | TC4-1, 4-4, 4-5 | 매 클럭 감시 (`class_valid_check_proc`) | 누적 1, 2, 3 |
| `class_valid` 다음 클럭에 irq (5절 A5) | 감시 process | `class_valid` 다음 클럭 | irq = 1 |
| 처리 중에는 지난 처리의 값 (7절 4) | TC4-4 | start 직후 (FFT 800클럭 안) | 1, 누적 `class_valid` 1 |
| 연속 처리 결과 갱신 (7절 4) | TC4-4, 4-5 | 각 done 뒤 | 1 → 0 → 1 |
| 읽기 전용 : 쓰기는 strobe와 관계없이 SLVERR (3절) | TC4-2 | B 응답, 그 뒤 읽기 | SLVERR 두 번, 값 1 유지 |
| 예약·미지원 주소 SLVERR, 데이터 0 (3절) | TC4-3 | 읽기 | 0x009·0x014·0x018·0x01C 모두 SLVERR, 0 |

명세에 없는 동작은 기대값으로 쓰지 않았다.
- 첫 리셋 전 값 : 명세상 X다.
- 처리 중 정확히 어느 클럭에 값이 바뀌는지 : 명세는 "NPU가 끝난 클럭"이라고만 적었다. TC4는 처리 시작 직후와 done 뒤만 읽는다.
- 리셋 중 `class_valid`의 동작.

## 다른 시험이 맡는 범위

- `fourier/tb/unit/tb_axi_vibration_top.sv` (SV판 DUT) : 28개 레지스터를 모두 독립 기대값으로 읽는다.
  - 결과 레지스터는 Golden window 0과 비교한다.
  - 상태 입력은 모두 다른 값으로 바꿔 비트 배치를 확인한다.
  - 다만 DUT 내부 신호(`dut.write_fire`, `dut.control_start`, `dut.start_pulse`, `dut.core_busy` 등)를 참조해서 VHDL판 DUT에는 그대로 쓸 수 없다.
- `fourier/tb/equivalence/tb_axi_vibration_top_equivalence.sv` : SV판, Verilog 참조, VHDL판의 출력 28개를 40만 클럭 동안 매 클럭 비교한다. 무작위 AXI 접근을 쓴다.
  - 참조 설계와 비교하는 차분 검증이라 독립 기대값이 아니다.
  - 세 판이 같은 실수를 하면 잡지 못한다.
- `fourier/tb_vhdl/tb_core.sv`, `tb_fft_npu_native_vhdl.vhd` : VHDL 코어의 class를 `class.mem`과 비교한다. AXI 레지스터 경로와 최상위 핀은 거치지 않는다.

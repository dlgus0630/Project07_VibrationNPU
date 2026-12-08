# axi_vibration_top 모듈 명세

- 소스 : `fourier/rtl/io/axi_vibration_top.sv`, 포트 폭은 `fourier/rtl/pkg/axi_regs_pkg.sv`, 레지스터 주소·비트·리셋 값은 `config/constants.json`에서 만든 `fourier/rtl/pkg/generated/constants_pkg.sv`
- 근거 : `reference/verilog_2026-09/rtl/axi_vibration_top.v` (보드에서 확인한 Verilog판). SystemVerilog판은 이것과 VHDL판(`fourier/vhdl/`)에 매 클럭 같은 출력을 내는지 확인했다(아래 5절).
- 시험 : 단위 `fourier/tb/unit/tb_axi_vibration_top.sv`, 동등성 `fourier/tb/equivalence/tb_axi_vibration_top_equivalence.sv`, 결과 `docs/evidence/sv_migration_2026-12-07/axi_vibration_top/`

## 1. 기능

PS(Cortex-A9)가 AXI4-Lite로 쓰는 제어 레지스터 블록이다. 이 블록 하나가 다음을 묶는다.

- 진동 가속기 코어(`vibration_core`)의 시작·상태·결과 레지스터. 코어는 BRAM 포트(`m_bram_*`)를 직접 몬다.
- 센서 SPI 마스터(`mpu_reg_spi`)의 명령·상태 레지스터. MISO는 2단 동기화 뒤 SPI 마스터로 간다.
- 모터 안전 감시·PI 제어기·엔코더의 상태를 읽는 레지스터와, PI 이득·개루프 duty·엔코더 위치 preset을 내보내는 레지스터.
- PS heartbeat 펄스(`ps_heartbeat`), 처리 끝 인터럽트(`irq`), 분류 결과 스트림(`class_valid`, `class_id`).

## 2. 인터페이스

### 2.1 포트

| 묶음 | 포트 | 방향·폭 | 설명 |
|---|---|---|---|
| 클럭·리셋 | `aclk`, `aresetn` | 입력 1 | 모든 레지스터는 `aclk` 상승 에지. `aresetn`은 0이 리셋(동기) |
| AXI 쓰기 | `s_axi_awaddr` 12, `s_axi_awprot` 3, `s_axi_awvalid`, `s_axi_awready`, `s_axi_wdata` 32, `s_axi_wstrb` 4, `s_axi_wvalid`, `s_axi_wready`, `s_axi_bresp` 2, `s_axi_bvalid`, `s_axi_bready` | AXI4-Lite slave | `awprot`는 쓰지 않는다 |
| AXI 읽기 | `s_axi_araddr` 12, `s_axi_arprot` 3, `s_axi_arvalid`, `s_axi_arready`, `s_axi_rdata` 32, `s_axi_rresp` 2, `s_axi_rvalid`, `s_axi_rready` | AXI4-Lite slave | `arprot`는 쓰지 않는다 |
| BRAM | `m_bram_clk`, `m_bram_rst`, `m_bram_en`, `m_bram_we` 4, `m_bram_addr` 32, `m_bram_wdata` 32, `m_bram_rdata` 32 | BRAM controller 모드 master | `m_bram_clk = aclk`, `m_bram_rst = !aresetn`, 주소는 byte 주소(word 주소 × 4, 상위 20비트 0). 나머지는 코어가 몬다 |
| 센서 SPI | `mpu_sclk`, `mpu_mosi`, `mpu_miso`, `mpu_cs_n` | mode 0 master | MISO는 `ASYNC_REG` 2단 동기화 |
| 가속기 결과 | `irq`, `class_valid`, `class_id` | 출력 | `irq` = done sticky(레벨). `class_valid`는 코어 done 한 클럭, `class_id`는 그 클럭의 class |
| 안전 감시 상태 | `motor_fault_latched`, `motor_warning`, `motor_derated`, `motor_watchdog_fault`, `motor_fault_cause` 2, `motor_fault_consec` 8, `motor_abnormal_count` 16 | 입력 | 읽기 전용 레지스터로 그대로 보인다 |
| heartbeat | `ps_heartbeat` | 출력 | HEARTBEAT 쓰기마다 한 클럭 |
| 속도 제어 상태 | `motor_speed_reference` 13, `motor_measured_speed` 13, `motor_requested_duty` 13, `motor_pid_integral` signed 32, `motor_armed_status`, `motor_watchdog_count` 32 | 입력 | 읽기 전용 |
| PI 설정 | `open_loop_enable`, `anti_windup_enable`, `open_loop_duty` 13, `kp_gain` signed 18, `ki_gain` signed 18 | 출력 | 레지스터 값 그대로 |
| 엔코더 | `quad_direction`, `quad_position` signed 32, `quad_illegal_fault`, `quad_illegal_count` 16, `quad_timeout_fault`, `quad_overflow_fault` | 입력 | 읽기 전용 |
| 엔코더 preset | `quad_position_wr_en`, `quad_position_wr_value` signed 32 | 출력 | QUAD_POSITION 쓰기마다 한 클럭 펄스와 값 |

포트 이름과 순서, Vivado `X_INTERFACE_INFO` 속성은 Verilog판과 같다(블록 디자인에서 그대로 바꿔 끼울 수 있다).

### 2.2 쓰기 타이밍

- AW와 W는 따로 받는다. `awready = aresetn && !aw_hold && !bvalid`, `wready = aresetn && !w_hold && !bvalid`라서 순서와 간격이 자유롭다.
- 두 채널이 모두 들어온 에지를 T0라 하면, T0 다음 에지 T1에서 레지스터가 바뀌고 한 클럭 펄스가 시작되며 `bvalid`가 1이 된다. `bvalid`는 `bready`를 받을 때까지 유지하고, 그동안 `awready`·`wready`는 0이다.
- `bready`를 늘 1로 두면 쓰기 하나에 3클럭이 걸린다(받기, 처리, B).
- 한 클럭 펄스 넷 : 코어 start, SPI start, `ps_heartbeat`, `quad_position_wr_en`. 모두 T1부터 한 클럭이다.

### 2.3 읽기 타이밍

- `arready = aresetn && !rvalid`. AR을 받은 에지 T0에 읽기 값이 정해지고 `rvalid`가 1이 된다. 값은 T0 직전의 상태다. `rvalid`·`rdata`·`rresp`는 `rready`를 받을 때까지 유지한다.
- `rready`를 늘 1로 두면 읽기 하나에 2클럭이다.
- 같은 클럭에 같은 레지스터를 읽고 쓰면 읽기는 쓰기 전 값이다. 쓰기는 T1에 적용되고 읽기는 T0에 정해지기 때문이다.

### 2.4 한 클럭 안의 적용 순서

같은 에지에서 코어 done(→ done sticky 1), SPI done(→ SPI done sticky 1)을 먼저 반영하고 AXI 쓰기를 나중에 반영한다. 쓰기가 이긴다.

- 코어 done과 같은 클럭에 CONTROL clear가 처리되면 done은 0이다. start가 처리되면 그 클럭은 코어 busy가 0이라 새 처리를 시작하고 done은 0이다.
- SPI done과 같은 클럭에 SPI 명령이 처리되면 그 클럭은 SPI busy가 0이라 새 전송을 시작하고 SPI done은 0이다.

Verilog판과 같은 순서이며, 동등성 시험은 이런 클럭이 일어난 횟수를 세어 확인한다.

STATUS의 busy는 `코어 busy || start 펄스`, SPI_STATUS의 busy는 `SPI busy || SPI start 펄스`다. 그래서 B를 받은 바로 다음 클럭에 읽어도 busy가 1로 보인다.

### 2.5 리셋

- `aresetn = 0`인 동안 `awready`·`wready`·`arready`는 0이고 `m_bram_rst`는 1이다(조합 출력).
- `aresetn = 0`을 본 첫 에지에서 :
  - AXI : `bvalid`·`rvalid` 0, `bresp`·`rresp` OKAY, `rdata` 0. 받아 둔 AW·W는 버려지고 B를 내지 않는다.
  - 코어·SPI : 같은 리셋(`!aresetn`)으로 멈춘다. `m_bram_en`·`m_bram_we` 0, `mpu_cs_n` 1, `mpu_sclk` 0, `mpu_mosi` 0.
  - 레지스터 : done·error·SPI done 0, SPI 명령 필드 0, CONTROL_2 = 0b10(개루프 0, anti-windup 1), duty 0, `kp_gain` 58982, `ki_gain` 3932, `quad_position_wr_value` 0, 펄스 0, MISO 동기화 0.
  - BRAM 내용과 상태 입력은 리셋과 관계없다.
- 첫 리셋 전에는 레지스터 출력이 X다(초기값 없음). 리셋은 한 클럭 이상 넣는다. 보드에서는 `reset_sync`를 거친 리셋을 쓴다.

## 3. 레지스터 표

주소는 `CONTROL_BASE_ADDRESS`(0x43C0_0000) 기준 byte offset이다. 표에 없는 주소와 정렬되지 않은 주소(12비트 전체를 비교한다)는 읽기·쓰기 모두 SLVERR, 읽기 데이터 0이다. 읽기 전용 주소에 쓰면 strobe와 관계없이 SLVERR이다.

| offset | 이름 | 접근 | 읽기 | 쓰기 (필요한 strobe와 동작) | 리셋 |
|---|---|---|---|---|---|
| 0x000 | CONTROL | rw | 0 | byte 0 strobe일 때 : bit 1 done·error 지움. bit 0 start : 처리 중이면 error 1과 SLVERR, 아니면 start 펄스와 done·error 0. byte 0 strobe가 없으면 아무것도 하지 않고 OKAY | — |
| 0x004 | STATUS | r | bit 0 busy, 1 done(= irq), 2 error, 3 latched, 4 warning, 5 derated, 6 watchdog | SLVERR | 0 |
| 0x008 | CLASS | r | bit 0 마지막 class | SLVERR | 0 |
| 0x00C | TOTAL_CYCLES | r | 코어 처리 클럭 수(처리 끝에 833) | SLVERR | 0 |
| 0x010 | NPU_CYCLES | r | NPU 처리 클럭 수(18) | SLVERR | 0 |
| 0x020 ~ 0x02C | FEATURE_0 ~ 3 | r | 특징 8비트, 0 확장 | SLVERR | 0 |
| 0x030, 0x034 | LOGIT_0, 1 | r | logit 8비트, 부호 확장 | SLVERR | 0 |
| 0x040 | SPI_COMMAND | w | SLVERR, 0 | 4바이트 strobe이고 bit 31이면 명령 : bit 7 읽기, bit 8 2바이트 읽기, [6:0] 센서 레지스터 주소, [23:16] 쓰기 데이터. 전송 중(busy 또는 start 펄스)이면 SLVERR. 명령이 아니고 strobe가 0이 아니면 SLVERR, strobe 0이면 OKAY | — |
| 0x044 | SPI_STATUS | r | [15:0] 읽은 값(마지막 명령이 2바이트면 16비트, 아니면 하위 8비트), bit 16 busy, bit 17 done(다음 명령까지 유지) | SLVERR | 0 |
| 0x048 | HEARTBEAT | rw | 0 | byte 0 strobe이고 bit 0이면 `ps_heartbeat` 한 클럭 | — |
| 0x04C | SAFETY_DETAIL | r | [7:0] 연속 이상 수, 8 warning, 9 derated, [11:10] cause, [15:12] 0, [31:16] 이상 누적 수 | SLVERR | 입력 |
| 0x050 | SPEED_REFERENCE | r | [12:0] | SLVERR | 입력 |
| 0x054 | SPEED_MEASURED | r | [12:0] | SLVERR | 입력 |
| 0x058 | MOTOR_DUTY | r | [12:0] | SLVERR | 입력 |
| 0x05C | PID_INTEGRAL | r | signed 32 | SLVERR | 입력 |
| 0x060 | MOTOR_ARMED | r | bit 0 | SLVERR | 입력 |
| 0x064 | WATCHDOG_COUNT | r | 32비트 | SLVERR | 입력 |
| 0x068 | CONTROL_2 | rw | bit 0 개루프, bit 1 anti-windup | byte 0 strobe일 때 두 비트 모두 씀 | 0b10 |
| 0x06C | OPEN_LOOP_DUTY | rw | [12:0] | byte 0 또는 byte 1 strobe가 있으면 data[12:0] 13비트 전체를 씀 | 0 |
| 0x070 | KP_GAIN | rw | signed 18, 부호 확장 | 4바이트 strobe일 때만 data[17:0]. 부분 strobe는 무시하고 OKAY | 58982 |
| 0x074 | KI_GAIN | rw | signed 18, 부호 확장 | KP_GAIN과 같음 | 3932 |
| 0x078 | QUAD_STATUS | r | bit 0 방향, 1 잘못된 전이, 2 채널 B 시간 초과, 3 위치 넘침 | SLVERR | 입력 |
| 0x07C | QUAD_POSITION | rw | 엔코더 위치 입력(쓴 값이 아님) | 4바이트 strobe일 때 `quad_position_wr_value` = data, `quad_position_wr_en` 한 클럭. 부분 strobe는 무시하고 OKAY | wr_value 0 |
| 0x080 | QUAD_ILLEGAL | r | [15:0] 잘못된 전이 수 | SLVERR | 입력 |

## 4. 현재 parameter와 상수 값

| 이름 | 값 |
|---|---|
| `CLK_HZ` (parameter) | 100,000,000 (`constants_pkg::CLK_HZ`, Verilog·VHDL판 기본값과 같음) |
| SPI 클럭 | 1 MHz (`mpu_reg_spi`의 `SPI_HZ` 기본값, 이 블록은 바꾸지 않음). 반주기 50클럭, 전송 길이는 2 × 비트 수 × 반주기로 1바이트 frame 16비트 = 1,600클럭(16 µs), 2바이트 frame 24비트 = 2,400클럭(24 µs) |
| MISO 동기화 | 2단 (`MISO_SYNC_STAGES`) |
| AXI 폭 | 주소 12, 데이터 32, strobe 4, 응답 2 (OKAY 0, SLVERR 2) |
| BRAM | 데이터 32, byte enable 4, 주소 32비트 byte 주소, 코어 word 주소 10비트 |
| 코어 처리 | start 펄스부터 done까지 833클럭(100 MHz에서 8.33 µs), NPU 18클럭 |
| PI 이득 리셋 값 | KP 58982, KI 3932 (`DEFAULT_KP`, `DEFAULT_KI`) |
| heartbeat 주기(펌웨어) | 100,000 µs (`HEARTBEAT_INTERVAL_US`) |

## 5. Assertion과 동등성 확인

단위 시험의 SVA(모두 실패 없이 실행, 실행 횟수는 증거 폴더의 console 기록) :

| 번호 | 내용 |
|---|---|
| A1 | `bvalid && !bready`이면 다음 클럭에도 `bvalid`이고 `bresp`가 같다 |
| A2 | `rvalid && !rready`이면 다음 클럭에도 `rvalid`이고 `rdata`·`rresp`가 같다 |
| A3 | `bvalid`이면 `awready`·`wready`가 0 |
| A4 | `ps_heartbeat`, `quad_position_wr_en`은 한 클럭 |
| A5 | `class_valid` 다음 클럭에 `irq` |
| A6 | 리셋 중 ready 셋 0, `m_bram_rst` 1 |
| A7 | `bresp`·`rresp`는 OKAY나 SLVERR |
| A8 | `m_bram_en`이면 주소 하위 2비트 0, word 주소 < 1024 |
| A9 | SLVERR 읽기의 데이터는 0 |
| A10 | AW·W가 모두 들어온 에지 다음 에지에 `bvalid` 1 |
| A11 | AR을 받은 에지에 `rvalid` 1 |
| 클럭 | 두 에지 1 ns 뒤마다 `m_bram_clk`가 `aclk`와 같음 |

동등성 시험은 SystemVerilog·Verilog·VHDL판의 출력 28개를 리셋 전 1회와 40만 클럭 동안 매 클럭 비교한다. 설정은 두 가지다 : `CLK_HZ` 기본값(SPI 반주기 50클럭)과 2 MHz(SPI 반주기 1클럭, 전송이 짧아 SPI 사건이 자주 겹침). AXI 규칙을 지키는 무작위 마스터(규칙 위반 1% 포함), 무작위 strobe·응답 지연, 상태 입력·MISO·BRAM 데이터 변경, 드문 리셋을 넣고, 2.4절의 같은 클럭 사건(start 펄스 클럭의 상태 읽기, done 클럭의 쓰기)이 일어난 횟수가 0이 아님을 확인한다. 결과 수치는 증거 README에 있다.

## 6. 경계 시험

단위 시험이 확인하는 경계값과 경계 상황 :

- strobe : 0, byte 0만, byte 1만, byte 0 없음, byte 3 없음, byte 0·1 없음을 레지스터마다 넣어 2·3절의 규칙을 확인한다. 읽기 전용 주소에 strobe 0으로 써도 SLVERR이다.
- 주소 : 정렬 안 된 0x001·0x002·0x003, 빈 주소 0x014·0x018·0x01C·0x038·0x03C, 표 끝 다음 0x084, 마지막 0xFFC, 쓰기 전용 0x040 읽기.
- 값 : KP 0x0002_0000(18비트 최소 -131072, 읽기 0xFFFE_0000), KI 0x0003_FFFF(-1), 18비트 밖 비트가 있는 0xABCD_0005(읽기 0x0001_0005), 위치 2,147,483,646과 -5, duty 13비트 최대 0x1FFF 읽기, PI 적분 음수, 잘못된 전이 수 0xFFFF.
- 핸드셰이크 : AW 먼저(2클럭 간격), W 먼저(3클럭 간격), 같은 클럭, B·R을 25클럭 붙잡기, B 대기 중 새 AW·W, R 대기 중 새 AR, 같은 클럭 읽기·쓰기.
- 제어 : 처리 중 start(두 번), 처리 중 clear, clear+start, error 뒤 start, 처리 중 SPI 명령, 시작 비트 없는 SPI 명령.
- 리셋 : 코어 처리 중이면서 SPI 전송 중이고 B와 R이 대기 중일 때 리셋, 리셋 뒤 한 처리 시간 동안 활동 없음, 리셋 뒤 다시 처리.

## 7. 알려진 한계

1. AXI4-Lite 최소 구현이다. 쓰기와 읽기 각각 하나만 처리 중일 수 있고, `bready`·`rready`를 늘 1로 두어도 쓰기 3클럭, 읽기 2클럭마다 하나다. `AxPROT`는 보지 않는다.
2. strobe 규칙이 레지스터마다 다르다(3절). 특히 KP·KI·QUAD_POSITION의 부분 쓰기는 OKAY를 주고 무시하며, SPI_COMMAND의 부분 쓰기는 SLVERR이다. OPEN_LOOP_DUTY는 byte를 합치지 않고 13비트를 한꺼번에 쓴다. 모두 Verilog판 동작이며, 언어 이전에서는 기능을 바꾸지 않는다는 규칙에 따라 그대로 두었다.
3. QUAD_POSITION을 읽으면 엔코더의 현재 위치가 나온다. 쓴 값은 preset 펄스로만 나간다.
4. 결과 레지스터(CLASS, 클럭 수, FEATURE, LOGIT)는 코어 출력을 그대로 읽는다. 처리 중에는 클럭 수가 세는 중이고, 특징은 FFT가 끝난 클럭에, logit·class는 NPU가 끝난 클럭에 바뀐다. 그 전에는 지난 처리의 값이다. done 뒤에 읽는다.
5. `class_valid`는 handshake가 없는 한 클럭 펄스다. 받는 쪽은 매 클럭 봐야 한다.
6. `irq`는 레벨이다. CONTROL clear 쓰기나 다음 start에서만 내려간다.
7. 리셋되면 받아 둔 AW·W는 B 없이 버려진다. 마스터도 함께 리셋되어야 한다.
8. valid를 ready 전에 내리는 것은 AXI 규칙 위반이다. 이 블록은 handshake가 일어난 채널만 보관하므로 내려간 요청은 없던 일이 된다. 동등성 시험은 이런 위반도 넣어 세 판이 같게 동작함을 확인했지만, 이 동작에 기대어 쓰면 안 된다.
9. SPI 클럭은 1 MHz로 고정이다(`SPI_HZ`를 이 블록 parameter로 내보내지 않음). MISO 동기화 2클럭이 SPI 반주기(50클럭) 안에 들어가야 하므로, 나중에 SPI 클럭을 올리면 반주기가 동기화 지연보다 충분히 길어야 한다.
10. 이 판은 시뮬레이션으로만 확인했다. SystemVerilog판의 합성·타이밍·보드 확인은 아직이다(W1-6 S0 빌드).

## 8. 사용 가이드

### 인스턴스

```systemverilog
axi_vibration_top #(
    .CLK_HZ (constants_pkg::CLK_HZ)
) u_axi_vibration_top (
    .aclk    (fclk0),
    .aresetn (peripheral_aresetn),
    // AXI4-Lite slave, BRAM controller master, 센서 SPI, 모터·엔코더 상태는 이름으로 모두 연결
    ...
);
```

### 진동 분류 한 번

1. PS가 sample RAM(`SAMPLE_RAM_BASE_ADDRESS` 0x4000_0000)의 word 0 ~ 63에 sample 64개를 쓴다.
2. STATUS의 busy가 0인지 확인하고 CONTROL에 1을 쓴다. 처리 중 start는 SLVERR이므로 먼저 확인한다(SLVERR는 PS에서 버스 오류로 보일 수 있다).
3. `irq` 또는 STATUS done(bit 1)을 기다린다. 833클럭(100 MHz에서 8.33 µs) 뒤 끝난다.
4. STATUS의 busy·error가 0인지 확인한다.
5. 결과는 FEATURE·LOGIT·CLASS 레지스터나 sample RAM의 word 256 ~ 266(특징 4, 은닉 4, logit 2, class 1)에서 읽는다.
6. 다음 start가 done을 지운다. 인터럽트를 바로 내리려면 CONTROL에 2를 쓴다.

현재 펌웨어(`fourier/firmware/app_inference.c`)가 이 순서를 따른다.

### 센서 레지스터 읽기·쓰기

1. SPI_COMMAND에 32비트 한 번으로 쓴다 : bit 31 시작, bit 7 읽기, bit 8 2바이트 읽기, [6:0] 주소, [23:16] 쓰기 데이터. 예 : WHO_AM_I(0x75) 읽기 0x8000_00F5, 0x3B부터 2바이트 읽기 0x8000_01BB, 0x6B에 0x01 쓰기 0x8001_006B.
2. SPI_STATUS bit 17(done)을 시간 제한을 두고 기다린다. 전송 중 새 명령은 SLVERR이다.
3. SPI_STATUS [15:0]에서 읽은 값을 가져온다.

### 그 밖

- heartbeat : HEARTBEAT에 1을 `HEARTBEAT_INTERVAL_US`(100 ms)마다 쓴다. watchdog 판정은 안전 감시 블록이 한다(`docs/SAFETY_SUPERVISOR.md`).
- PI 이득 : KP_GAIN·KI_GAIN은 32비트 한 번으로 쓴다(부분 쓰기는 무시된다). 값은 18비트 부호 있는 수다.
- 개루프 시험 : OPEN_LOOP_DUTY를 쓴 뒤 CONTROL_2 bit 0을 1로 쓴다.
- 엔코더 원점 : QUAD_POSITION에 32비트 한 번으로 쓴다.

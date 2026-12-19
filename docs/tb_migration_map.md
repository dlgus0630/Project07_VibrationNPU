# 시험 코드 이전 대응표

VHDL 단독 TB와 기존 SystemVerilog TB(`fourier/tb_vhdl/`)의 검사 항목을 새 SystemVerilog TB의 어디로 옮겼는지 적습니다. 대응되지 않은 항목이 하나라도 남으면 그 TB의 이전은 끝나지 않은 것입니다.

2026-12 중단 : 표에서 끝나지 않은 행(상태 "시작 전")은 진행하지 않습니다.

| 원래 TB | 새 위치 | 상태 |
|---|---|---|
| `fourier/tb_vhdl/tb_reset_sync_vhdl.vhd` | `ip/reset_sync/tb/tb_reset_sync.sv` | 완료, 미대응 0 |
| `fourier/tb_vhdl/tb_mac_pe_vhdl.vhd` | `fourier/tb/unit/tb_mac.sv` | 완료, 미대응 0 |
| `fourier/tb_vhdl/tb_mac.sv` | `fourier/tb/unit/tb_mac.sv` | 완료, 미대응 0 |
| `fourier/tb_vhdl/tb_fft_npu_vhdl.sv` | NPU 검사 → `fourier/tb/unit/tb_npu_2pe.sv`, FFT 검사 → `fourier/tb/unit/tb_fft64_features.sv` | 완료, 미대응 0 (FFT → NPU 연결 → `tb_vibration_core.sv`) |
| `fourier/tb_vhdl/tb_fft_npu_native_vhdl.vhd` | NPU 검사(TC2·TC3) → `tb_npu_2pe.sv`, FFT 검사(TC1) → `tb_fft64_features.sv` | 완료, 미대응 0 (FFT → NPU 연결 → `tb_vibration_core.sv`) |
| `fourier/tb_vhdl/tb_core.sv` | `fourier/tb/unit/tb_vibration_core.sv` | 완료, 미대응 0 |
| `fourier/tb_vhdl/tb_core_equivalence.sv` | `fourier/tb/equivalence/tb_vibration_core_equivalence.sv` | 완료, 미대응 0 |
| `fourier/tb_vhdl/tb_spi.sv` | `fourier/tb/unit/tb_mpu_reg_spi.sv` | 완료, 미대응 0 |
| `fourier/tb_vhdl/tb_axi.sv` | `fourier/tb/unit/tb_axi_vibration_top.sv` | 완료, 미대응 0 |
| (엔코더 단독 TB 없음) | `fourier/tb/unit/tb_encoder_quadrature.sv`, `fourier/tb/equivalence/tb_encoder_quadrature_equivalence.sv` | 새로 작성. 최상위 시험 `tb_motor_equivalence.sv`의 직교 위치 쓰기 검사는 최상위를 옮길 때 대응 |
| (나눗셈기 단독 TB 없음) | `fourier/tb/unit/tb_unsigned_divider.sv`, `fourier/tb/equivalence/tb_unsigned_divider_equivalence.sv` | 새로 작성. 속도 엔코더 안의 나눗셈 결과는 속도 엔코더를 옮길 때 그 시험에서 대응 |
| (속도 엔코더 단독 TB 없음) | `fourier/tb/unit/tb_encoder_speed_hybrid.sv`, `fourier/tb/equivalence/tb_encoder_speed_hybrid_equivalence.sv` | 새로 작성. 최상위 시험 `tb_motor_equivalence.sv`의 속도 경로 검사는 최상위를 옮길 때 대응 |
| `fourier/tb_vhdl/tb_pwm_scope_vhdl.vhd` | 새로 작성 (PWM HIGH 클럭 수 SVA) | 시작 전 |

## tb_reset_sync_vhdl.vhd → ip/reset_sync/tb/tb_reset_sync.sv

| 원래 검사 (실패 문구) | 내용 | 새 위치 |
|---|---|---|
| TC1 power-on reset missing | 시작 1 ps 뒤 `sync_reset` = 1 | TC1 (같은 문구) |
| TC1 asynchronous assertion | 인가 1 ps 뒤 1 | TC1, SVA A1 |
| TC2 released on first clock | 해제 뒤 첫 상승 에지에서 아직 1 | TC2, SVA A2 |
| TC2 not released on second clock | 두 번째 상승 에지에서 0 | TC2, SVA A2 |
| TC3 reassertion was not asynchronous | 해제된 뒤 재인가 즉시 1 | TC3 |
| TC3 first release clock | 재인가 해제 뒤 첫 에지에서 1 | TC3, SVA A2 |
| TC3 release did not restart | 해제 도중 1 ps 펄스 뒤 해제가 처음부터 다시 시작 | TC3, SVA A2 |
| TC3 restarted release incomplete | 다시 시작한 해제가 두 번째 에지에서 끝남 | TC3, SVA A2 |
| (추가) | 여러 클럭에 걸친 인가 뒤 해제 | TC4 |
| (추가) | 인가 없는 전원 투입 해제 (두 번째 에지 15 ns) | 동등성 TB 1단계 (기대값 확인) |
| (추가) | Verilog 참조·VHDL과 1 ns마다 비교 | `fourier/tb/equivalence/tb_reset_sync_equivalence.sv` |

검사 시각은 원래 TB와 같습니다(클럭 10 ns, 첫 상승 에지 5 ns, 확인은 에지 1 ps 뒤). 미대응 항목 : 없음.

## tb_mac_pe_vhdl.vhd, tb_mac.sv → fourier/tb/unit/tb_mac.sv

| 원래 검사 (실패 문구) | 원래 TB | 내용 | 새 위치 |
|---|---|---|---|
| TC1 FAIL: reset | `tb_mac_pe_vhdl.vhd` | 첫 하강 에지에서 acc = 0 | TC1, SVA A1 |
| TC2 FAIL: clear priority | `tb_mac_pe_vhdl.vhd` | clear와 enable이 함께 1이면 bias 123456 | TC2, SVA A2 |
| TC3 FAIL: signed product | `tb_mac_pe_vhdl.vhd` | 123456 + (-128 × 127) = 107200 | TC3, SVA A3 |
| TC4 FAIL: hold | `tb_mac_pe_vhdl.vhd` | enable = 0이면 유지 | TC4, SVA A4 |
| TC5 FAIL: INT32 wrap | `tb_mac_pe_vhdl.vhd` | 0x7FFFFFFF + 1 × 1 = 0x80000000 | TC5, SVA A3 |
| TEST FAIL signed MAC | `tb_mac.sv` | signed INT8 65,536쌍 × bias 123456 | TC6 |
| TEST FAIL MAC hold | `tb_mac.sv` | 전수 뒤 3클럭 유지 | TC6 hold |
| TEST FAIL timeout | `tb_mac.sv` | 5 ms 시간 제한 | timeout_proc (같은 값) |
| (추가) | — | rst, clear, enable이 함께 1이면 rst 우선 | TC7, SVA A1 |
| (추가) | — | Verilog 참조·VHDL과 리셋 전 1회와 매 클럭 비교 | `fourier/tb/equivalence/tb_mac_pe_equivalence.sv` |

검사 시각은 원래 TB와 같습니다(클럭 10 ns, 첫 상승 에지 5 ns, 확인은 하강 에지). 미대응 항목 : 없음.

## FFT·NPU 묶음 TB의 NPU 검사 → fourier/tb/unit/tb_npu_2pe.sv

묶음 TB는 FFT가 만든 특징을 먼저 `features.mem`과 대조한 뒤 NPU에 넣으므로, NPU가 받는 입력은 `features.mem`과 같습니다. 새 단위 시험은 `features.mem`을 NPU에 바로 넣습니다.

| 원래 검사 (실패 문구) | 원래 TB | 내용 | 새 위치 |
|---|---|---|---|
| hidden case … channel … | `tb_fft_npu_vhdl.sv` | 은닉층 4바이트 = `hidden.mem` | TC2 hidden |
| output case … logits … class … cycles … | `tb_fft_npu_vhdl.sv` | logit = `logits.mem`, class = `class.mem`, cycles = 18 | TC2 logits·class, `run_once`의 cycles, SVA A2 |
| TC2 FAIL: NPU timeout | `tb_fft_npu_native_vhdl.vhd` | start 뒤 1 µs 안에 done | `run_once` (정확히 18클럭째 done, 이르거나 늦으면 실패) |
| TC2 FAIL: hidden / logits / class case … | `tb_fft_npu_native_vhdl.vhd` | 위와 같은 Golden 비교 | TC2 |
| TC3 FAIL: NPU cycle/busy contract | `tb_fft_npu_native_vhdl.vhd` | cycles = 18, done 때 busy = 0 | `run_once`, SVA A2 |
| missing input frame / Golden 자료 누락 | 두 TB | 읽은 자료에 X 없음 | TC2 앞 Golden 자료 검사 |
| (추가) | — | 수락 뒤 features가 바뀌어도 결과 같음 | `run_once` |
| (추가) | — | 처리 중 start 무시, 연속 처리, 처리 중 리셋 | TC3, TC4, TC5 |
| (추가) | — | TB 정수 모델과 무작위·극단 입력 비교, 양자화 분기 실행 횟수 | TC6 |
| (추가) | — | done 한 클럭, busy 18클럭 유지 | SVA A1, A3 |
| (추가) | — | Verilog 참조·VHDL과 리셋 전 1회와 매 클럭 비교 | `fourier/tb/equivalence/tb_npu_2pe_equivalence.sv` |

클럭은 원래 TB와 같습니다(10 ns, 리셋 4클럭, 확인은 하강 에지). NPU 검사의 미대응 항목 : 없음. FFT 검사는 FFT 차례에 옮깁니다.

## FFT·NPU 묶음 TB의 FFT 검사 → fourier/tb/unit/tb_fft64_features.sv

| 원래 검사 (실패 문구) | 원래 TB | 내용 | 새 위치 |
|---|---|---|---|
| FFT case … bin … got … | `reference/verilog_2026-09/tb/tb_fft_npu.v` | 64개 bin 전체 = `fft_re.mem`, `fft_im.mem` | TC2 bin 비교 |
| missing/unknown FFT vector | `tb_fft_npu.v` | 읽은 샘플·bin 자료에 X 없음 | TC2 앞 Golden 자료 검사 |
| features case … channel … | `tb_fft_npu_vhdl.sv` | 특징 4바이트 = `features.mem` | TC2 특징 비교 |
| missing input frame | `tb_fft_npu_vhdl.sv` | 샘플 자료에 X 없음 | TC2 앞 Golden 자료 검사 |
| TC1 FAIL: FFT timeout | `tb_fft_npu_native_vhdl.vhd` | start 뒤 20 µs 안에 done | `run_once` (정확히 800클럭째 done, 이르거나 늦으면 실패) |
| TC1 FAIL: features case … channel … | `tb_fft_npu_native_vhdl.vhd` | 위와 같은 특징 비교 | TC2 |
| timeout | `tb_fft_npu_vhdl.sv` | 전체 시간 제한 | timeout_proc |
| (추가) | — | BRAM 읽기 주소 0 .. 63 순서, 한 번 처리에 64번 | `bram_model_proc` |
| (추가) | — | 처리 중 start 무시, 연속 처리, 처리 중 리셋 | TC3, TC4, TC5 |
| (추가) | — | TB 정수 모델과 극단·무작위 프레임 비교 | TC6 |
| (추가) | — | 정상 입력으로 닿지 않는 포화 분기와 특징 양자화 경계값 | TC7 |
| (추가) | — | done 한 클럭, done 때 busy 0, busy 800클럭, sample_en은 busy 중에만 | SVA A1 ~ A4 |
| (추가) | — | Verilog 참조·VHDL과 매 클럭 비교, Verilog 참조와 내부 bin·함수 비교 | `fourier/tb/equivalence/tb_fft64_features_equivalence.sv` |

BRAM 모델과 클럭은 원래 TB와 같습니다(sample_en 다음 클럭에 sample_data, 10 ns, 리셋 4클럭). FFT 검사의 미대응 항목 : 없음. 묶음 TB가 함께 보던 FFT → NPU 연결은 가속기 코어 시험(`tb_vibration_core.sv`)이 Golden 20개 창의 특징·은닉층·logit·class로 확인합니다.

## tb_core.sv → fourier/tb/unit/tb_vibration_core.sv

`fourier/tb_vhdl/tb_core.sv`는 Verilog 참조 TB `reference/verilog_2026-09/tb/tb_core.v`를 옮긴 것이라 두 TB의 검사가 같습니다.

| 원래 검사 (실패 문구) | 내용 | 새 위치 |
|---|---|---|
| TEST FAIL illegal write | 쓰기 주소가 256 .. 266 밖 | `bram_model_proc` (같은 문구) |
| TEST FAIL byte enable | `bram_we`가 0도 F도 아님 | `bram_model_proc` (같은 문구), SVA A4 |
| TEST FAIL busy gap | 처리 시작 뒤 done 전에 busy 0 | SVA A5 |
| TEST FAIL missing input / tensor / logit / class | Golden 자료에 X 없음 | TC2 앞 Golden 자료 검사 (같은 문구) |
| TEST FAIL completion contract | 쓰기 11번, done 뒤 busy 0, npu_cycles 18 | `run_once` (쓰기 수, 읽기 64번, cycles 833, npu_cycles 18), SVA A2 |
| TEST FAIL BRAM tensor | word 256 .. 263 = 특징·은닉층 0 확장 | `check_window` BRAM feature·hidden |
| TEST FAIL BRAM results | word 264·265 = logit 부호 확장, 266 = class | `check_window` BRAM logit·class |
| TEST FAIL input modified | 처리 뒤 입력 word 0 .. 63 그대로 | `check_window` input word |
| TEST FAIL reset abort | start 40클럭 뒤 리셋, 2클럭 뒤 busy 0·en 0 | TC5 (40클럭 포함 리셋 4곳, 리셋 뒤 모든 출력 0과 900클럭 멈춤) |
| TEST FAIL timeout tb_core | 1 ms 시간 제한 | timeout_proc (50 ms, 시험이 늘어 늘림) |
| (추가) | 정확히 833클럭째 done, 읽기 0 .. 63·쓰기 256 .. 266 순서, 출력 포트 값 | `run_once`, `bram_model_proc`, `check_window` |
| (추가) | 처리 중 start 무시, start를 계속 1로 둔 연속 처리, 리셋 뒤 재시작 | TC3, TC4, TC5 |
| (추가) | done 한 클럭, busy 833클럭 유지 | SVA A1, A3 |

결과 영역은 원래 TB와 같이 매번 `DEADBEEF`로 채웁니다. BRAM 모델과 클럭은 원래 TB와 같습니다(읽기는 다음 클럭에 데이터, 10 ns, 확인은 하강 에지). 미대응 항목 : 없음.

## tb_core_equivalence.sv → fourier/tb/equivalence/tb_vibration_core_equivalence.sv

| 원래 검사 | 내용 | 새 위치 |
|---|---|---|
| TC1 … mismatch | 20개 입력을 처리하며 VHDL과 Verilog 참조의 모든 출력을 매 클럭 비교 | 2단계 : SystemVerilog를 더한 세 판을 매 클럭 400,000클럭 비교, 입력은 무작위·±최대·작은 진폭·상수 |
| TC2 … mismatch | 처리 중 리셋 한 번 뒤 비교 | 2단계 : 처리 중 리셋 254번(FFT·NPU·결과 기록 구간 각각 1번 이상 필수) |
| missing input | 입력 자료에 X 없음 | 해당 없음 (무작위 입력을 TB가 만듦) |
| core timeout | 시간 제한 | 해당 없음 (고정 클럭 수만큼 돌고 끝남) |
| (추가) | 리셋 전 출력 비교 | 1단계 (차이 두 가지는 기록 뒤 제외, 회귀 기록 참고) |

미대응 항목 : 없음.

## tb_spi.sv → fourier/tb/unit/tb_mpu_reg_spi.sv

`fourier/tb_vhdl/tb_spi.sv`는 Verilog 참조 TB `reference/verilog_2026-09/tb/tb_spi.v`를 옮긴 것이라 두 TB의 검사가 같습니다. 원래 TB에는 SPI 동등성 TB가 없었고, 새로 `fourier/tb/equivalence/tb_mpu_reg_spi_equivalence.sv`를 만들었습니다.

| 원래 검사 (실패 문구) | 내용 | 새 위치 |
|---|---|---|
| TEST FAIL SPI framing | done 뒤 SCLK 상승 수 = frame 비트(16·24), cs_n 1, SCLK 0 | `check_frame` "SPI framing", SVA A2 |
| TEST FAIL SPI single byte | 16비트 frame = {rd, addr, wdata}, rdata = 응답 하위 바이트 | `check_frame` "frame bits", "read byte" |
| TEST FAIL SPI two-byte order | 24비트 frame = {rd, addr, 0}, rdata16 = 응답 16비트 | `check_frame` "frame bits", "two-byte order" |
| TEST FAIL SPI abort | 전송 중 리셋, 2클럭 뒤 cs_n 1·busy 0·SCLK 0 | TC5 (리셋 4곳, 모든 출력 0, 100클럭 멈춤, 다시 전송) |
| TEST FAIL timeout tb_spi | 100 µs 시간 제한 | timeout_proc (20 ms, 시험이 늘어 늘림) |
| (추가) | start 수락부터 정확히 2 × frame 비트 × 반주기 클럭째 done | `transfer`, SVA A7 |
| (추가) | SCLK 반주기 길이, 쉬는 동안 SCLK 0, SCLK high 동안 MOSI 유지(mode 0), cs_n = !busy, done 한 클럭 | SVA A1 ~ A6 |
| (추가) | 1바이트 전송은 rdata16을 바꾸지 않음 | `check_frame` "one-byte transfer changed rdata16" |
| (추가) | 처리 중 start와 입력 변경 무시, start를 계속 1로 둔 연속 전송 | TC3, TC4 |
| (추가) | 무작위 전송 300번, 분주 함수(올림, 최소 1) | TC6, TC7 |
| (추가) | Verilog 참조·VHDL과 분주 설정 5가지로 매 클럭 비교 | `fourier/tb/equivalence/tb_mpu_reg_spi_equivalence.sv` |

센서 모델과 클럭은 원래 TB와 같습니다(100 MHz, SPI 5 MHz로 반주기 10클럭, 응답 0x81FE, WHO_AM_I 0x75·PWR_MGMT_1 0x6B·ACCEL_XOUT_H 0x3B). 원래 TB는 start 수락 뒤 16번째 클럭에 리셋을 넣었고(첫 SCLK high 구간), TC5의 두 번째 시점 `HALF_DIV + 5`(15번째 클럭)가 같은 구간입니다. 미대응 항목 : 없음.

## tb_axi.sv → fourier/tb/unit/tb_axi_vibration_top.sv

`fourier/tb_vhdl/tb_axi.sv`는 Verilog 참조 TB `reference/verilog_2026-09/tb/tb_axi.v`를 이름 연결과 긴 이름으로 다시 쓴 것이라 검사 순서·값·실패 문구가 같습니다. 원래 TB에는 AXI 동등성 TB가 없었고, 새로 `fourier/tb/equivalence/tb_axi_vibration_top_equivalence.sv`를 만들었습니다. 새 TB는 원래 검사를 TC2에 같은 순서로 두고, 실패 문구 앞에 "TC2"를 붙입니다.

| 원래 검사 (실패 문구) | 내용 | 새 위치 |
|---|---|---|
| TEST FAIL missing AXI input | `samples.mem` 첫 창 64개에 X 없음 | stim_proc 시작 (같은 문구) |
| TEST FAIL AXI B | B가 3클럭 동안 유지되고 bresp가 기대값 | `take_b` "AXI B", SVA A1 |
| TEST FAIL AXI R | R이 3클럭 동안 rdata·rresp 유지 | `axi_read` "AXI R", SVA A2 |
| TEST FAIL zero WSTRB | strobe 0인 start는 무시(상태 000) | TC2 "zero WSTRB" |
| (원래 TB의 0x003 쓰기·0x002 읽기) | 정렬 안 된 주소는 SLVERR | TC2 "unaligned write"·"unaligned read" (bresp·rresp 확인) |
| TEST FAIL busy start reject | 처리 중 start는 SLVERR, 상태 101 | TC2 "busy start reject" |
| TEST FAIL sticky status | done 뒤 상태 110 | TC2 "sticky status" |
| TEST FAIL AXI feature | FEATURE_0 = BRAM word 256 | TC2 "AXI feature", TC3 (특징 4개 모두와 Golden 값) |
| TEST FAIL AXI signed logit | LOGIT_0 = BRAM word 264 | TC2 "AXI signed logit", TC3 (logit 2개, 부호 확장) |
| TEST FAIL clear | clear 뒤 상태 000, irq 0 | TC2 "clear", "clear irq" |
| (원래 TB의 두 번째 SPI 명령) | 전송 중 SPI 명령은 SLVERR | TC2 "SPI command while busy" |
| TEST FAIL SPI status | done까지 읽고 [16:0] = 0 | TC2 "SPI status" |
| TEST FAIL AXI heartbeat | HEARTBEAT 쓰기 한 번에 펄스 한 번 | TC2 "AXI heartbeat", SVA A4 |
| TEST FAIL AXI safety telemetry | 0x04C = 0x1234_0B02 | TC2 (같은 문구) |
| TEST FAIL kp_gain reset default, ki_gain reset default, control2 reset default | 58982, 3932, 0x2 | TC2 (같은 문구), TC1 (리셋 중 포트 값) |
| TEST FAIL kp_gain write, ki_gain write, open_loop_duty write | 쓴 값을 읽고 포트에도 나옴 | TC2 (같은 문구, 포트는 "port") |
| TEST FAIL control2 write (open_loop on, anti-windup off) | 0x1 쓰기 뒤 포트 1·0 | TC2 (같은 문구) |
| TEST FAIL quad status, quad position, quad illegal count | 0xF, 12345, 7 | TC2 (같은 문구), TC4 (다른 입력 값으로 비트 배치) |
| TEST FAIL quad position write value, quad position write pulse did not clear | 값 2,147,483,646, B 뒤 펄스 0 | TC2 (같은 문구), SVA A4 |
| TEST FAIL timeout tb_axi | 2 ms 시간 제한 | timeout_proc (5 ms, 시험이 늘어 늘림) |
| (추가) | 리셋 중·리셋 뒤 포트 값 | TC1, SVA A6 |
| (추가) | 클래스·클럭 수 833·NPU 18, class_valid 스트림, 입력 word 보존 | TC3 |
| (추가) | 모든 읽기 레지스터의 비트 배치, 없는 주소 9개·쓰기 전용 주소 읽기 SLVERR와 데이터 0 | TC4, SVA A9 |
| (추가) | 레지스터마다 strobe 규칙, 이득 필드 폭·부호, 읽기 전용 20개·없는 주소 9개 쓰기 SLVERR와 부작용 없음 | TC5 |
| (추가) | AW·W 동시, B·R을 25클럭 붙잡기, 대기 중 새 요청 받지 않음, 같은 클럭 읽기·쓰기 | TC6, SVA A3 |
| (추가) | SPI frame 비트와 읽은 값(1바이트·2바이트·쓰기), 전송 중 busy, 명령 아닌 쓰기 | TC7 |
| (추가) | clear+start, 처리 중 clear, error 뒤 start | TC8 |
| (추가) | 코어·SPI 동작과 B·R 대기 중 리셋 | TC9 |
| (추가) | start 펄스 클럭의 상태 읽기, 코어 done·SPI done 클럭의 쓰기 | TC10 |
| (추가) | 쓰기·읽기 지연, 응답 코드, BRAM byte 주소, m_bram_clk = aclk | SVA A7, A8, A10, A11, bram_clock_proc |
| (추가) | Verilog 참조·VHDL과 SPI 설정 2가지로 매 클럭 비교 | `fourier/tb/equivalence/tb_axi_vibration_top_equivalence.sv` |

클럭과 순서는 원래 TB와 같습니다(100 MHz, 하강 에지 4번 뒤 리셋 해제, AW 먼저면 2클럭 뒤 W, W 먼저면 3클럭 뒤 AW, B·R을 3클럭 붙잡고 확인). 상태 입력도 원래 TB의 고정값으로 시작하고, TC4에서만 바꿉니다. 미대응 항목 : 없음.

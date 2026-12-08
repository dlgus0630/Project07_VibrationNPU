# 보유 장비 기준 개발 로드맵

Basys3의 직접 설계 CPU와 가속기 SoC를 현재 구현 목표로 둡니다. 개발 PC는 Vivado 합성·배치배선과 SystemVerilog 검증에 사용합니다. STM32F411과 Raspberry Pi 4는 Basys3의 CPU·가속기 단독 검증이 끝난 뒤 연결합니다. Milestone 0 분석, M1 결과와 기존 Zybo 실물 시연·검증 기록은 각 빌드에 귀속됩니다.

## 단계와 종료 조건

| 단계 | 구성 | 종료 조건 |
|---|---|---|
| M0–M1 · 기준선 | 기존 분석, 동기식 BRAM, RV32I 멀티사이클 CPU | 기존 증거 보존. M1 단위 TB 6개, ISA 프로그램 17개 및 개별 합성 결과 확보. |
| M2 · CPU 파이프라인 | 동기식 IF와 LSU 계약을 사용하는 RV32I IF/ID/EX/MEM/WB | 기존 M1 trace의 PC·GPR·store·예외를 독립 모델과 비교. EX/MEM·MEM/WB forwarding 우선순위, load-use bubble, fetch 응답 폐기, MEM wait/redirect 우선순위, wrong-path store를 SVA와 scoreboard로 확인. |
| M3 · RV32IM와 예외 | `MUL/MULH/MULHSU/MULHU`, `DIV/DIVU/REM/REMU` 및 명시적으로 정한 M-mode CSR·IRQ 범위 | M 확장 8개와 0 나눗셈·signed overflow 검증. CSR 명령과 `mret`, timer/external IRQ를 단독·동시 발생 시험. 대기 중 load/store·긴 M 연산·예외와 IRQ가 겹칠 때 정확한 복귀 PC 및 side effect를 확인. |
| M4 · Basys3 CPU 단독 | BRAM 부팅, RV32IM/ILP32 C 실행, UART·ILA, 카운터 | PC에서 UART 부팅 메시지와 자동 판정, ILA 캡처, post-route 타이밍·자원 확인. |
| M5 · AXI4-Lite SoC | CPU master, 기존 가속기 slave, UART/카운터/IRQ MMIO, dual-port BRAM | AW/W 독립 수락, WSTRB, read/write backpressure, 오류·reset, 주소·트랜잭션 소유권을 단위 시험 뒤 통합 검증. |
| M6–M7 · Basys3 단독 출시 기준 | FFT64/INT8 NPU, PI/PWM/Watchdog, 실측 Replay, UART/ILA | 기존 골든과 11개 결과를 대조. 정상·경고·제한·정지·재arm 및 입력 단절을 확인. CPU SW와 PL 가속 경로의 동일 입력 benchmark 및 보드 타이밍·자원·CPI/IPC 수집. STM32·Pi 연결을 시작할 수 있는 기준. |
| P · 메모리 확장 | I-cache, D-cache, DMA, AXI4 burst 경로 | cache 단독 빌드와 DMA/AXI4 단독 빌드부터 검증합니다. 각각의 board build를 보존하고 자원·타이밍·성능을 확인한 경우 조합합니다. STM32와 Pi 연동의 선행 조건은 M7입니다. |
| H1 · Pi Host | Raspberry Pi OS, USB-UART 및 Python 회귀 | PC에서 통과한 프로토콜을 Pi에서도 시험. 파일 기록, 재시도, 누락 판정, 재현 가능한 보고서 생성. |
| H2 · STM32 I/O | SPI slave 레지스터 에뮬레이션, PWM capture 및 A/B 출력 단독 확인 | 모델·리비전·핀·DMA·전압 확인 후 배선. 명령 바이트에서 응답 바이트까지, PWM 입력과 출력 A/B 타이밍을 검증. |
| H3 · 폐루프 HIL | Basys3 제어기와 STM32 가상 plant의 실시간 루프, Pi 시험 관리 | 부하 계단, 센서 timeout·오류, encoder 탈락, watchdog·재arm을 기록. plant tick overrun 및 로그 누락 수집, 시나리오별 예상 결과 비교. |
| 선택 · 이식과 Linux | Zybo Z7-20 보드 래퍼, Pi Linux Device Driver | 이식은 장비 확보 시 별도로 검증. Pi에서 별도 커널 인터페이스가 필요한 장치 실험이 있을 때 드라이버를 개발. 기본 USB-UART 회귀는 사용자 공간 Python을 사용. |

## Basys3 구성별 범위

- **CPU·가속기 기준 빌드**는 RV32IM, M-mode trap/IRQ, 동기식 BRAM, AXI4-Lite, FFT64/NPU 및 PI/PWM/Watchdog를 대상으로 합니다. 기존 VHDL 포트와 Q 포맷, 공유 BRAM의 주소·read latency·결과 기록 규약을 보존합니다. M3에서는 `mstatus/mie/mip/mtvec/mepc/mcause/mtval` 등 구현할 CSR과 비트별 정책을 표로 정합니다. IRQ는 명령 경계를 기준으로 메모리 부작용과 우선순위를 정하고, 타이머 및 단일 외부 pending/enable부터 연결합니다. 실제 지원 표에 맞춰 `rv32im_zicsr/ilp32` ELF를 검사합니다.
- **Cache 비교 빌드**는 작은 direct-mapped I/D cache를 시작점으로 삼습니다. MMIO·공유 프레임 창은 uncached로 지정합니다. D-cache는 write-through부터 시작해 dirty eviction 부담을 줄입니다. miss/refill, conflict, byte store, reset, 오류 응답, 캐시 켜짐/꺼짐을 검증합니다. 쓰기 가능한 실행 메모리와 `FENCE.I`는 지원·부재를 별도 기록합니다.
- **DMA 비교 빌드**는 AXI4-Lite 설정/상태/IRQ와 AXI4 burst 데이터 경로를 분리합니다. 로컬 BRAM 사이의 정렬된 32비트 INCR 전송과 단일 outstanding부터 구현합니다. 4 KiB 경계 분할, `RLAST/WLAST`, backpressure, 응답 오류와 CPU 접근 경합을 확인합니다. 미지원 burst·ID·크기·정렬 계약을 문서화합니다. DMA 목적지는 CPU uncached 영역으로 지정하고 완료/오류 응답 전에 소유권을 넘기지 않습니다. 기존 FFT/NPU의 native BRAM 포트는 유지합니다.
- **물리 한계.** Basys3는 LUT 20,800개, FF 41,600개, BRAM36 환산 50타일, DSP 90개입니다. 보드상 DDR 없이 BRAM 기반으로 구성합니다. M1의 16 KiB 메모리는 개별 합성에서 4타일을 사용했으므로 같은 깊이의 IMEM/DMEM 두 개는 초기 용량 예산상 8타일입니다. ILA·재생 메모리·cache line·DMA 버퍼는 별도로 예산을 잡습니다. 기존 별도 ILA 시연만으로도 BRAM36 환산 23.5타일을 사용한 기록이 있으므로, 빌드별로 관측 신호와 깊이를 정합니다. 최종 통합 자원 및 Fmax는 새로운 배치배선 결과로 결정합니다.

## STM32F411 HIL 인터페이스

| 연결 | Basys3 | STM32F411 |
|---|---|---|
| SPI | Master, `CS_n/SCLK/MOSI` 출력과 `MISO` 입력 | Slave, MPU-6500 레지스터 응답. 같은 샘플에서 X축 상·하위 바이트를 고정. |
| PWM | 기존 제어기의 PWM 출력. 방향·활성 상태는 해당 시나리오에 필요할 때 전달. | Timer Input Capture로 주기 및 HIGH 폭 계측. 에지 없는 0%/100%와 timeout을 구분. |
| Encoder A/B | 기존 엔코더 입력과 속도 추정기 | 타이머 기반 90° 위상차, 방향 변경과 누락/정지 패턴 출력. |
| GND/전압 | Pmod와 보드 전원·I/O 기준 확인 | 실제 모듈의 VDD·헤더·출력 레벨을 확인한 뒤 공통 GND 연결. |

1. **보드 식별이 먼저입니다.** 현재 보유 보드의 세부 모델과 리비전은 확인 대기입니다. 실크 인쇄 모델명·리비전·MCU 전체 마킹으로 회로도와 핀표를 확보합니다. SPI NSS/SCK/MOSI/MISO의 AF·3.3 V 호환성, Timer 두 구성의 채널과 tick, DMA stream/channel 충돌, SWD·USB 핀 점유 및 프로그래밍 경로를 확인한 뒤 핀 표와 배선을 작성합니다.
2. **SPI 최소 호환.** 기존 VHDL은 SCLK idle-low·상승 에지 수신, 기본 1 MHz, CS 한 번에 16/24클럭을 사용합니다. 기존 펌웨어가 읽는 `WHO_AM_I(0x75)=0x70`, 설정 쓰기/read-back, `INT_STATUS(0x3A)`의 ready 상태, `ACCEL_XOUT_H/L(0x3B/0x3C)`를 우선 재현합니다. 사용 프로파일의 샘플 주기·타임아웃은 데이터와 펌웨어에 맞춥니다. 16/24클럭은 바이트 사이 대기를 제공하지 않으므로, 첫 명령 바이트를 받은 뒤 다음 바이트 첫 비트의 송신 준비 시간이 위험점입니다. DMA 사전 준비와 짧은 RX 처리 경로로 시작해 ILA/타임스탬프로 확인합니다. 부족하면 확장 빌드에서 SCLK를 낮춰 확인하고, 여전히 요구를 못 맞추면 진단용 inter-byte 간격을 두고 호환 범위를 따로 기록합니다. V1 RTL과 증거는 그대로 보존합니다.
3. **가상 폐루프.** STM32 타이머가 고정 시간 간격으로 PWM 듀티를 읽고 가상 속도·부하 상태를 갱신합니다. 모델 속도로 A/B 에지를 생성해 FPGA의 엔코더·PI에 되먹임합니다. 초기에 FFT/NPU에 넣는 실측 Replay와 가상 속도에 따라 발생시키는 합성 센서값은 각 시나리오에서 출처를 기록합니다. DMA는 가능한 SPI 전송과 PWM 캡처에, 인터럽트는 plant tick·전송 종료·오류에 배치하고 deadline miss를 셉니다. 이 결과는 **가상 plant 기반 HIL**이며 기록 라벨은 실물 모터 및 센서 실측 기록과 분리합니다.

## Raspberry Pi Host와 검증

- Raspberry Pi 4의 64GB 저장장치에는 원본 UART 로그, 시나리오와 seed, 비트스트림·ELF·데이터셋/Golden 해시, ILA 내보내기 및 요약 결과를 실행 ID로 저장합니다. CPU ISA 골든은 기존 독립 Python 모델을 사용합니다. NPU는 기존 C/MATLAB 골든과 확정 벡터를 사용하고 필요하면 호스트에서 독립 계산으로 대조합니다.
- USB-UART는 실행 제어·결과 수집용입니다. 예를 들어 115200 baud/8N1은 UART 선로상 최대 약 11.52 kB/s이므로 프레임 sequence·길이·CRC, 로그 압축 또는 저율 요약을 설계합니다. 유실된 필수 프레임은 FAIL 또는 시험 오류로 처리합니다. Pi의 monotonic timestamp와 FPGA/MCU tick을 구분합니다. 모터 모델 갱신 주기는 STM32가 담당하고, CPI·IPC·가속기 지연은 FPGA 카운터를 기준으로 보고합니다. Basys3의 내장 USB-UART와 USB-JTAG는 같은 J4 커넥터를 사용합니다. Pi 직결 UART 회귀와 PC 직결 ILA 캡처를 각각 수행합니다. 동일 실행에 UART와 ILA가 필요하면 J4를 PC에 연결하고 PC에서 수집한 두 로그를 실행 ID와 함께 Pi로 전달합니다.
- **검증 경로.** M2–M3까지 self-checking SV 단위 TB + SVA + Python ISA scoreboard를 유지합니다. 버스가 안정되면 UVM 1.2 AXI agent와 독립 scoreboard를 추가하고 ordering, error, backpressure, reset 교차를 수집합니다. Cache/DMA 자극은 안정된 agent를 재사용합니다. UVM이 커버하는 시험과 Pi가 수행하는 보드 회귀는 실행 단계와 증거 형식이 다릅니다. 각 빌드에서 실제 실행한 시험 및 사용 가능한 coverage만 보고합니다. 개발 PC의 XSim 2024.2에서는 UVM 1.2 최소 테스트를 컴파일하고 실행해 오류·치명 오류 0건을 확인했습니다.

## 기준 문서

- [Digilent Basys3 회로 기능과 자원](https://digilent.com/reference/_media/reference/programmable-logic/basys-3/basys3_rm.pdf)
- [ST STM32F411 데이터시트·RM0383·errata](https://www.st.com/en/microcontrollers-microprocessors/stm32f411/documentation.html)
- [TDK MPU-6500 자료](https://www.invensense.tdk.com/en-us/products/inertial-sensors/mpu-6500)
- [RISC-V M 확장](https://docs.riscv.org/reference/isa/v20240411/unpriv/m-st-ext.html) · [Machine-level ISA](https://docs.riscv.org/reference/isa/priv/machine.html)
- [Arm AMBA AXI 명세](https://developer.arm.com/documentation/ihi0022/latest/)
- [Vivado 2024.2 XSim UVM 지원](https://docs.amd.com/r/2024.2-English/ug900-vivado-logic-simulation/Universal-Verification-Methodology-UVM-Support)
- [Raspberry Pi OS](https://www.raspberrypi.com/documentation/computers/os.html) · [Linux USB Serial](https://docs.kernel.org/usb/usb-serial.html)

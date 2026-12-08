# Custom RV32I SoC 요구사항

현재 최종 대상은 Basys3입니다. Zybo Z7-20에서는 보드 래퍼를 분리해 이식성을 확보합니다. 개발·시험 결과는 Milestone별로 기록합니다. 단계와 장비별 범위는 [개발 로드맵](ROADMAP.md)을 따릅니다.

| ID | 요구사항 | 확인 방법 |
|---|---|---|
| CPU-01 | 직접 작성한 RV32I 정수 코어. ALU, immediate, decode, 32×32 register file 및 x0, PC, load/store, branch/jump를 구현합니다. | 단위 TB와 독립 ISA scoreboard |
| CPU-02 | RV32I의 FENCE는 직렬 접근 순서를 보존합니다. ECALL/EBREAK, illegal, misaligned, access error를 원인·PC와 함께 정밀하게 보고합니다. | 경계 명령·예외·부작용 시험 |
| MEM-01 | Little-endian 동기식 BRAM, 별도 IF/LSU 포트, byte enable, 응답 지연 및 backpressure를 처리합니다. | LSU·BRAM 단위 TB, 지연 주입 |
| PIPE-01 | IF/ID/EX/MEM/WB, forwarding, load-use stall, flush, 응답 대기, wrong-path 부작용 방지를 구현합니다. | trace scoreboard, hazard 및 reset 교차 시험 |
| BUS-01 | CPU MMIO와 AXI4-Lite slave를 단일 outstanding master로 연결합니다. AW/W 독립 수락 및 오류를 처리합니다. | 오류·tracking·backpressure TB와 SVA |
| SYS-01 | 기존 FFT/NPU·PI·PWM·watchdog를 재사용하고 저장 실측 프레임의 11개 결과를 비교합니다. | Basys3 UART/ILA와 Golden 비교 |
| SYS-02 | RV32I/ILP32 베어메탈 C 실행, CPI/IPC·지연·Fmax·타이밍·자원 보고를 제공합니다. | ELF 검사·UART 결과·배치배선 보고서 |
| VER-01 | V1과 별도 검증 범위, 독립 모델, 단위 검증 뒤 통합, 결과 해시를 유지합니다. | 독립 게이트와 실행 산출물 |
| CPU-03 | RV32I 파이프라인 이후 M 확장 8개와 명시한 M-mode CSR·timer/external IRQ 지원을 추가합니다. | 명령어 scoreboard, IRQ 정밀성 및 복귀 시험 |
| MEM-02 | 구성별 I/D cache, DMA와 AXI4 burst 경로를 추가합니다. 공유 BRAM 및 MMIO에 대한 uncached/소유권 정책을 정의합니다. | 개별 빌드의 hit/miss, DMA/AXI 오류·경합 및 보드 검증 |
| HIL-01 | Basys3 CPU·가속기 단독 검증 이후 STM32 SPI 에뮬레이션, PWM capture, 가상 plant, encoder A/B를 사용합니다. 보드 모델과 타이밍·전압·핀을 먼저 확인합니다. | 가상 폐루프·부하/센서 오류 시나리오 및 deadline 집계 |
| HOST-01 | Pi에서 USB-UART 회귀, 독립 골든 비교, 데이터·성능 수집, 결과 보고를 실행합니다. | 실행 ID 기반 로그·시험 결과·자동 재현 |
| VER-02 | SV/SVA 회귀를 유지하며 버스 단계에서 UVM agent·scoreboard를 추가합니다. | 모듈별 시험, AXI 시나리오 및 지원 도구 coverage |

M1의 실행 환경은 단일 hart의 정지형 예외 모델입니다. reset까지 원인과 PC를 유지합니다. trap handler, privilege, interrupt, CSR와 M 확장은 M1 실행 범위 밖이며 M3에서 정의한 항목부터 추가합니다. A/F/D/C는 현재 개발 범위 밖입니다. M1의 retire trace는 PC, instruction, 실제 GPR write 및 실제 store transaction을 기록합니다. trap 이벤트에는 부작용 없이 원인과 PC를 기록합니다. FENCE는 M1에서 앞선 요청이 모두 응답된 뒤 retire 됩니다. FENCE.I는 별도 확장입니다.

V1 입력에서 신규 하위 트리만 제외합니다. 기존 V1 소스와 증거는 기준 커밋의 worktree에 보존합니다. M1 검증 입력은 신규 검증 스크립트·RTL·TB·Golden 모델이며, VHDL 통합 시 재사용한 파일을 새 suite에 명시합니다.

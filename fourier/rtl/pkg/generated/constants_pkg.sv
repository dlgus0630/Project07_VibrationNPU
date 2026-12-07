//------------------------------------------------------------
// constants_pkg : 설계·시험 코드·펌웨어·Python이 함께 쓰는 상수
// 생성 파일 : 직접 고치지 말 것. config/constants.json을 고친 뒤 python3 tools/generate_constants.py 를 실행한다.
// 원본 : config/constants.json (SHA-256 4b5e6826e44bfa3a3d5cdceac0d099a8d60d5f9f8e642af7b93137477fb7aaa1)
//------------------------------------------------------------
`timescale 1ns/1ps
package constants_pkg;

    // system : PL 클럭, AXI4-Lite 버스, PS 주소 공간
    localparam int unsigned CLK_HZ = 100000000;                      // PL 클럭 FCLK_CLK0 (Hz)
    localparam int unsigned AXI_ADDR_W = 12;                         // AXI4-Lite 주소 폭
    localparam int unsigned AXI_DATA_W = 32;                         // AXI4-Lite 데이터 폭
    localparam int unsigned AXI_STRB_W = 4;                          // AXI4-Lite write strobe 폭
    localparam int unsigned AXI_RESP_W = 2;                          // AXI 응답 폭
    localparam int unsigned AXI_RESP_OKAY = 0;                       // AXI 응답 OKAY
    localparam int unsigned AXI_RESP_SLVERR = 2;                     // AXI 응답 SLVERR
    localparam int unsigned CONTROL_BASE_ADDRESS = 32'h43C00000;     // 제어 레지스터(axi_vibration_top) 기준 주소
    localparam int unsigned SAMPLE_RAM_BASE_ADDRESS = 32'h40000000;  // 입력·결과 BRAM 기준 주소 (PS 포트 A)
    localparam int unsigned SAMPLE_RAM_BYTES = 32'h00001000;         // BRAM 크기 (byte)

    // accel : FFT 특징 추출과 NPU의 구조, 클럭 수 계약
    localparam int unsigned FFT_POINTS = 64;        // 한 창의 샘플 수
    localparam int unsigned FEATURE_BANDS = 4;      // 특징 대역 수
    localparam int unsigned FEATURE_FIRST_BIN = 1;  // 특징에 쓰는 첫 bin (DC 제외)
    localparam int unsigned BAND0_LAST_BIN = 6;     // 대역 0 : bin 1 .. 6
    localparam int unsigned BAND1_LAST_BIN = 12;    // 대역 1 : bin 7 .. 12
    localparam int unsigned BAND2_LAST_BIN = 20;    // 대역 2 : bin 13 .. 20, 대역 3 : bin 21 .. 31
    localparam int unsigned FEATURE_SHIFT = 5;      // 대역 합을 특징으로 줄이는 오른쪽 시프트
    localparam int unsigned NPU_INPUTS = 4;         // NPU 입력 수 = 특징 대역 수
    localparam int unsigned NPU_HIDDEN = 4;         // 은닉 뉴런 수 (ReLU)
    localparam int unsigned NPU_OUTPUTS = 2;        // 출력 logit 수
    localparam int unsigned NPU_PE_COUNT = 2;       // 한 group에서 함께 계산하는 뉴런 수 (PE 수)
    localparam int unsigned FFT_LATENCY = 800;      // FFT start 수락부터 done까지 클럭 : 입력 3 × 64 + butterfly 3 × 32 × 6단 + 특징 누적 31 + 마무리 1
    localparam int unsigned NPU_LATENCY = 18;       // NPU start 수락부터 done까지 클럭 : group 3개 × (초기화 1 + MAC 4 + 정리 1)
    localparam int unsigned CORE_LATENCY = 833;     // 가속기 코어 start 수락부터 done까지 클럭 : FFT 시작 1 + FFT + 특징 저장 1 + NPU 시작 1 + NPU + 결과 저장 1 + 결과 기록

    // bram : 입력·결과 BRAM 배치 (word 주소, DESIGN.md BRAM 절)
    localparam int unsigned BRAM_DATA_W = 32;         // BRAM word 폭
    localparam int unsigned BRAM_WE_W = 4;            // BRAM byte write enable 폭
    localparam int unsigned BRAM_ADDR_W = 10;         // BRAM word 주소 폭 (가속기 포트 B)
    localparam int unsigned BRAM_INPUT_WORD = 0;      // 입력 샘플 첫 word (하위 16비트 signed)
    localparam int unsigned BRAM_INPUT_WORDS = 64;    // 입력 샘플 word 수
    localparam int unsigned BRAM_RESULT_WORD = 256;   // 결과 영역 첫 word
    localparam int unsigned BRAM_FEATURE_WORD = 256;  // 특징 word 256 .. 259 (0 확장)
    localparam int unsigned BRAM_HIDDEN_WORD = 260;   // 은닉층 word 260 .. 263 (0 확장)
    localparam int unsigned BRAM_LOGIT_WORD = 264;    // logit word 264 .. 265 (부호 확장)
    localparam int unsigned BRAM_CLASS_WORD = 266;    // class word 266 (bit 0)
    localparam int unsigned BRAM_RESULT_WORDS = 11;   // 결과 word 수

    // registers : AXI4-Lite 레지스터 주소 (offset, byte 주소). access : r 읽기, w 쓰기, rw 둘 다. 표에 없는 주소는 SLVERR
    localparam logic [AXI_ADDR_W-1:0] REG_CONTROL = 'h000;          // rw : bit 0 start, bit 1 done·error 지움. 읽으면 0
    localparam logic [AXI_ADDR_W-1:0] REG_STATUS = 'h004;           // r : STATUS_* 비트
    localparam logic [AXI_ADDR_W-1:0] REG_CLASS = 'h008;            // r : 마지막 class (bit 0)
    localparam logic [AXI_ADDR_W-1:0] REG_TOTAL_CYCLES = 'h00C;     // r : 가속기 코어 처리 클럭 수
    localparam logic [AXI_ADDR_W-1:0] REG_NPU_CYCLES = 'h010;       // r : NPU 처리 클럭 수
    localparam logic [AXI_ADDR_W-1:0] REG_FEATURE_0 = 'h020;        // r : 특징 0 (0 확장)
    localparam logic [AXI_ADDR_W-1:0] REG_FEATURE_1 = 'h024;        // r : 특징 1 (0 확장)
    localparam logic [AXI_ADDR_W-1:0] REG_FEATURE_2 = 'h028;        // r : 특징 2 (0 확장)
    localparam logic [AXI_ADDR_W-1:0] REG_FEATURE_3 = 'h02C;        // r : 특징 3 (0 확장)
    localparam logic [AXI_ADDR_W-1:0] REG_LOGIT_0 = 'h030;          // r : logit 0 (부호 확장)
    localparam logic [AXI_ADDR_W-1:0] REG_LOGIT_1 = 'h034;          // r : logit 1 (부호 확장)
    localparam logic [AXI_ADDR_W-1:0] REG_SPI_COMMAND = 'h040;      // w : SPI_COMMAND_* 비트. 4바이트 쓰기만
    localparam logic [AXI_ADDR_W-1:0] REG_SPI_STATUS = 'h044;       // r : SPI_STATUS_* 비트
    localparam logic [AXI_ADDR_W-1:0] REG_HEARTBEAT = 'h048;        // rw : bit 0을 쓰면 heartbeat 한 클럭. 읽으면 0
    localparam logic [AXI_ADDR_W-1:0] REG_SAFETY_DETAIL = 'h04C;    // r : SAFETY_* 필드
    localparam logic [AXI_ADDR_W-1:0] REG_SPEED_REFERENCE = 'h050;  // r : 목표 속도 (DUTY_VALUE 폭)
    localparam logic [AXI_ADDR_W-1:0] REG_SPEED_MEASURED = 'h054;   // r : 측정 속도 (DUTY_VALUE 폭)
    localparam logic [AXI_ADDR_W-1:0] REG_MOTOR_DUTY = 'h058;       // r : PI가 요청한 duty (DUTY_VALUE 폭)
    localparam logic [AXI_ADDR_W-1:0] REG_PID_INTEGRAL = 'h05C;     // r : PI 적분값 (signed 32비트)
    localparam logic [AXI_ADDR_W-1:0] REG_MOTOR_ARMED = 'h060;      // r : 모터 arm 상태 (bit 0)
    localparam logic [AXI_ADDR_W-1:0] REG_WATCHDOG_COUNT = 'h064;   // r : watchdog 카운터
    localparam logic [AXI_ADDR_W-1:0] REG_CONTROL_2 = 'h068;        // rw : CONTROL_2_* 비트
    localparam logic [AXI_ADDR_W-1:0] REG_OPEN_LOOP_DUTY = 'h06C;   // rw : 개루프 duty (DUTY_VALUE 폭)
    localparam logic [AXI_ADDR_W-1:0] REG_KP_GAIN = 'h070;          // rw : PI 비례 이득 (signed GAIN 폭). 4바이트 쓰기만
    localparam logic [AXI_ADDR_W-1:0] REG_KI_GAIN = 'h074;          // rw : PI 적분 이득 (signed GAIN 폭). 4바이트 쓰기만
    localparam logic [AXI_ADDR_W-1:0] REG_QUAD_STATUS = 'h078;      // r : QUAD_* 비트
    localparam logic [AXI_ADDR_W-1:0] REG_QUAD_POSITION = 'h07C;    // rw : 엔코더 위치 (signed 32비트). 4바이트 쓰기는 위치를 새로 정함
    localparam logic [AXI_ADDR_W-1:0] REG_QUAD_ILLEGAL = 'h080;     // r : 엔코더 잘못된 전이 수 (QUAD_ILLEGAL_COUNT 필드)

    // register_bits : 레지스터 안의 비트와 필드
    localparam int unsigned CONTROL_START_BIT = 0;           // REG_CONTROL : 처리 시작
    localparam int unsigned CONTROL_CLEAR_BIT = 1;           // REG_CONTROL : done·error 지움
    localparam int unsigned STATUS_BUSY_BIT = 0;             // REG_STATUS : 처리 중 (start 접수 포함)
    localparam int unsigned STATUS_DONE_BIT = 1;             // REG_STATUS : 처리 끝 (지울 때까지 유지, irq)
    localparam int unsigned STATUS_ERROR_BIT = 2;            // REG_STATUS : 처리 중 start
    localparam int unsigned STATUS_LATCHED_BIT = 3;          // REG_STATUS : 모터 차단 래치
    localparam int unsigned STATUS_WARNING_BIT = 4;          // REG_STATUS : 모터 경고
    localparam int unsigned STATUS_DERATED_BIT = 5;          // REG_STATUS : 모터 출력 제한
    localparam int unsigned STATUS_WATCHDOG_BIT = 6;         // REG_STATUS : watchdog 차단
    localparam int unsigned SPI_COMMAND_START_BIT = 31;      // REG_SPI_COMMAND : 전송 시작
    localparam int unsigned SPI_COMMAND_READ_BIT = 7;        // REG_SPI_COMMAND : 읽기
    localparam int unsigned SPI_COMMAND_TWO_BYTES_BIT = 8;   // REG_SPI_COMMAND : 2바이트 읽기
    localparam int unsigned SPI_COMMAND_ADDR_LSB = 0;        // REG_SPI_COMMAND : 센서 레지스터 주소
    localparam int unsigned SPI_COMMAND_ADDR_W = 7;
    localparam int unsigned SPI_COMMAND_DATA_LSB = 16;       // REG_SPI_COMMAND : 쓰기 데이터
    localparam int unsigned SPI_COMMAND_DATA_W = 8;
    localparam int unsigned SPI_STATUS_DATA_LSB = 0;         // REG_SPI_STATUS : 읽은 값 (1바이트면 하위 8비트)
    localparam int unsigned SPI_STATUS_DATA_W = 16;
    localparam int unsigned SPI_STATUS_BUSY_BIT = 16;        // REG_SPI_STATUS : 전송 중
    localparam int unsigned SPI_STATUS_DONE_BIT = 17;        // REG_SPI_STATUS : 전송 끝 (다음 명령까지 유지)
    localparam int unsigned HEARTBEAT_KICK_BIT = 0;          // REG_HEARTBEAT : PS heartbeat
    localparam int unsigned SAFETY_CONSEC_LSB = 0;           // REG_SAFETY_DETAIL : 연속 이상 판정 수
    localparam int unsigned SAFETY_CONSEC_W = 8;
    localparam int unsigned SAFETY_WARNING_BIT = 8;          // REG_SAFETY_DETAIL : 경고
    localparam int unsigned SAFETY_DERATED_BIT = 9;          // REG_SAFETY_DETAIL : 출력 제한
    localparam int unsigned SAFETY_CAUSE_LSB = 10;           // REG_SAFETY_DETAIL : 차단 원인
    localparam int unsigned SAFETY_CAUSE_W = 2;
    localparam int unsigned SAFETY_ABNORMAL_COUNT_LSB = 16;  // REG_SAFETY_DETAIL : 이상 판정 누적 수
    localparam int unsigned SAFETY_ABNORMAL_COUNT_W = 16;
    localparam int unsigned CONTROL_2_OPEN_LOOP_BIT = 0;     // REG_CONTROL_2 : 개루프 duty 사용 (리셋 값 0)
    localparam int unsigned CONTROL_2_ANTI_WINDUP_BIT = 1;   // REG_CONTROL_2 : 적분 제한 사용 (리셋 값 1)
    localparam int unsigned DUTY_VALUE_LSB = 0;              // 속도·duty 값 필드
    localparam int unsigned DUTY_VALUE_W = 13;
    localparam int unsigned GAIN_LSB = 0;                    // PI 이득 필드 (signed)
    localparam int unsigned GAIN_W = 18;
    localparam int unsigned DEFAULT_KP = 58982;              // REG_KP_GAIN 리셋 값
    localparam int unsigned DEFAULT_KI = 3932;               // REG_KI_GAIN 리셋 값
    localparam int unsigned QUAD_DIRECTION_BIT = 0;          // REG_QUAD_STATUS : 회전 방향
    localparam int unsigned QUAD_ILLEGAL_FAULT_BIT = 1;      // REG_QUAD_STATUS : 잘못된 전이
    localparam int unsigned QUAD_TIMEOUT_FAULT_BIT = 2;      // REG_QUAD_STATUS : 채널 B 시간 초과
    localparam int unsigned QUAD_OVERFLOW_FAULT_BIT = 3;     // REG_QUAD_STATUS : 위치 넘침
    localparam int unsigned QUAD_ILLEGAL_COUNT_LSB = 0;      // REG_QUAD_ILLEGAL : 잘못된 전이 수
    localparam int unsigned QUAD_ILLEGAL_COUNT_W = 16;

endpackage : constants_pkg

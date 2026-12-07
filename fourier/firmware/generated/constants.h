/*
 * constants.h : 설계·시험 코드·펌웨어·Python이 함께 쓰는 상수
 * 생성 파일 : 직접 고치지 말 것. config/constants.json을 고친 뒤 python3 tools/generate_constants.py 를 실행한다.
 * 원본 : config/constants.json (SHA-256 4b5e6826e44bfa3a3d5cdceac0d099a8d60d5f9f8e642af7b93137477fb7aaa1)
 */
#ifndef GENERATED_CONSTANTS_H
#define GENERATED_CONSTANTS_H

/* system : PL 클럭, AXI4-Lite 버스, PS 주소 공간 */
#define CLK_HZ 100000000U                    /* PL 클럭 FCLK_CLK0 (Hz) */
#define AXI_ADDR_W 12U                       /* AXI4-Lite 주소 폭 */
#define AXI_DATA_W 32U                       /* AXI4-Lite 데이터 폭 */
#define AXI_STRB_W 4U                        /* AXI4-Lite write strobe 폭 */
#define AXI_RESP_W 2U                        /* AXI 응답 폭 */
#define AXI_RESP_OKAY 0U                     /* AXI 응답 OKAY */
#define AXI_RESP_SLVERR 2U                   /* AXI 응답 SLVERR */
#define CONTROL_BASE_ADDRESS 0x43c00000U     /* 제어 레지스터(axi_vibration_top) 기준 주소 */
#define SAMPLE_RAM_BASE_ADDRESS 0x40000000U  /* 입력·결과 BRAM 기준 주소 (PS 포트 A) */
#define SAMPLE_RAM_BYTES 0x00001000U         /* BRAM 크기 (byte) */

/* bram : 입력·결과 BRAM 배치 (word 주소, DESIGN.md BRAM 절) */
#define BRAM_DATA_W 32U         /* BRAM word 폭 */
#define BRAM_WE_W 4U            /* BRAM byte write enable 폭 */
#define BRAM_ADDR_W 10U         /* BRAM word 주소 폭 (가속기 포트 B) */
#define BRAM_INPUT_WORD 0U      /* 입력 샘플 첫 word (하위 16비트 signed) */
#define BRAM_INPUT_WORDS 64U    /* 입력 샘플 word 수 */
#define BRAM_RESULT_WORD 256U   /* 결과 영역 첫 word */
#define BRAM_FEATURE_WORD 256U  /* 특징 word 256 .. 259 (0 확장) */
#define BRAM_HIDDEN_WORD 260U   /* 은닉층 word 260 .. 263 (0 확장) */
#define BRAM_LOGIT_WORD 264U    /* logit word 264 .. 265 (부호 확장) */
#define BRAM_CLASS_WORD 266U    /* class word 266 (bit 0) */
#define BRAM_RESULT_WORDS 11U   /* 결과 word 수 */

/* registers : AXI4-Lite 레지스터 주소 (offset, byte 주소). access : r 읽기, w 쓰기, rw 둘 다. 표에 없는 주소는 SLVERR */
#define REG_CONTROL 0x000U          /* rw : bit 0 start, bit 1 done·error 지움. 읽으면 0 */
#define REG_STATUS 0x004U           /* r : STATUS_* 비트 */
#define REG_CLASS 0x008U            /* r : 마지막 class (bit 0) */
#define REG_TOTAL_CYCLES 0x00cU     /* r : 가속기 코어 처리 클럭 수 */
#define REG_NPU_CYCLES 0x010U       /* r : NPU 처리 클럭 수 */
#define REG_FEATURE_0 0x020U        /* r : 특징 0 (0 확장) */
#define REG_FEATURE_1 0x024U        /* r : 특징 1 (0 확장) */
#define REG_FEATURE_2 0x028U        /* r : 특징 2 (0 확장) */
#define REG_FEATURE_3 0x02cU        /* r : 특징 3 (0 확장) */
#define REG_LOGIT_0 0x030U          /* r : logit 0 (부호 확장) */
#define REG_LOGIT_1 0x034U          /* r : logit 1 (부호 확장) */
#define REG_SPI_COMMAND 0x040U      /* w : SPI_COMMAND_* 비트. 4바이트 쓰기만 */
#define REG_SPI_STATUS 0x044U       /* r : SPI_STATUS_* 비트 */
#define REG_HEARTBEAT 0x048U        /* rw : bit 0을 쓰면 heartbeat 한 클럭. 읽으면 0 */
#define REG_SAFETY_DETAIL 0x04cU    /* r : SAFETY_* 필드 */
#define REG_SPEED_REFERENCE 0x050U  /* r : 목표 속도 (DUTY_VALUE 폭) */
#define REG_SPEED_MEASURED 0x054U   /* r : 측정 속도 (DUTY_VALUE 폭) */
#define REG_MOTOR_DUTY 0x058U       /* r : PI가 요청한 duty (DUTY_VALUE 폭) */
#define REG_PID_INTEGRAL 0x05cU     /* r : PI 적분값 (signed 32비트) */
#define REG_MOTOR_ARMED 0x060U      /* r : 모터 arm 상태 (bit 0) */
#define REG_WATCHDOG_COUNT 0x064U   /* r : watchdog 카운터 */
#define REG_CONTROL_2 0x068U        /* rw : CONTROL_2_* 비트 */
#define REG_OPEN_LOOP_DUTY 0x06cU   /* rw : 개루프 duty (DUTY_VALUE 폭) */
#define REG_KP_GAIN 0x070U          /* rw : PI 비례 이득 (signed GAIN 폭). 4바이트 쓰기만 */
#define REG_KI_GAIN 0x074U          /* rw : PI 적분 이득 (signed GAIN 폭). 4바이트 쓰기만 */
#define REG_QUAD_STATUS 0x078U      /* r : QUAD_* 비트 */
#define REG_QUAD_POSITION 0x07cU    /* rw : 엔코더 위치 (signed 32비트). 4바이트 쓰기는 위치를 새로 정함 */
#define REG_QUAD_ILLEGAL 0x080U     /* r : 엔코더 잘못된 전이 수 (QUAD_ILLEGAL_COUNT 필드) */

/* register_bits : 레지스터 안의 비트와 필드 */
#define CONTROL_START_BIT 0U                                               /* REG_CONTROL : 처리 시작 */
#define CONTROL_START (1U << CONTROL_START_BIT)
#define CONTROL_CLEAR_BIT 1U                                               /* REG_CONTROL : done·error 지움 */
#define CONTROL_CLEAR (1U << CONTROL_CLEAR_BIT)
#define STATUS_BUSY_BIT 0U                                                 /* REG_STATUS : 처리 중 (start 접수 포함) */
#define STATUS_BUSY (1U << STATUS_BUSY_BIT)
#define STATUS_DONE_BIT 1U                                                 /* REG_STATUS : 처리 끝 (지울 때까지 유지, irq) */
#define STATUS_DONE (1U << STATUS_DONE_BIT)
#define STATUS_ERROR_BIT 2U                                                /* REG_STATUS : 처리 중 start */
#define STATUS_ERROR (1U << STATUS_ERROR_BIT)
#define STATUS_LATCHED_BIT 3U                                              /* REG_STATUS : 모터 차단 래치 */
#define STATUS_LATCHED (1U << STATUS_LATCHED_BIT)
#define STATUS_WARNING_BIT 4U                                              /* REG_STATUS : 모터 경고 */
#define STATUS_WARNING (1U << STATUS_WARNING_BIT)
#define STATUS_DERATED_BIT 5U                                              /* REG_STATUS : 모터 출력 제한 */
#define STATUS_DERATED (1U << STATUS_DERATED_BIT)
#define STATUS_WATCHDOG_BIT 6U                                             /* REG_STATUS : watchdog 차단 */
#define STATUS_WATCHDOG (1U << STATUS_WATCHDOG_BIT)
#define SPI_COMMAND_START_BIT 31U                                          /* REG_SPI_COMMAND : 전송 시작 */
#define SPI_COMMAND_START (1U << SPI_COMMAND_START_BIT)
#define SPI_COMMAND_READ_BIT 7U                                            /* REG_SPI_COMMAND : 읽기 */
#define SPI_COMMAND_READ (1U << SPI_COMMAND_READ_BIT)
#define SPI_COMMAND_TWO_BYTES_BIT 8U                                       /* REG_SPI_COMMAND : 2바이트 읽기 */
#define SPI_COMMAND_TWO_BYTES (1U << SPI_COMMAND_TWO_BYTES_BIT)
#define SPI_COMMAND_ADDR_LSB 0U                                            /* REG_SPI_COMMAND : 센서 레지스터 주소 */
#define SPI_COMMAND_ADDR_W 7U
#define SPI_COMMAND_ADDR_MASK (0x7fU << SPI_COMMAND_ADDR_LSB)
#define SPI_COMMAND_DATA_LSB 16U                                           /* REG_SPI_COMMAND : 쓰기 데이터 */
#define SPI_COMMAND_DATA_W 8U
#define SPI_COMMAND_DATA_MASK (0xffU << SPI_COMMAND_DATA_LSB)
#define SPI_STATUS_DATA_LSB 0U                                             /* REG_SPI_STATUS : 읽은 값 (1바이트면 하위 8비트) */
#define SPI_STATUS_DATA_W 16U
#define SPI_STATUS_DATA_MASK (0xffffU << SPI_STATUS_DATA_LSB)
#define SPI_STATUS_BUSY_BIT 16U                                            /* REG_SPI_STATUS : 전송 중 */
#define SPI_STATUS_BUSY (1U << SPI_STATUS_BUSY_BIT)
#define SPI_STATUS_DONE_BIT 17U                                            /* REG_SPI_STATUS : 전송 끝 (다음 명령까지 유지) */
#define SPI_STATUS_DONE (1U << SPI_STATUS_DONE_BIT)
#define HEARTBEAT_KICK_BIT 0U                                              /* REG_HEARTBEAT : PS heartbeat */
#define HEARTBEAT_KICK (1U << HEARTBEAT_KICK_BIT)
#define SAFETY_CONSEC_LSB 0U                                               /* REG_SAFETY_DETAIL : 연속 이상 판정 수 */
#define SAFETY_CONSEC_W 8U
#define SAFETY_CONSEC_MASK (0xffU << SAFETY_CONSEC_LSB)
#define SAFETY_WARNING_BIT 8U                                              /* REG_SAFETY_DETAIL : 경고 */
#define SAFETY_WARNING (1U << SAFETY_WARNING_BIT)
#define SAFETY_DERATED_BIT 9U                                              /* REG_SAFETY_DETAIL : 출력 제한 */
#define SAFETY_DERATED (1U << SAFETY_DERATED_BIT)
#define SAFETY_CAUSE_LSB 10U                                               /* REG_SAFETY_DETAIL : 차단 원인 */
#define SAFETY_CAUSE_W 2U
#define SAFETY_CAUSE_MASK (0x3U << SAFETY_CAUSE_LSB)
#define SAFETY_ABNORMAL_COUNT_LSB 16U                                      /* REG_SAFETY_DETAIL : 이상 판정 누적 수 */
#define SAFETY_ABNORMAL_COUNT_W 16U
#define SAFETY_ABNORMAL_COUNT_MASK (0xffffU << SAFETY_ABNORMAL_COUNT_LSB)
#define CONTROL_2_OPEN_LOOP_BIT 0U                                         /* REG_CONTROL_2 : 개루프 duty 사용 (리셋 값 0) */
#define CONTROL_2_OPEN_LOOP (1U << CONTROL_2_OPEN_LOOP_BIT)
#define CONTROL_2_ANTI_WINDUP_BIT 1U                                       /* REG_CONTROL_2 : 적분 제한 사용 (리셋 값 1) */
#define CONTROL_2_ANTI_WINDUP (1U << CONTROL_2_ANTI_WINDUP_BIT)
#define DUTY_VALUE_LSB 0U                                                  /* 속도·duty 값 필드 */
#define DUTY_VALUE_W 13U
#define DUTY_VALUE_MASK (0x1fffU << DUTY_VALUE_LSB)
#define GAIN_LSB 0U                                                        /* PI 이득 필드 (signed) */
#define GAIN_W 18U
#define GAIN_MASK (0x3ffffU << GAIN_LSB)
#define DEFAULT_KP 58982U                                                  /* REG_KP_GAIN 리셋 값 */
#define DEFAULT_KI 3932U                                                   /* REG_KI_GAIN 리셋 값 */
#define QUAD_DIRECTION_BIT 0U                                              /* REG_QUAD_STATUS : 회전 방향 */
#define QUAD_DIRECTION (1U << QUAD_DIRECTION_BIT)
#define QUAD_ILLEGAL_FAULT_BIT 1U                                          /* REG_QUAD_STATUS : 잘못된 전이 */
#define QUAD_ILLEGAL_FAULT (1U << QUAD_ILLEGAL_FAULT_BIT)
#define QUAD_TIMEOUT_FAULT_BIT 2U                                          /* REG_QUAD_STATUS : 채널 B 시간 초과 */
#define QUAD_TIMEOUT_FAULT (1U << QUAD_TIMEOUT_FAULT_BIT)
#define QUAD_OVERFLOW_FAULT_BIT 3U                                         /* REG_QUAD_STATUS : 위치 넘침 */
#define QUAD_OVERFLOW_FAULT (1U << QUAD_OVERFLOW_FAULT_BIT)
#define QUAD_ILLEGAL_COUNT_LSB 0U                                          /* REG_QUAD_ILLEGAL : 잘못된 전이 수 */
#define QUAD_ILLEGAL_COUNT_W 16U
#define QUAD_ILLEGAL_COUNT_MASK (0xffffU << QUAD_ILLEGAL_COUNT_LSB)

/* firmware : 펌웨어 주기 */
#define HEARTBEAT_INTERVAL_US 100000U  /* PS heartbeat 주기 (µs) */
#define TELEMETRY_INTERVAL_US 10000U   /* 텔레메트리 주기 (µs) */

#endif

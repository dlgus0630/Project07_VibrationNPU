"""설계·시험 코드·펌웨어·Python이 함께 쓰는 상수.

생성 파일 : 직접 고치지 말 것. config/constants.json을 고친 뒤 python3 tools/generate_constants.py 를 실행한다.
원본 : config/constants.json (SHA-256 4b5e6826e44bfa3a3d5cdceac0d099a8d60d5f9f8e642af7b93137477fb7aaa1)
"""

SOURCE_SHA256 = '4b5e6826e44bfa3a3d5cdceac0d099a8d60d5f9f8e642af7b93137477fb7aaa1'

# system : PL 클럭, AXI4-Lite 버스, PS 주소 공간
CLK_HZ = 100000000                    # PL 클럭 FCLK_CLK0 (Hz)
AXI_ADDR_W = 12                       # AXI4-Lite 주소 폭
AXI_DATA_W = 32                       # AXI4-Lite 데이터 폭
AXI_STRB_W = 4                        # AXI4-Lite write strobe 폭
AXI_RESP_W = 2                        # AXI 응답 폭
AXI_RESP_OKAY = 0                     # AXI 응답 OKAY
AXI_RESP_SLVERR = 2                   # AXI 응답 SLVERR
CONTROL_BASE_ADDRESS = 0x43C00000     # 제어 레지스터(axi_vibration_top) 기준 주소
SAMPLE_RAM_BASE_ADDRESS = 0x40000000  # 입력·결과 BRAM 기준 주소 (PS 포트 A)
SAMPLE_RAM_BYTES = 0x00001000         # BRAM 크기 (byte)

# accel : FFT 특징 추출과 NPU의 구조, 클럭 수 계약
FFT_POINTS = 64        # 한 창의 샘플 수
FEATURE_BANDS = 4      # 특징 대역 수
FEATURE_FIRST_BIN = 1  # 특징에 쓰는 첫 bin (DC 제외)
BAND0_LAST_BIN = 6     # 대역 0 : bin 1 .. 6
BAND1_LAST_BIN = 12    # 대역 1 : bin 7 .. 12
BAND2_LAST_BIN = 20    # 대역 2 : bin 13 .. 20, 대역 3 : bin 21 .. 31
FEATURE_SHIFT = 5      # 대역 합을 특징으로 줄이는 오른쪽 시프트
NPU_INPUTS = 4         # NPU 입력 수 = 특징 대역 수
NPU_HIDDEN = 4         # 은닉 뉴런 수 (ReLU)
NPU_OUTPUTS = 2        # 출력 logit 수
NPU_PE_COUNT = 2       # 한 group에서 함께 계산하는 뉴런 수 (PE 수)
FFT_LATENCY = 800      # FFT start 수락부터 done까지 클럭 : 입력 3 × 64 + butterfly 3 × 32 × 6단 + 특징 누적 31 + 마무리 1
NPU_LATENCY = 18       # NPU start 수락부터 done까지 클럭 : group 3개 × (초기화 1 + MAC 4 + 정리 1)
CORE_LATENCY = 833     # 가속기 코어 start 수락부터 done까지 클럭 : FFT 시작 1 + FFT + 특징 저장 1 + NPU 시작 1 + NPU + 결과 저장 1 + 결과 기록

# bram : 입력·결과 BRAM 배치 (word 주소, DESIGN.md BRAM 절)
BRAM_DATA_W = 32         # BRAM word 폭
BRAM_WE_W = 4            # BRAM byte write enable 폭
BRAM_ADDR_W = 10         # BRAM word 주소 폭 (가속기 포트 B)
BRAM_INPUT_WORD = 0      # 입력 샘플 첫 word (하위 16비트 signed)
BRAM_INPUT_WORDS = 64    # 입력 샘플 word 수
BRAM_RESULT_WORD = 256   # 결과 영역 첫 word
BRAM_FEATURE_WORD = 256  # 특징 word 256 .. 259 (0 확장)
BRAM_HIDDEN_WORD = 260   # 은닉층 word 260 .. 263 (0 확장)
BRAM_LOGIT_WORD = 264    # logit word 264 .. 265 (부호 확장)
BRAM_CLASS_WORD = 266    # class word 266 (bit 0)
BRAM_RESULT_WORDS = 11   # 결과 word 수

# registers : AXI4-Lite 레지스터 주소 (offset, byte 주소). access : r 읽기, w 쓰기, rw 둘 다. 표에 없는 주소는 SLVERR
REG_CONTROL = 0x000          # rw : bit 0 start, bit 1 done·error 지움. 읽으면 0
REG_STATUS = 0x004           # r : STATUS_* 비트
REG_CLASS = 0x008            # r : 마지막 class (bit 0)
REG_TOTAL_CYCLES = 0x00C     # r : 가속기 코어 처리 클럭 수
REG_NPU_CYCLES = 0x010       # r : NPU 처리 클럭 수
REG_FEATURE_0 = 0x020        # r : 특징 0 (0 확장)
REG_FEATURE_1 = 0x024        # r : 특징 1 (0 확장)
REG_FEATURE_2 = 0x028        # r : 특징 2 (0 확장)
REG_FEATURE_3 = 0x02C        # r : 특징 3 (0 확장)
REG_LOGIT_0 = 0x030          # r : logit 0 (부호 확장)
REG_LOGIT_1 = 0x034          # r : logit 1 (부호 확장)
REG_SPI_COMMAND = 0x040      # w : SPI_COMMAND_* 비트. 4바이트 쓰기만
REG_SPI_STATUS = 0x044       # r : SPI_STATUS_* 비트
REG_HEARTBEAT = 0x048        # rw : bit 0을 쓰면 heartbeat 한 클럭. 읽으면 0
REG_SAFETY_DETAIL = 0x04C    # r : SAFETY_* 필드
REG_SPEED_REFERENCE = 0x050  # r : 목표 속도 (DUTY_VALUE 폭)
REG_SPEED_MEASURED = 0x054   # r : 측정 속도 (DUTY_VALUE 폭)
REG_MOTOR_DUTY = 0x058       # r : PI가 요청한 duty (DUTY_VALUE 폭)
REG_PID_INTEGRAL = 0x05C     # r : PI 적분값 (signed 32비트)
REG_MOTOR_ARMED = 0x060      # r : 모터 arm 상태 (bit 0)
REG_WATCHDOG_COUNT = 0x064   # r : watchdog 카운터
REG_CONTROL_2 = 0x068        # rw : CONTROL_2_* 비트
REG_OPEN_LOOP_DUTY = 0x06C   # rw : 개루프 duty (DUTY_VALUE 폭)
REG_KP_GAIN = 0x070          # rw : PI 비례 이득 (signed GAIN 폭). 4바이트 쓰기만
REG_KI_GAIN = 0x074          # rw : PI 적분 이득 (signed GAIN 폭). 4바이트 쓰기만
REG_QUAD_STATUS = 0x078      # r : QUAD_* 비트
REG_QUAD_POSITION = 0x07C    # rw : 엔코더 위치 (signed 32비트). 4바이트 쓰기는 위치를 새로 정함
REG_QUAD_ILLEGAL = 0x080     # r : 엔코더 잘못된 전이 수 (QUAD_ILLEGAL_COUNT 필드)

# register_bits : 레지스터 안의 비트와 필드
CONTROL_START_BIT = 0                                             # REG_CONTROL : 처리 시작
CONTROL_START = 1 << CONTROL_START_BIT
CONTROL_CLEAR_BIT = 1                                             # REG_CONTROL : done·error 지움
CONTROL_CLEAR = 1 << CONTROL_CLEAR_BIT
STATUS_BUSY_BIT = 0                                               # REG_STATUS : 처리 중 (start 접수 포함)
STATUS_BUSY = 1 << STATUS_BUSY_BIT
STATUS_DONE_BIT = 1                                               # REG_STATUS : 처리 끝 (지울 때까지 유지, irq)
STATUS_DONE = 1 << STATUS_DONE_BIT
STATUS_ERROR_BIT = 2                                              # REG_STATUS : 처리 중 start
STATUS_ERROR = 1 << STATUS_ERROR_BIT
STATUS_LATCHED_BIT = 3                                            # REG_STATUS : 모터 차단 래치
STATUS_LATCHED = 1 << STATUS_LATCHED_BIT
STATUS_WARNING_BIT = 4                                            # REG_STATUS : 모터 경고
STATUS_WARNING = 1 << STATUS_WARNING_BIT
STATUS_DERATED_BIT = 5                                            # REG_STATUS : 모터 출력 제한
STATUS_DERATED = 1 << STATUS_DERATED_BIT
STATUS_WATCHDOG_BIT = 6                                           # REG_STATUS : watchdog 차단
STATUS_WATCHDOG = 1 << STATUS_WATCHDOG_BIT
SPI_COMMAND_START_BIT = 31                                        # REG_SPI_COMMAND : 전송 시작
SPI_COMMAND_START = 1 << SPI_COMMAND_START_BIT
SPI_COMMAND_READ_BIT = 7                                          # REG_SPI_COMMAND : 읽기
SPI_COMMAND_READ = 1 << SPI_COMMAND_READ_BIT
SPI_COMMAND_TWO_BYTES_BIT = 8                                     # REG_SPI_COMMAND : 2바이트 읽기
SPI_COMMAND_TWO_BYTES = 1 << SPI_COMMAND_TWO_BYTES_BIT
SPI_COMMAND_ADDR_LSB = 0                                          # REG_SPI_COMMAND : 센서 레지스터 주소
SPI_COMMAND_ADDR_W = 7
SPI_COMMAND_ADDR_MASK = 0x7F << SPI_COMMAND_ADDR_LSB
SPI_COMMAND_DATA_LSB = 16                                         # REG_SPI_COMMAND : 쓰기 데이터
SPI_COMMAND_DATA_W = 8
SPI_COMMAND_DATA_MASK = 0xFF << SPI_COMMAND_DATA_LSB
SPI_STATUS_DATA_LSB = 0                                           # REG_SPI_STATUS : 읽은 값 (1바이트면 하위 8비트)
SPI_STATUS_DATA_W = 16
SPI_STATUS_DATA_MASK = 0xFFFF << SPI_STATUS_DATA_LSB
SPI_STATUS_BUSY_BIT = 16                                          # REG_SPI_STATUS : 전송 중
SPI_STATUS_BUSY = 1 << SPI_STATUS_BUSY_BIT
SPI_STATUS_DONE_BIT = 17                                          # REG_SPI_STATUS : 전송 끝 (다음 명령까지 유지)
SPI_STATUS_DONE = 1 << SPI_STATUS_DONE_BIT
HEARTBEAT_KICK_BIT = 0                                            # REG_HEARTBEAT : PS heartbeat
HEARTBEAT_KICK = 1 << HEARTBEAT_KICK_BIT
SAFETY_CONSEC_LSB = 0                                             # REG_SAFETY_DETAIL : 연속 이상 판정 수
SAFETY_CONSEC_W = 8
SAFETY_CONSEC_MASK = 0xFF << SAFETY_CONSEC_LSB
SAFETY_WARNING_BIT = 8                                            # REG_SAFETY_DETAIL : 경고
SAFETY_WARNING = 1 << SAFETY_WARNING_BIT
SAFETY_DERATED_BIT = 9                                            # REG_SAFETY_DETAIL : 출력 제한
SAFETY_DERATED = 1 << SAFETY_DERATED_BIT
SAFETY_CAUSE_LSB = 10                                             # REG_SAFETY_DETAIL : 차단 원인
SAFETY_CAUSE_W = 2
SAFETY_CAUSE_MASK = 0x3 << SAFETY_CAUSE_LSB
SAFETY_ABNORMAL_COUNT_LSB = 16                                    # REG_SAFETY_DETAIL : 이상 판정 누적 수
SAFETY_ABNORMAL_COUNT_W = 16
SAFETY_ABNORMAL_COUNT_MASK = 0xFFFF << SAFETY_ABNORMAL_COUNT_LSB
CONTROL_2_OPEN_LOOP_BIT = 0                                       # REG_CONTROL_2 : 개루프 duty 사용 (리셋 값 0)
CONTROL_2_OPEN_LOOP = 1 << CONTROL_2_OPEN_LOOP_BIT
CONTROL_2_ANTI_WINDUP_BIT = 1                                     # REG_CONTROL_2 : 적분 제한 사용 (리셋 값 1)
CONTROL_2_ANTI_WINDUP = 1 << CONTROL_2_ANTI_WINDUP_BIT
DUTY_VALUE_LSB = 0                                                # 속도·duty 값 필드
DUTY_VALUE_W = 13
DUTY_VALUE_MASK = 0x1FFF << DUTY_VALUE_LSB
GAIN_LSB = 0                                                      # PI 이득 필드 (signed)
GAIN_W = 18
GAIN_MASK = 0x3FFFF << GAIN_LSB
DEFAULT_KP = 58982                                                # REG_KP_GAIN 리셋 값
DEFAULT_KI = 3932                                                 # REG_KI_GAIN 리셋 값
QUAD_DIRECTION_BIT = 0                                            # REG_QUAD_STATUS : 회전 방향
QUAD_DIRECTION = 1 << QUAD_DIRECTION_BIT
QUAD_ILLEGAL_FAULT_BIT = 1                                        # REG_QUAD_STATUS : 잘못된 전이
QUAD_ILLEGAL_FAULT = 1 << QUAD_ILLEGAL_FAULT_BIT
QUAD_TIMEOUT_FAULT_BIT = 2                                        # REG_QUAD_STATUS : 채널 B 시간 초과
QUAD_TIMEOUT_FAULT = 1 << QUAD_TIMEOUT_FAULT_BIT
QUAD_OVERFLOW_FAULT_BIT = 3                                       # REG_QUAD_STATUS : 위치 넘침
QUAD_OVERFLOW_FAULT = 1 << QUAD_OVERFLOW_FAULT_BIT
QUAD_ILLEGAL_COUNT_LSB = 0                                        # REG_QUAD_ILLEGAL : 잘못된 전이 수
QUAD_ILLEGAL_COUNT_W = 16
QUAD_ILLEGAL_COUNT_MASK = 0xFFFF << QUAD_ILLEGAL_COUNT_LSB

# firmware : 펌웨어 주기
HEARTBEAT_INTERVAL_US = 100000  # PS heartbeat 주기 (µs)
TELEMETRY_INTERVAL_US = 10000   # 텔레메트리 주기 (µs)

# 레지스터 이름 → access (r 읽기, w 쓰기, rw 둘 다)
REGISTER_ACCESS = {
    'REG_CONTROL': 'rw',
    'REG_STATUS': 'r',
    'REG_CLASS': 'r',
    'REG_TOTAL_CYCLES': 'r',
    'REG_NPU_CYCLES': 'r',
    'REG_FEATURE_0': 'r',
    'REG_FEATURE_1': 'r',
    'REG_FEATURE_2': 'r',
    'REG_FEATURE_3': 'r',
    'REG_LOGIT_0': 'r',
    'REG_LOGIT_1': 'r',
    'REG_SPI_COMMAND': 'w',
    'REG_SPI_STATUS': 'r',
    'REG_HEARTBEAT': 'rw',
    'REG_SAFETY_DETAIL': 'r',
    'REG_SPEED_REFERENCE': 'r',
    'REG_SPEED_MEASURED': 'r',
    'REG_MOTOR_DUTY': 'r',
    'REG_PID_INTEGRAL': 'r',
    'REG_MOTOR_ARMED': 'r',
    'REG_WATCHDOG_COUNT': 'r',
    'REG_CONTROL_2': 'rw',
    'REG_OPEN_LOOP_DUTY': 'rw',
    'REG_KP_GAIN': 'rw',
    'REG_KI_GAIN': 'rw',
    'REG_QUAD_STATUS': 'r',
    'REG_QUAD_POSITION': 'rw',
    'REG_QUAD_ILLEGAL': 'r',
}

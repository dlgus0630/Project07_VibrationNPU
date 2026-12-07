# 공통 상수 생성 (W1-7, 2026-12-08)

설계, 시험 코드, 펌웨어, Python이 함께 쓰는 상수(비트 폭, 주소, PE 수, 클럭 수 계약)를 `config/constants.json` 하나에 두고 생성기로 내보낸다. 모두 gate 밖에서 실행했고 합성·구현·보드 측정은 하지 않았다.

## 원본과 생성 파일

| 파일 | 내용 |
|---|---|
| `config/constants.json` | 원본. 그룹 6개(system, accel, bram, registers, register_bits, firmware), 그룹마다 내보낼 대상(sv, c, python)을 적는다. 값은 정수 또는 앞의 이름을 쓰는 정수식이다(예 : `NPU_LATENCY`, `CORE_LATENCY`, BRAM 결과 word 주소). |
| `tools/generate_constants.py` | 생성기. 인자 없이 실행하면 세 파일을 쓰고, `--check`는 쓰지 않고 검사만, `--compare-existing`은 기존 설계와도 대조한다. |
| `fourier/rtl/pkg/generated/constants_pkg.sv` | SystemVerilog package. 주소는 `logic [AXI_ADDR_W-1:0]`, 비트는 `*_BIT`, 필드는 `*_LSB`·`*_W` |
| `fourier/firmware/generated/constants.h` | 펌웨어 C 헤더. 비트는 `*_BIT`와 마스크, 필드는 `*_LSB`·`*_W`·`*_MASK`. 이름은 지금 펌웨어(`app_registers.h`, `sensor_spi.c`)와 같다. |
| `tools/generated/constants.py` | Python 모듈. C와 같은 이름과 `REGISTER_ACCESS`(레지스터 → r, w, rw) |

생성 파일 머리에는 "직접 고치지 말 것"과 원본 SHA-256을 적는다. `--check`는 (1) 생성 파일이 원본에서 다시 만든 내용과 같은지, (2) 펌웨어가 아직 손으로 적고 있는 값(`app_registers.h` 전체, `sensor_spi.c`의 `SPI_COMMAND_*`·`SPI_STATUS_*`, `app_inference.c`의 BRAM 결과 word 숫자)이 원본과 같은지 본다.

## 첫 대조 (`compare_existing.txt`)

`python3 tools/generate_constants.py --compare-existing` 결과 95개 값이 모두 같았고 다른 값은 0개다. 출처 : generate_constants.py --compare-existing, config/constants.json (2026-12-08)

| 대조 대상 | 개수 | 내용 |
|---|---:|---|
| 펌웨어 | 42 | `app_registers.h`의 이름 32개 전부, `sensor_spi.c` SPI 비트 5개, `app_inference.c` BRAM word 주소 5곳 |
| Verilog 참조 | 17 | `axi_vibration_top.v` : 클럭, AXI 폭 2, BRAM 크기, PI 이득 폭·리셋 값 2, SLVERR 2, duty 폭, 쓰기 주소 8개·읽기 주소 27개가 access 표와 같음. `vibration_core.v` : 주소 폭, 결과 시작 word 256, 특징·은닉층 경계, 마지막 결과 순서 |
| VHDL | 32 | `vibration_regs.vhd` 레지스터 주소 28개(양쪽 목록이 같음), 이득 리셋 값 2, AXI 응답 2 |
| Vivado | 4 | `create_fourier.tcl` 제어·BRAM 구간의 기준 주소와 크기 |

accel 그룹의 FFT·NPU 값(64점, 대역 경계 6·12·20, 시프트 5, NPU 4·4·2, PE 2, 처리 시간 800·18·833)은 숫자 대조 대신 시뮬레이션으로 확인했다. SystemVerilog 설계가 이 값을 `constants_pkg`에서 읽은 상태로 Verilog 참조와 클럭 단위로 같다(아래 회귀).

## SystemVerilog 적용과 회귀 (`sv_regression_validation.json`)

- `fourier/rtl/rtl.f`에 `constants_pkg`를 넣고, `npu_pkg`·`fft_pkg`·`core_pkg`에서 같은 값을 따로 적던 줄을 지웠다. 세 package와 설계 3개(`npu_2pe`, `fft64_features`, `vibration_core`), 시험 6개가 `constants_pkg`를 import한다. 구조에서 나오는 값(FFT 단 수, 폭, group 수, 결과 순서 번호)은 각 package에 남겼다.
- 회귀 실행기(`tools/run_sv_regression.py`)는 컴파일 전에 생성 파일이 원본과 같은지 확인하고, 다르면 실행하지 않는다. 원본과 생성기도 입력 해시에 넣었다. 펌웨어 값 대조는 gate의 일로 두고 시뮬레이션 조건에는 넣지 않았다.
- 결과 : 시험 10개 PASS, 커버리지 수치는 package를 바꾸기 전 실행과 같고, 컴파일·elaboration 경고 0건. 출처 : XSim, SystemVerilog (2026-12-08). `validation.json`의 UTC 시각은 2026-12-07T21:06(KST 2026-12-08 06:06), 입력 74개의 해시가 지금 파일과 같다.

## 오류 주입

| 바꾼 곳 | 결과 |
|---|---|
| 원본 `FEATURE_SHIFT` 5 → 6, 생성기 실행 안 함 | `--check`가 생성 파일 3개 모두 "differs" 실패, 회귀 실행기가 "generated constants are stale"로 실행 거부 |
| 원본 `REG_KP_GAIN` 0x070 → 0x0F0, 생성기 실행 | `--check` : `app_registers.h` 값 다름. `--compare-existing` : Verilog 참조 쓰기·읽기 주소 표 다름, VHDL `ADDR_KP_GAIN` 다름 (4건) |
| 원본 `BRAM_RESULT_WORD` 256 → 288, 생성기 실행 | `--check` : `app_inference.c` 주소 5곳 다름. `--compare-existing`은 `vibration_core.v`의 256까지 6건. 동등성 시험은 cycle 1,643에서 실패. 코어 단위 시험은 통과했다. 단위 시험의 BRAM 모델과 기대 주소도 같은 package를 따르므로 설계와 시험이 함께 바뀐 경우이며, 이 오류는 동등성 시험과 상수 검사가 잡는다. |

확인한 뒤 원본을 되돌리고 생성 파일 세 개가 처음과 바이트 단위로 같은 것을 확인했다(파일 비교).

## 남은 것

- `tools/gates.py`가 `generate_constants.check()`를 부르게 연결한다(W1-7의 gate 조건).
- 펌웨어와 Python 도구가 생성 파일을 쓰게 바꾼다 : `app_registers.h`를 생성 헤더로 대신하고, `sensor_spi.c`의 SPI 비트와 `app_inference.c`의 BRAM word 숫자, `tools/model.py`의 64·대역 경계·시프트를 생성 이름으로 바꾼다. 바꾸기 전까지는 `--check`가 손으로 적은 펌웨어 값을 원본과 대조한다.
- gate digest는 `docs/` 밖 모든 파일을 넣으므로 MATLAB·시뮬레이션 gate 표시는 다시 실행해야 한다. W1 끝에 사용자가 MATLAB Online으로 실행하는 계획 그대로다.

# VHDL 작성 표준 확대 적용 (main, 2026-12-11)

대표 3개(`77ee98f`)에 이어 나머지 자체 관리 VHDL 21개에 작성 표준(`docs/VHDL_CODING_STANDARD.md`)을 적용했다.

- 정리 전 기준 : `38eed2a`
- 커밋 : 1차 `2d5c47c`(RTL 11개, Package 2개), 2차 `ec4d444`(RTL 5개, TB 3개)
- 바꾸지 않은 것 :
  - 기능, 포트·generic, 비트 폭, 신호 연결, 클럭·리셋 구조, process 실행 구조
  - 시험 자극, 기대값, 판정 문자열
- 실행 환경 : 모두 Vivado/XSim 2024.2로 실행했다. 구현과 보드 측정은 하지 않았다.
- 제외 : 자동 생성 래퍼 `axi_vibration_top.vhd`, `fourier_motor_control.vhd`는 바꾸지 않았다.

| 묶음 | 파일 |
|---|---|
| 공통 | `common/reset_sync.vhd` |
| 입출력 | `input_sync_rtl.vhd`, `mpu_spi_fsm.vhd`, `axi_registers_rtl.vhd`, `axi_vibration_struct.vhd` |
| 가속기 | `mac_pe_rtl.vhd`, `fft64_features_fsm.vhd`, `npu_2pe_fsm.vhd`, `vibration_core_fsm.vhd` |
| 모터 | `fault_latch_rtl.vhd`, `safety_supervisor_rtl.vhd`, `unsigned_divider_rtl.vhd`, `pwm_period_rtl.vhd`, `encoder_quadrature_rtl.vhd`, `motor_run_control_rtl.vhd`, `pid_controller_fsm.vhd` |
| Package | `vibration_types.vhd`, `vibration_regs.vhd` |
| TB | `tb_mac_pe_vhdl.vhd`, `tb_pwm_scope_vhdl.vhd`, `tb_fft_npu_native_vhdl.vhd` |

주석 정정 하나 : `safety_supervisor_rtl.vhd`의 옛 주석은 같은 에지에 clear와 새 이상이 오면 새 이상이 이긴다고 적었다.
실제 동작은 clear가 이긴다. 그 에지의 이상은 세지 않고 latch도 하지 않는다. probe3으로 확인하고 주석을 동작대로 고쳤다.

## 이 폴더

| 파일 | 내용 |
|---|---|
| `semantic_compare.txt` | 21개 파일의 정리 전·후 의미 비교 |
| `vhdl_validation.json` | 21개 적용 상태 사본에서 `tools/run_vhdl_validation.py` 실행 (13개 PASS) |
| `sv_regression_validation.json` | 같은 사본에서 `tools/run_sv_regression.py` 실행 (20개 PASS) |
| `fault_injection.txt` | 파일마다 결함 하나씩 18개, 결함·시험 쌍 19건의 정리 전·후 결과 |
| `timing_probes/` | 머리말과 주석의 에지 번호를 확인한 시뮬레이션 TB와 사건 기록 |

## 의미 비교와 형식 검사

- 의미 비교 (`tools/vhdl_semantic_compare.py`) : 21개 모두 SAME이다.
  - 허용 표시는 DECL, PAREN, CLOSE, IS, REORDER만 나온다 (`semantic_compare.txt`).
- VSG 3.36.0 (`tools/vhdl_style.yaml`, `--all_phases`) : 21개 모두 위반 0건이다.
  - 적용 범위 24개(대표 3개 포함)도 모두 0건이다. 제외한 생성 래퍼 2개만 274건, 128건이다.
- 120자를 넘는 줄은 0줄이다. 길이는 바이트가 아니라 글자 수로 쟀다.
- 적용 범위에서 대문자 예약어가 남은 파일은 생성 래퍼 2개뿐이다.

## 회귀

21개를 모두 적용한 작업 트리 사본에서 실행했다. 비교 기준은 `77ee98f` 실행이다.
이 21개 파일의 내용은 `77ee98f`와 `38eed2a`에서 같다.

| 실행 | 결과 | 기준 실행과 비교 |
|---|---|---|
| `python3 -I tools/run_vhdl_validation.py` | 13개 PASS | 결과 파일 57개가 같다 (시각·장비·경로 줄 제외). JSON은 바꾼 원본 20개의 SHA-256과 시각만 다르다. |
| `python3 tools/run_sv_regression.py` | 20개 PASS | 결과 파일 100개 중 실행 폴더에 복사된 VHDL 원본 18개만 다르다. JSON은 원본 SHA-256 18개와 시각만 다르다. |
| `tb_pwm_scope_vhdl` (러너 밖 VHDL TB) | PASS | VCD의 신호 273개, 값 변화 1,943,515건이 신호 이름별로 모두 같다. |

- 1차 커밋 전에는 13개만 적용한 사본으로 같은 실행을 한 번 더 했고, 결과는 같았다.
- `tb_mac_pe_vhdl`, `tb_fft_npu_native_vhdl`의 콘솔 출력은 TB 정리 전과 같다.

## 합성

xc7z020clg400-1, out-of-context, 기본 generic으로 합성했다.
netlist(`write_verilog -mode funcsim`)에서 생성 시각과 경로 주석을 빼고 정리 전 결과와 비교했다.

| top | netlist | LUT | FF | 경고 |
|---|---|---:|---:|---:|
| `reset_sync` | 같다 | 0 | 2 | 1 |
| `encoder_speed_hybrid` | 같다 | 260 | 347 | 1 |
| `fourier_motor_control` | 같다 | 790 | 813 | 4 |
| `axi_vibration_top` | 같다 | 7298 | 2893 | 75 |
| `fault_latch` | 같다 | 3 | 3 | 7 |

`fault_latch`는 상위 RTL이 쓰지 않는 모듈이라 따로 top으로 합성했다.

## 결함 주입 (`fault_injection.txt`)

- 방법 : 확대 적용한 RTL 16개와 Package 2개에 결함을 하나씩 넣었다.
  - 정리 전 사본(`38eed2a`)과 정리 뒤 사본에 같은 정규식 치환을 하고 같은 시험을 돌렸다.
- 결과 : 18개 중 17개를 처음 고른 시험이 검출했다. 19건 실행 모두 정리 전·후 결과 줄이 같다.
- 놓친 1건 : E12 (`ADDR_CLASS` 0x008 → 0x018)
  - `tb_axi`가 CLASS 레지스터를 읽지 않아 놓쳤다.
  - 같은 결함을 `tb_axi_vibration_top_equivalence`는 잡는다.
  - 정리 전에도 같은 결과라 기존 시험 범위의 문제다.

## 생성기

래퍼 생성기 `tools/generate_vhdl_wrappers.py`는 저장소 밖 사본에서 정리 전과 정리 뒤 원본으로 각각 실행했다.

- 연결 수 : 생성 래퍼의 연결이 같다. `axi_vibration_top`은 generic 1개와 port 62개, `fourier_motor_control`은 42개다.
- 토큰 비교 : 생성 파일의 주석을 빼고 대소문자를 접어 비교하면 두 파일 모두 토큰이 같다.
- 컴파일 : `axi_vibration_top` 생성본은 `xvhdl`(VHDL-93)로 오류 없이 컴파일된다.
- entity 안 주석 :
  - `axi_vibration_struct.vhd`의 entity 안 주석은 한글과 숫자만 썼다.
  - 생성기가 주석 속 영문, `:`, `;`를 이름으로 읽기 때문이다 (`docs/VHDL_FOLLOWUPS.md` 5절).
- 저장소의 생성 래퍼 2개는 다시 생성하지 않았다.

구조도 생성기 `tools/render_state_diagrams.py`, `tools/render_signal_architecture.py`도 저장소 사본에서 정리 전과 뒤에
각각 실행했다. 두 경우 모두 PASS이고, 다른 곳은 다음뿐이다.

- 매니페스트의 원본 해시
- `port_connections.csv`의 한 칸 (`DOWNTO` → `downto`)
- FFT 상태도 `WRITE_STATE` 천이 조건의 표기
  - `(last_pair and last_group and last_stage)`, 반대 조건은 `NOT ((…))`
  - VSG `if_002`가 조건 괄호를 요구해 생긴 차이다. 상태와 천이는 같다.

커밋에는 다시 생성한 결과를 넣지 않았다 (`docs/VHDL_FOLLOWUPS.md` 11절).

## 시점 확인 (`timing_probes/`)

새로 쓴 머리말과 주석의 에지 번호는 정리 전 원본으로 돌린 프로브 TB로 확인했다.

- 같은 프로브를 정리 뒤 원본으로 다시 돌렸고, 사건 기록이 줄 단위로 같다.
- 여기 넣은 기록은 정리 뒤 실행본이다.
- `probe6`은 `tb_probe5`에서 NPU 특징을 x"03020101"로 바꾸고 은닉·logit 변화를 기록하게 한 변형이다.

로그 읽는 법이 둘이다.

| 로그 형식 | 뜻 | 파일 |
|---|---|---|
| `edge n X = v` | 상승 에지 n에서 표본한 값. 값은 에지 n − 1에 정해졌다. 주석 기준으로는 한 에지 당겨 읽는다. | probe2 ~ 4 |
| `after n X = v` | 에지 n 직후 1 ns에 본 값. 에지 n에 정해진 값이다. 주석 기준과 같다. | probe5, 6 |

| 프로브 | 대상 | 확인한 주석 |
|---|---|---|
| probe2 | `encoder_quadrature_rtl`, `motor_run_control_rtl` | 아래 목록 |
| probe3 | `pid_controller_fsm`, `safety_supervisor_rtl` | 아래 목록 |
| probe4 | `mpu_spi_fsm` (HALF_DIV 4) | 아래 목록 |
| probe5 | `fft64_features_fsm`, `npu_2pe_fsm`, `vibration_core_fsm` (start를 받은 에지 A = 11) | 아래 목록 |
| probe6 | `npu_2pe_fsm` | 아래 목록 |

- probe2
  - `encoder_quadrature_rtl` :
    - 표본 에지 S → S + 2에 위치가 갱신된다.
    - 시간 초과는 D + TIMEOUT_CLOCKS − 1이다.
    - 리셋 때 위상이 11이면 첫 전이가 불법 전이로 1번 세진다.
    - clear는 횟수를 유지한다.
    - 넘침은 wrap하면서 fault를 세운다.
  - `motor_run_control_rtl` :
    - SW0 표본 S → armed S + 2
    - speed_valid를 받은 에지에 pid_start
    - sample_tick은 CLK_HZ / 100클럭마다
- probe3
  - `pid_controller_fsm` :
    - start 에지 A → busy A, derivative A + 1, integral A + 6, duty A + 9, done A + 10
    - kp는 A + 2에, ki는 A + 2와 A + 3에 읽는다.
  - `safety_supervisor_rtl` :
    - TRIP_CONSEC번째 이상에 latch된다.
    - latch되면 warning·derated는 0이다.
    - 같은 에지 clear가 이긴다.
    - watchdog은 D + WATCHDOG_CYCLES − 1에 걸린다.
- probe4 (`mpu_spi_fsm`)
  - start 에지 A에 busy, cs_n = '0'
  - 첫 SCLK 상승은 A + HALF_DIV
  - done은 16비트 프레임에서 A + 2 × 16 × HALF_DIV, 24비트 프레임에서 A + 2 × 24 × HALF_DIV
  - MOSI 비트 순서와 rdata·rdata16
- probe5
  - FFT : 표본 k의 sample_en은 A + 3k 뒤 한 클럭이고, done은 A + 800이다.
  - NPU : done은 A + 18이고 cycles는 18이다. busy 중 start는 무시한다.
  - 코어 :
    - FFT는 A + 1에 시작한다.
    - 결과 i는 A + 823 + i에 BRAM에 쓴다.
    - done은 A + 833이고 cycles는 833이다.
- probe6 (`npu_2pe_fsm`) : hidden(15:0)은 A + 6, hidden(31:16)은 A + 12, logits는 A + 18에 갱신된다.

BRAM 읽기 지연 1클럭은 블록 디자인 설정에서 확인했다. `vivado/create_fourier.tcl`의 `Register_PortB_Output_of_Memory_Primitives false`가 근거다.
보드의 클럭·리셋 연결(FCLK_CLK0 하나, `peripheral_aresetn`)도 같은 파일에서 확인했다.

## 확인하지 않은 것

- 준안정과 실제 비동기 입력의 관측 지연은 시뮬레이션으로 확인할 수 없어 RTL 구조로만 적었다.
- 정지 버튼 경로의 하드웨어 동작은 측정하지 않았다 (`docs/VHDL_FOLLOWUPS.md` 1절).
- generic이 범위를 벗어날 때의 동작 (`docs/VHDL_FOLLOWUPS.md` 4절).

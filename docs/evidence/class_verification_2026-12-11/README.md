# CLASS 레지스터 검증 공백 보완 (2026-12-11)

- 대상 : `fourier/tb_vhdl/tb_axi.sv` (VHDL판 `axi_vibration_top` 단독 TB, `tools/run_vhdl_validation.py`의 `tb_axi`)
- 기준 : main 87f6a6e. RTL, Package, 다른 TB는 바꾸지 않았다.
- 도구 : Vivado XSim 2024.2, VSG 3.36.0
- 후속 계획에서의 위치 : `docs/VHDL_FOLLOWUPS.md` F3

| 파일 | 내용 |
|---|---|
| `register_coverage.md` | 레지스터 28개 요구사항·검증 대응표, CLASS 요구사항과 TC4 대응 |
| `fault_injection.txt` | 기존 결함 18개와 CLASS 관련 신규 결함 11개의 개선 전·후 결과 |
| `vhdl_validation.json` | 개선 후 VHDL 회귀 13개 (`run_vhdl_validation.py`) |
| `sv_regression_validation.json` | SV 회귀 20개 (`run_sv_regression.py`) |

두 JSON의 소스 해시(VHDL 64개, SV 93개)는 이 커밋의 작업 트리 파일과 모두 같다.

## 1. 기존 검증 구조

### `tb_axi`

- 구성 :
  - TB가 AXI-Lite 마스터와 BRAM 모델을 맡는다.
  - 모터·엔코더 상태 입력은 상수로 묶는다.
  - BRAM word 0 ~ 63에 window 0을 넣는다.
- 판정 : 처음 실패에서 `TEST FAIL …`을 출력하고 `$finish`한다. 2 ms 시간 초과가 있다.
- TC :
  - TC1 : strobe 0, 정렬 안 된 주소, W 먼저 보낸 start(window 0 처리 시작).
  - TC2 : 처리 중 start 거절, sticky 상태, 결과 읽기, clear, SPI.
  - TC3 : heartbeat, 안전 상세, PI 이득·개루프, 엔코더 레지스터.
- 판정 지점은 26개다. task 안의 B·R 응답 검사, 입력 X 검사, 시간 초과를 포함한다.
- 레지스터 범위 : 28개 중 12개를 읽고, 3개(CONTROL, SPI_COMMAND, HEARTBEAT)는 쓰기만 확인한다. CLASS는 읽지 않는다.
  레지스터별 내용은 `register_coverage.md`에 있다.

### 순환 검증

TC2는 FEATURE_0과 LOGIT_0을 BRAM word 256, 264와 비교한다. 이 BRAM 값은 DUT 코어가 직접 쓴 값이다.
그래서 코어 계산이 틀려도 레지스터와 BRAM이 같으면 통과한다. DUT 출력에서 기대값을 만드는 순환 구조다.
CLASS와 `class_valid`·`class_id`는 어떤 기대값과도 비교하지 않았다.

### CLASS 경로 (VHDL)

- 코어 (`vibration_core_fsm.vhd`, start 에지 A) :
  - NPU가 A + 821에 끝나고, A + 822에 `class_id`를 보관한다. 리셋 값은 '0'이다.
  - done은 A + 833에 한 클럭이다.
- 레지스터 (`axi_registers_rtl.vhd`) :
  - 0x008 읽기는 `(31 downto 1 => '0') & core_class`이다.
  - 쓰기는 `when others` 가지라 SLVERR이다.
- 최상위 (`axi_vibration_struct.vhd`) : `class_valid <= core_done`, `class_id <= core_class`.
  - `class_id` 핀과 CLASS bit 0은 같은 코어 레지스터에서 나온다.
  - 명세는 `class_id`를 `class_valid` 클럭의 class로 정의한다.
- 관측 :
  - `class_valid`는 done 클럭에 한 번 1이고, irq(done sticky)는 그다음 클럭에 1이 된다 (모듈 문서 5절 A5).
  - TB는 irq를 기다린 뒤 결과를 읽는다.

### 기대값 `data/class.mem`

- `tools/train_export.py`의 정수 모델이 window 20개마다 FFT, 특징, NPU를 계산해 만든다. RTL 출력에서 나온 값이 아니다.
- `tools/offline_check.py`가 같은 모델과 C 구현으로 다시 계산해 대조한다.
- class는 window 0, 1, 19가 1이고 나머지가 0이다.
- VHDL 코어 단위의 class는 `tb_core`와 `tb_fft_npu_native_vhdl`이 이미 이 파일과 비교한다. AXI 경로와 최상위 핀은 비교하지 않는다.

### 다른 시험의 한계

- SV판 단위 시험(`fourier/tb/unit/tb_axi_vibration_top.sv`)은 28개 레지스터를 독립 기대값으로 확인한다.
  그러나 DUT 내부 신호(`dut.write_fire` 등)를 참조해서 VHDL판에 그대로 쓸 수 없다.
- 최상위 동등성 시험(`tb_axi_vibration_top_equivalence`)은 SV판, Verilog 참조, VHDL판을 매 클럭 비교한다.
  - 참조와 비교하는 차분 검증이라 세 판이 같은 실수를 하면 잡지 못한다.
  - 이번 결함 주입에서 N7(class 1 고착)을 놓쳤다.
  - N10·N11은 기능 차이가 아니라 첫 리셋 전 X와 0의 차이로 걸렸다.

## 2. 독립 검증 기준

- 기준 문서는 `docs/modules/axi_vibration_top.md`이다.
  - 3절 레지스터 표 : 0x008 CLASS, 읽기 전용, bit 0 마지막 class, 쓰기 SLVERR, 리셋 0. 빈 주소·정렬 안 된 주소는 SLVERR와 데이터 0.
  - 5절 A5와 7절 4·5 : 처리 중에는 지난 값, done 뒤에 읽기, `class_valid`는 한 클럭 펄스.
- 처리 결과는 `data/class.mem`의 window 0·2·19를 쓴다. 결과가 1 → 0 → 1로 바뀌도록 골랐다.
- 요구사항별 확인 위치는 `register_coverage.md`의 "CLASS 요구사항과 TC4 대응"에 있다.
- 명세가 정하지 않은 동작은 기대값으로 쓰지 않았다 :
  - 첫 리셋 전 값
  - 처리 중 값이 바뀌는 정확한 클럭
  - 리셋 중 `class_valid`

## 3. TB 변경

판정 방식(처음 실패에서 `TEST FAIL`과 `$finish`)은 그대로 두고, 같은 방식으로 다음을 더했다.

| 추가 | 내용 |
|---|---|
| 머리말 | `확인`에 TC4, `근거`에 모듈 문서 절과 `class.mem` |
| 신호 | `classes[0:19]`, `class_valid_count`, `class_id_at_valid`, `class_valid_prev`, `response` |
| `class_valid_check_proc` | 매 클럭 `class_valid`를 세고 그 클럭의 `class_id`를 기록한다. 다음 클럭 irq = 1을 확인한다 |
| task `axi_write`, `axi_read` | 핸드셰이크만 하고 응답을 돌려준다. 판정은 TC 본문에 있다 |
| TC4 준비 | `class.mem`의 window 0·2·19가 1·0·1인지, window 2·19 샘플에 X가 없는지 확인 |
| TC4-1 | window 0 처리 뒤 CLASS 1·OKAY, `class_valid` 누적 1번, 그 클럭 `class_id` 1 |
| TC4-2 | CLASS 쓰기 strobe 1111·0000 모두 SLVERR, 그 뒤 값 1 유지 |
| TC4-3 | 0x009·0x014·0x018·0x01C 읽기 SLVERR, 데이터 0 |
| TC4-4 | window 2 start 직후 CLASS 1(지난 값)·누적 1번, done 뒤 CLASS 0·누적 2번·`class_id` 0 |
| TC4-5 | window 19 처리 뒤 CLASS 1·누적 3번·`class_id` 1 |
| TC4-6 | `aresetn` 4클럭 0 뒤 CLASS 0 (직전 값 1) |

- 판정 지점은 26개에서 46개로 늘었다.
  - TC4 본문에 17개, TC4 준비에 2개, 감시 process에 1개가 더해졌다.
  - 기대값은 본문에 리터럴로 썼다.
- PASS 줄은 TC4 뒤로 옮기고 끝에 `, CLASS`를 붙였다. 실행기 판정 문자열 `TEST PASS tb_axi`는 그대로다.
- 기존 부분이 그대로인지 확인했다.
  - TC1 ~ TC3 본문(152줄)과 기존 task·process 7개(`send_write_address`, `send_write_data`, `axi_write_and_check`, `axi_read_and_check`, `bram_model_proc`, `heartbeat_check_proc`, `timeout_proc`)는 87f6a6e와 같다.
  - 정상 RTL에서 개선 전·후 TB의 VCD를 비교했다. 개선 전 TB가 끝나는 26,600 ns 전까지 공통 신호 406개의 변화 이력이 모두 같다.
    다른 곳은 26,600 ns부터다. 개선 후 TB만 이때부터 TC4를 실행한다.
- 시뮬레이션 시간 : 개선 전 26,600 ns, 개선 후 43,820 ns (처리 2번 추가). 시간 초과 2 ms 안이다.

## 4. 결과

- 정상 RTL :
  - `tb_axi` PASS.
  - VHDL 회귀 13개 PASS. 기준(87f6a6e 회귀)과 비교하면 `tb_axi` 결과 줄의 `, CLASS`와 `tb_axi.sv` 해시만 다르다.
  - SV 회귀 20개 PASS. 결과 줄과 소스 해시가 기준과 같다.
  - `tb_pwm_scope_vhdl` PASS.
- 결함 주입 (`fault_injection.txt`) :

  | 결함 집합 | 개선 전 `tb_axi` | 개선 후 `tb_axi` | 개선 전 VHDL 회귀 | 개선 후 VHDL 회귀 |
  |---|---|---|---|---|
  | 기존 18개 | 3 / 18 | 5 / 18 (E3, E12 추가) | 지정 시험 17 / 18 | 지정 시험 + 개선 후 `tb_axi` 18 / 18 |
  | 신규 11개 | 1 / 11 | 11 / 11 | 5 / 11 | 11 / 11 |

  - 두 결함 집합의 검출률은 따로 읽어야 한다. 기존 18개는 파일마다 하나씩 고른 결함이고, 신규 11개는 CLASS 경로만 노린 결함이다.
    어느 쪽도 설계 전체의 검증 커버리지를 나타내지 않는다.
  - E3은 의도한 직접 검출이 아니다. MAC 결함이 window 2의 class를 1로 바꿔 TC4-4가 잡은 간접 검출이다.
    MAC 자체의 검증은 여전히 `tb_mac_pe_vhdl` 몫이다.
  - E12 처음 실패 : `TEST FAIL TC4-1 : CLASS after window 0 read 00000000 resp 2, expected 00000001 resp 0` (26,630 ns).
  - 신규 11개는 SV 회귀 전체가 모두 잡았다. 다만 모두 참조와 비교하는 동등성 시험이었다.
    개선 전 VHDL 회귀가 놓친 N1 ~ N4, N10, N11을 개선 후 `tb_axi`가 독립 기대값으로 잡는다.
- VSG : VHDL 24개 파일(생성 래퍼 2개를 뺀 RTL 18개, Package 2개, VHDL TB 4개) 위반 0.
  `tb_axi.sv`는 SV라 VSG 대상이 아니다. 120자 넘는 줄과 탭은 없다.
- Git diff : 소스는 `fourier/tb_vhdl/tb_axi.sv` 하나만 바뀌었다 (+212, -2). RTL·Package·다른 TB 변경은 없다.

## 5. 남은 검증 공백

CLASS 검증 공백 보완은 이 결과로 완료 처리되었다 (2026-12-11 승인).
아래 공백 가운데 나머지 레지스터와 FEATURE·LOGIT의 독립 기대값은 `docs/VHDL_FOLLOWUPS.md` F10으로 넘겼다.

- `tb_axi`가 아직 읽지 않는 레지스터가 15개다.
  - TOTAL_CYCLES, NPU_CYCLES, FEATURE_1 ~ 3, LOGIT_1
  - 0x050 ~ 0x064 모터 상태 6개. 입력이 0으로 묶여 있어 읽어도 비트를 구별하지 못한다.
  - CONTROL·SPI_COMMAND·HEARTBEAT 읽기 값
- FEATURE_0, LOGIT_0은 여전히 DUT가 쓴 BRAM 값과 비교한다. `features.mem`, `logits.mem`으로 바꾸면 독립 기대값이 된다.
- STATUS bit 3 ~ 6, QUAD_STATUS(모두 1), SPI_STATUS 데이터(0)는 고정 입력 때문에 비트 순서를 구별하지 못한다.
- CLASS가 바뀌는 정확한 클럭은 명세가 "NPU가 끝난 클럭"이라고만 적어 확인하지 않았다.
  그래서 FFT 끝(A + 801)과 NPU 끝 사이에 값을 지우는 결함은 TC4가 잡지 못한다 (주입해 보지는 않았다).
- 처리 결과는 window 0·2·19 세 개만 쓴다. 20개 전체는 코어 단위 시험이 맡는다.
- SV판 단위 시험을 VHDL판에 재사용하려면 내부 신호 참조(SVA 1개, 검사 2곳 이상)를 포트 관측으로 바꿔야 한다. 미검증이다.

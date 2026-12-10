# VHDL 별도 개선 목록

VHDL 형식 정리(`docs/VHDL_CODING_STANDARD.md`)와 따로 진행할 항목이다. 형식 정리는 동작과 구조를 바꾸지 않으므로
아래 항목은 각각 따로 변경하고 검증한 뒤 승인받는다. 이 문서에는 근거와 제안만 적었고, 어느 항목도 아직 적용하지 않았다.
상태가 `미검증`인 내용은 실행으로 확인하지 않은 것이다.

1 ~ 4절은 2026-12-11 지시의 우선순위 순서다.

## 1. 비동기 입력이 enabled 조합에 바로 들어감 (안전·CDC)

### 현재 구조

- `fourier_motor_struct.vhd` : `async_reset = not reset_n or stop_button` → U_RESET (비동기 인가, 해제 뒤 두 번째 에지에 해제).
  같은 두 입력이 U_RUN의 `enabled = armed and not rst and reset_n and not stop_button and not fault_latched`에도
  동기화 없이 들어간다.
- `enabled`를 쓰는 곳 :
  - `motor_in1`, `motor_armed` (그대로 출력)
  - U_PWM `enable` (`pwm`은 조합으로 바로 '0')
  - U_QUADRATURE `enabled`
  - `controller_reset = rst or not enabled` → U_PID
  - U_RUN 안의 PI 시작과 토크 리플 순차 논리
- 보드 연결 (`vivado/create_fourier.tcl`, `fourier/constraints/zybo_z7_20.xdc`) :
  - `reset_n`은 proc_sys_reset의 `peripheral_aresetn`이다. FCLK_CLK0(= clk)에 동기라 이 보드에서는 비동기 입력이 아니다.
  - `stop_button`은 보드 핀 `motor_stop`이다. 실제 비동기 입력이며 XDC에 `set_false_path -from motor_stop`이 있다.
    디바운스는 없다.

### 분석 (RTL 구조 기준, 하드웨어 측정 없음)

- 정지 (`stop_button` = '1') :
  - 핀 출력은 클럭을 기다리지 않는다. `enabled`가 조합으로 '0'이 되어 `motor_in1`, `motor_armed`, `motor_pwm`이 바로 '0'이다.
  - 같은 순간 U_RESET이 rst를 비동기로 '1'로 만든다.
  - rst나 `enabled`를 동기 조건으로 쓰는 레지스터(U_PID, U_PWM 카운터, U_QUADRATURE, U_RUN, U_SAFETY)는
    변화가 클럭 에지 가까이 오면 그 에지에서 준안정이 되거나 서로 다른 값을 받을 수 있다.
    일부는 이전 값을, 일부는 리셋 값을 받는다.
  - rst는 버튼을 누르는 동안과 놓은 뒤 두 에지까지 '1'이므로 이 레지스터들은 다음 에지부터 리셋 값이 된다.
  - 그 사이 핀 출력은 `stop_button` 항이 든 `enabled`로 막혀 있어 내부 레지스터 값이 핀으로 나가지 않는다.
- 해제 (`stop_button` = '0') :
  - rst는 U_RESET이 두 번째 에지에 동기로 해제한다.
  - `armed`가 '1'이 되려면 rst 뒤 4클럭 대기, SW0 OFF 확인, SW0 ON을 거쳐야 한다.
    그래서 버튼만 놓아서는 구동이 다시 시작되지 않는다.
  - 해제 쪽에는 비동기 경로가 없다.
- 채터링 : 버튼이 떨리면 rst가 여러 번 걸린다. `armed`가 '0'으로 남으므로 정지 상태가 유지된다.
- 남는 위험 :
  1. 정지 에지에서 동기 리셋 레지스터가 준안정이 될 수 있다.
     영향은 리셋되기 전 한 클럭 동안의 내부 상태이고 핀에는 나가지 않는다고 본다 (미검증).
  2. 클럭보다 짧은 잡음 펄스도 핀 출력을 끊고 rst를 건다. 다시 구동하려면 재arm이 필요하다.
     안전한 쪽으로의 오동작이다.
  3. 핀까지의 조합 지연은 false path라 타이밍 분석을 하지 않는다.
  4. `reset_n`이 실제로 비동기인 설계에서 이 모듈을 재사용하면 `reset_n`도 같은 방식으로 분석해야 한다.

### 제안

- A (권장, 동작 변경 없음) :
  - 지금 구조를 의도된 설계로 표준과 머리말에 적는다 : 정지는 비동기로 즉시, 해제는 동기와 명시적 재arm.
  - 보드에서 다음을 측정한다 (미검증) :
    - `stop_button` → `motor_pwm`, `motor_in1` 지연
    - 채터링 뒤 재arm이 필요한지
    - 짧은 펄스에 어떻게 반응하는지
- B (구조 변경, 별도 승인) :
  - 핀 출력의 비동기 차단은 그대로 둔다.
  - 레지스터 쪽에는 2단 동기화한 정지 신호(필요하면 디바운스)와 인가도 동기인 리셋을 쓴다.
  - 그러면 레지스터가 비동기 변화를 표본하지 않는다. 대신 레지스터 리셋이 1 ~ 2클럭 늦어진다.
  - 그 결과 Verilog 참조, SV판과의 클럭 단위 동등성이 깨진다. 세 판을 함께 바꾸고 동등성 기준을 다시 정해야 한다.
- 검증 :
  - 정지 펄스를 클럭에 대해 여러 위상으로 넣는 TB.
    시뮬레이션은 준안정을 재현하지 못하므로 기능 결과만 확인한다.
  - 동등성 회귀와 합성.
  - 보드 측정.

## 2. SV판 엔코더 주석 (`fourier/rtl/motor/encoder_speed_hybrid.sv`)

VHDL판에서 고친 두 설명이 승인된 SV판에 그대로 남아 있다.
두 판의 동작은 같다 (`tb_encoder_speed_hybrid_equivalence`).

| 위치 | 현재 | 제안 |
|---|---|---|
| 46줄 `speed` 포트 | `속도 0 ~ 4096 (speed_valid 클럭에만 바뀜)` | `속도 0 ~ 4096 (speed_valid 클럭에 바뀌고 rst면 0)` |
| 177줄 입력 동기화 | `A 상승 → 2클럭 뒤 pulse '1'` | 아래 두 줄 |

입력 동기화 자리에 넣을 두 줄 :

```
sync[0]이 A의 새 값을 표본한 에지 S → 에지 S + 1에 pulse '1', 에지 S + 2에 다른 순차 논리가 받는다.
실제 입력은 셋업·홀드를 지키면 1클럭 초과 2클럭 이하, 에지 가까이 와서 준안정이 되면 지연은 정해지지 않는다.
```

- 근거 : `docs/evidence/vhdl_style_2026-12-10/`의 엔코더 시점 확인 (`encoder_timing_events.txt`).
- 검증 : 주석만 바꾸므로 주석을 뺀 SV 토큰 비교와 SV 회귀로 확인한다.
- SV 작성 표준의 승인 범위이므로 사용자 승인 뒤 진행한다.

## 3. TB 판정 자동화와 시간 초과

### 현재

- 모든 VHDL TB는 `assert … severity failure`로 처음 실패에서 끝난다.
- `run_vhdl_validation.py`는 출력에 `TEST PASS <이름>`이 있고 `TEST FAIL`이 없으면 통과로 본다.

| TB | 시간 초과 | report 없는 assert | 회귀 러너 |
|---|---|---|---|
| `tb_reset_sync_vhdl` | 없음 (고정 횟수 클럭 대기만) | 0 / 8 | `run_vhdl_validation.py` |
| `tb_mac_pe_vhdl` | 없음 (고정 횟수 클럭 대기만) | 0 / 5 | `run_vhdl_validation.py` |
| `tb_fft_npu_native_vhdl` | done 대기에 한도 (`for 20 us`, `for 1 us`) | 0 / 7 | `run_vhdl_validation.py` |
| `tb_pwm_scope_vhdl` | 2 ms (`timeout_proc`) | 6 / 9 | 목록에 없음 (따로 실행) |

- `tb_pwm_scope_vhdl`의 assert 6개는 report 문자열이 없다. 실패하면 어느 TC인지 로그에 나오지 않는다.
- `tb_pwm_scope_vhdl`은 회귀 러너 목록에 없어 자동 회귀에 들어가지 않는다.

### `tb_reset_sync_vhdl` 시제품 결과

자극, 기대값, 판정 기준은 그대로 두었다.

| 경우 | 현재 TB (첫 실패에서 종료) | 시제품 (실패 누적) |
|---|---|---|
| 정상 | TEST PASS | TC1 ~ TC3 PASS, assert 8개 통과, TEST PASS |
| 결함 V5 | `TC2 FAIL` 한 줄에서 멈춤 | TC2 2개 중 1개, TC3 4개 중 2개 실패, 처음 실패 TC2 |
| 결함 V6 | `TC1 FAIL`에서 멈춤 | TC1만 실패, TC2·TC3 통과 |
| 멈춤 (timeout 20 ns) | 감시 없음 | `TEST FAIL … timeout` |
| 실제 러너 | – | 정상 PASS(종료 코드 0), V5 FAIL(종료 코드 1) |

- xsim은 assert가 실패해도 종료 코드가 0이다. 그래서 러너는 `TEST PASS`/`TEST FAIL` 문구로 판정한다.
- `std.env.finish(status)`로 종료 코드를 바꿀 수 있는지는 미검증이다.

### 제안

- 시제품 방식을 TB 4개에 적용한다.
  - 대상 : TC별 PASS/FAIL, 실패 누적, 최종 집계, 시간 초과, 러너 종료 상태 연동.
- `tb_pwm_scope_vhdl` :
  - report 없는 assert 6개에 `TCn FAIL: …` 문자열을 붙인다. 실패 출력이 바뀌므로 승인이 필요하다.
  - 회귀 러너 목록에 넣는다. 러너 변경이다.
- 정할 것 : VHDL `assert`에는 else 블록이 없어 시제품은 `check(조건, "TCn FAIL: …")` procedure를 썼다.
  이것이 SV 표준의 "검사를 task로 숨기지 않는다"와 맞는지 정한다.

## 4. generic 범위 검사

아래 조건은 주석에만 있고 검사하는 assert는 없다.

| 파일 | generic | 조건 | 어기면 |
|---|---|---|---|
| `encoder_speed_rtl.vhd` | `COUNTS_FULL_SCALE`, `SAMPLE_HZ`, `CLK_HZ` | 1 ~ 8191, `CLK_HZ / (COUNTS_FULL_SCALE × SAMPLE_HZ)` < 2^20 | 경고 없이 값이 잘린다 |
| `fault_latch_rtl.vhd` | `CONSEC` | 1 ~ 255 (8비트 카운터) | 255 다음 0으로 넘친다 |
| `safety_supervisor_rtl.vhd` | `TRIP_CONSEC` | 1 ~ 255 (8비트 카운터) | 같다 |
| `unsigned_divider_rtl.vhd` | `WIDTH` | 2 ~ 64 (count 6비트) | 비트 수를 셀 수 없다 |
| `encoder_quadrature_rtl.vhd` | `TIMEOUT_MS`, `CLK_HZ` | (CLK_HZ / 1000) × TIMEOUT_MS < 2^31 | 정수 넘침 (어떻게 드러나는지 미검증) |
| `mpu_spi_fsm.vhd` | `CLK_HZ`, `SPI_HZ` | `SPI_HZ` ≥ 1, `CLK_HZ + 2 × SPI_HZ - 1` < 2^31 | 0 나누기 또는 정수 넘침 |

- 제안 : 각 architecture에 동시 assert `assert 조건 report "…" severity failure;`를 둔다.
  동시 assert는 elaboration 때 한 번 평가된다.
- 확인할 것 : 합성 netlist가 같은지 (미검증).
- 함께 정할 것 : SV판에도 같은 검사를 둘지 정한다.

## 5. 래퍼 생성기의 주석 처리 (`tools/generate_vhdl_wrappers.py`)

- 현재 : 생성기는 generic·port 절을 `;`와 `:`로 나눠 이름을 모으고, 괄호 짝을 셀 때 주석 안까지 읽는다.
  - 저장소 밖 사본에서 시험했다. 포트 주석에 `:`, `;`, 영문 단어가 있으면 오류 없이 주석 속 단어를 포트로 더했다.
    더해진 단어는 `Clock`, `input`, `from`, `FCLK_CLK0`이고 결과는 42개였다.
  - 짝 없는 괄호나 주석 속 `end entity;`가 있으면 생성기가 멈췄다.
  - 그래서 `fourier_motor_struct.vhd`와 `axi_vibration_struct.vhd`의 entity 안 주석은 한글과 숫자만 쓴다.
    머리말 `생성물`에 이 제약을 적었다.
- 제안 : 주석을 같은 길이의 공백으로 가린 사본에서 구조를 찾고, 복사는 원문에서 한다.
  - 시제품을 HEAD와 현재 struct 두 개에 돌렸다. 기존 생성기와 출력 파일 4개가 바이트까지 같았다.
  - 위 세 경우에서 generic 4개와 port 38개를 정확히 뽑았다.
- 함께 정할 것 : 커밋된 래퍼는 생성기 출력에 VSG 형식을 한 번 더 적용한 결과다.
  - 생성기를 다시 돌리면 연결은 같다. 다만 예약어 대소문자, 조건 괄호 같은 형식이 달라진다.
  - 생성기 출력을 표준 형식에 맞출지, 생성 절차에 VSG를 넣을지 정한다.

## 6. `bounded_count` 제거 (`fourier/vhdl/encoder_speed_rtl.vhd`)

- 현재 : 13비트 신호를 선언하고, `window_speed_comb_proc`에서 변수 `limited_count`를 대입만 한다.
  - 이 신호를 읽는 곳은 저장소에 없다.
  - SV판과 Verilog 참조에서는 같은 이름의 신호를 곱셈 입력으로 읽는다.
- 근거 : 신호와 대입을 지운 판을 xc7z020 out-of-context로 합성했다.
  netlist, LUT 260, FF 347, DSP 1, 경고가 지우기 전과 같다.
- 제안 : 선언과 대입 두 줄을 지운다.
- 검증 : 토큰 비교(두 줄만 다름), 회귀, 동등성, 합성 netlist.

## 7. 마지막 대입 우선 구조를 if/elsif로 (`fourier/vhdl/encoder_speed_rtl.vhd`)

- 현재 : 아래 process는 앞에서 대입하고 뒤의 조건 대입이 이기는 구조다. 우선순위는 주석에 적어 두었다.

  | process | 현재 우선순위 | if/elsif 형태 |
  |---|---|---|
  | `period_count_proc` | rst → pulse → 증가 | `if pulse … elsif (have_edge and 최댓값 아님) …` |
  | `window_count_proc` | rst → sample_tick → 증가 | `if sample_tick … elsif (pulse and 최댓값 아님) …` |
  | `period_speed_proc` | rst → 시간 초과 → divider_done | `if 시간 초과 … elsif divider_done …` |
  | `speed_snapshot_proc` | rst → pending 해제 → tick | 저장 값과 `speed_calc_pending`을 나눠야 같은 동작이 된다 |

- `speed_snapshot_proc`은 tick 클럭이면 pending 해제 클럭에도 값을 저장한다.
  한 if/elsif로 묶으면 이 저장이 빠지므로 저장 부분과 pending 부분을 나눈다.
- 검증 : 동등성 시험, 결함 주입, 합성 netlist 비교.
  netlist가 달라지면 시뮬레이션 근거로 판단한다 (형식 등가 도구 없음).

## 8. 엔코더 구조 정리 후보

- `speed_limit_comb_proc`이 고속 경로 2단계 값과 저속 경로 필터 목표를 함께 만든다. 경로별 두 process로 나눈다.
- 시간 초과 비교식 `period_count >= TIMEOUT_CLOCKS - 1`이 `period_speed_proc`와 `speed_snapshot_proc`에 따로 있다.
  조합 신호 하나로 모은다.
- process 배치가 데이터 흐름 순서가 아니다. 표준 7절 순서로 옮기면 파형 파일(VCD)의 선언 순서가 바뀐다.

## 9. VSG가 강제하는 읽기 값 집합체 배치 (`fourier/vhdl/axi_registers_rtl.vhd`)

- 현재 : STATUS, SPI_STATUS(두 바이트가 아닌 경우), QUAD_STATUS 읽기 값은 `(31 downto n => '0') & …` 집합체다.
  - 120자 안에 넣으려면 여러 줄로 나눠야 한다.
  - VSG 규칙 `sequential_009`, `sequential_402`는 한 가지 배치만 허용한다.
    `s_axi_rdata <=` 다음 줄에 `(`, 그다음 줄에 `31 downto 7 => '0'`, 그다음 `) & a &`로 이어지는 형태다.
    읽기 어렵다.
- 시도 : 두 규칙을 완화한 설정을 시험했으나 `sequential_402`가 여전히 실패했다. 그래서 `tools/vhdl_style.yaml`은 바꾸지 않았다.
- 제안 :
  - (가) 비트 배치를 상수나 별칭 신호로 먼저 만들고 대입은 한 줄로 쓴다. 구조 변경이라 별도 승인이 필요하다.
  - (나) VSG 코드 태그(`-- vsg_off`, `-- vsg_on`)로 이 부분만 규칙을 끈다. 이 규칙에 적용되는지는 미검증이다.

## 10. SV 동등성 TB 머리말의 옛 경로

아래 SV TB 머리말의 DUT 경로가 지금 저장소에 없는 파일을 가리킨다. 실제 파일은 `fourier/rtl/accel/`에 있다.
컴파일 목록은 러너가 따로 정하므로 주석만 틀린 것이다.

| TB | 머리말 경로 | 실제 경로 |
|---|---|---|
| `tb_fft64_features_equivalence.sv` | `fourier/rtl/fft/fft64_features.sv` | `fourier/rtl/accel/fft64_features.sv` |
| `tb_mac_pe_equivalence.sv` | `fourier/rtl/npu/mac_pe.sv` | `fourier/rtl/accel/mac_pe.sv` |
| `tb_npu_2pe_equivalence.sv` | `fourier/rtl/npu/npu_2pe.sv` | `fourier/rtl/accel/npu_2pe.sv` |
| `tb_vibration_core_equivalence.sv` | `fourier/rtl/core/vibration_core.sv` | `fourier/rtl/accel/vibration_core.sv` |

- 제안 : SV 주석 수정으로 따로 처리한다. SV 작성 표준의 승인 범위다.

## 11. 커밋된 구조도 산출물

- `docs/architecture`의 매니페스트와 `docs/state_diagrams/README.md`·매니페스트는 HEAD에서 다시 생성한 결과와 이미 다르다.
  형식 작업 전부터 그랬다.
- 형식 정리를 마친 파일로 다시 생성하면 다음이 바뀐다 (두 생성기 모두 PASS) :
  - 바꾼 VHDL 파일의 원본 해시
  - `port_connections.csv`의 한 칸 (`DOWNTO` → `downto`)
  - FFT 상태도의 `WRITE_STATE` 천이 조건 표기
    - `last_pair AND last_group AND last_stage` → `(last_pair and last_group and last_stage)`
    - 반대 조건은 `NOT ((…))`
    - VSG `if_002`가 조건 괄호를 요구하기 때문이다. 상태와 천이는 같다.
- 제안 :
  - 별도 커밋으로 다시 생성한다.
  - 생성기가 바깥 괄호를 벗기게 할지 함께 정한다. 이는 도구 변경이다.

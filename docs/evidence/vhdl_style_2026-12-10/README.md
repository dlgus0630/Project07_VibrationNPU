# VHDL 대표 파일 작성 형식 정리 (main, 2026-12-10)

`77ee98f`에서 VHDL 대표 파일 3개의 작성 형식을 정리하고 작성 표준을 등록했다. 정리 전 기준은 `72e5d0f`이다.
기능, 포트·generic, 비트 폭, 신호 연결, 클럭·리셋 구조, process 실행 구조, 시험 자극·기대값·판정은 바꾸지 않았다.
모두 Vivado/XSim 2024.2로 실행했고 구현과 보드 측정은 하지 않았다.

| 파일 | 내용 |
|---|---|
| `fourier/vhdl/encoder_speed_rtl.vhd` | 기능 RTL 대표 |
| `fourier/vhdl/fourier_motor_struct.vhd` | 구조 RTL 대표 (인스턴스 작성 형식의 기준) |
| `fourier/tb_vhdl/tb_reset_sync_vhdl.vhd` | TB 대표 |
| `docs/VHDL_CODING_STANDARD.md` | 작성 표준 |
| `docs/VHDL_FOLLOWUPS.md` | 형식 작업과 따로 진행할 항목 |
| `tools/vhdl_style.yaml` | VSG 설정 |

## 이 폴더

| 파일 | 내용 |
|---|---|
| `semantic_compare.txt` | 정리 전·후 의미 비교와 비교 도구 자기 시험 |
| `vhdl_validation.json` | `77ee98f`에서 `tools/run_vhdl_validation.py` 실행 (13개 PASS) |
| `sv_regression_validation.json` | `77ee98f`에서 `tools/run_sv_regression.py` 실행 (20개 PASS) |
| `fault_injection.txt` | 결함 6개, 결함·시험 쌍 10건의 정리 전·후 결과 줄 |
| `encoder_timing_probe.vhd`, `encoder_timing_events.txt` | 엔코더 주석의 에지 번호를 확인한 시뮬레이션과 그 출력 |

## 의미 비교 (`semantic_compare.txt`)

`tools/vhdl_semantic_compare.py`는 주석과 공백을 빼고 대소문자를 접은 토큰을 비교한다. 문자열과 문자 리터럴은
대소문자를 그대로 비교한다. 작성 표준 8절의 허용 변경만 지운 뒤 다시 비교한다.

| 파일 | 판정 | 뜻 |
|---|---|---|
| `encoder_speed_rtl.vhd` | SAME+DECL+PAREN(23→27)+REORDER(31개 중 26자리) | 묶음 선언 나눔, if 조건 괄호 4쌍 추가, architecture 선언부 안 선언 순서만 다르다 |
| `fourier_motor_struct.vhd` | SAME+DECL | 묶음 선언 나눔만 다르다 |
| `tb_reset_sync_vhdl.vhd` | SAME | 토큰이 같다 |

자기 시험에서 비트 폭, 속성 지정 위치, 일부만 감싼 괄호, 문장 순서, 문자열 대소문자, 감지 목록을 바꾼 사본은 모두 DIFF였다.
닫는 줄 이름의 값은 비교하지 않는다. 틀린 이름은 `xvhdl --2008`이 오류로 잡는 것을 확인했다.

## VSG

VSG 3.36.0, `vsg -f <파일> -c tools/vhdl_style.yaml --all_phases` : 대표 3개 모두 위반 0건.
정리 전(`72e5d0f`) 3개는 391, 191, 111건이었다 (대부분 예약어 대문자).

## 회귀

| 실행 | 결과 | 정리 전(`72e5d0f`) 실행과 비교 |
|---|---|---|
| `python3 -I tools/run_vhdl_validation.py` | 13개 PASS | 결과 파일 58개가 같다 (시각·장비·경로 줄 제외). JSON은 소스 SHA-256 3개와 시각만 다르다. |
| `python3 tools/run_sv_regression.py` | 20개 PASS | 결과 파일 101개 중 실행 폴더에 복사된 VHDL 소스 2개만 다르다. JSON은 소스 SHA-256 2개와 시각만 다르다. |
| `tb_pwm_scope_vhdl` (러너 밖 VHDL TB) | PASS | 같은 PASS 문구와 종료 시각(757070 ns). VCD의 신호 273개 값 변화 1,943,515건이 신호 이름별로 모두 같다. |

`tb_pwm_scope_vhdl`의 VCD는 바이트로는 다르다. 엔코더 신호 선언 순서가 바뀌어 VCD 변수의 선언 순서와 식별 기호가
달라졌기 때문이라, 신호 이름별 값 변화로 비교했다.

SV 회귀의 `tb_encoder_speed_hybrid_equivalence`는 SystemVerilog, Verilog 참조, VHDL 출력을 4개 설정에서 매 클럭 비교한다.
그중 `timeout 34` 설정(시간 초과 34클럭)에서 나눗셈 끝과 시간 초과가 같은 클럭인 경우 705번을 거쳐 PASS다.

## 합성

xc7z020clg400-1, out-of-context, 기본 generic. 4개 top의 netlist(`write_verilog -mode funcsim`)를 생성 시각과
출력 경로 주석을 빼고 정리 전 파일의 합성 결과와 비교했다. 합성 입력의 `encoder_speed_rtl.vhd`는 지금 파일과 주석만 다르다
(의미 비교 SAME).

| top | netlist | LUT | FF | 경고 |
|---|---|---:|---:|---:|
| `reset_sync` | 같다 | 0 | 2 | 1 |
| `encoder_speed_hybrid` | 같다 | 260 | 347 | 1 |
| `fourier_motor_control` | 같다 | 790 | 813 | 4 |
| `axi_vibration_top` | 같다 | 7298 | 2893 | 75 |

경고 수와 문구는 정리 전과 같다.

## 결함 주입 (`fault_injection.txt`)

결함 6개(V1 ~ V6)를 정리 전·후 사본에 같은 치환으로 넣고 같은 시험을 돌렸다. 결함·시험 쌍은 10건이다.
1·2·3차 실행 모두 10건 중 8건을 검출했고 결과 줄이 정리 전과 같다. 놓친 2건은 V1·V2의 `tb_motor_equivalence`이며,
같은 결함을 `tb_encoder_speed_hybrid_equivalence`가 검출한다.

1차 보고의 "시험 11건 중 9건 검출"은 잘못 옮긴 수다. 모든 실행 기록은 10건 중 8건이다. 11건·10건 검출은
지난 Package 작업(`docs/evidence/sv_style_2026-12-09`)의 VHDL 결함 H1 ~ H9 묶음의 수이며 이번 대표 파일 결함과 범위가 다르다.

## 엔코더 시점 확인 (`encoder_timing_probe.vhd`, `encoder_timing_events.txt`)

`encoder_speed_rtl.vhd` 주석의 에지 번호를 확인한 시뮬레이션이다. U_A(TIMEOUT_CLOCKS 500)와
시간 초과 경계 U_B(34), U_C(35) 세 개를 같은 입력으로 돌린다. 지금 커밋 파일로 다시 실행했고 출력이 이전 실행과 같다.

로그의 `edge n X = v`는 상승 에지 n에서 표본한 값이다. 그 값은 에지 n − 1에 정해졌다 (`enc_a`는 sync_reg(0)이
처음 표본한 에지). 주석의 에지 번호는 값이 정해지는 에지이므로 아래 표에서 한 에지씩 당겨 읽었다.

| 주석 | 로그 | 주석 기준 에지 |
|---|---|---|
| 표본 에지 S → S + 1에 pulse 생성, S + 2에 다른 순차 논리가 받음 | enc_a '1' 11, pulse '1' 13 | S = 11, 생성 12, 받음 13 |
| pulse를 받은 에지 E → busy E + 1, done E + 33, period_speed E + 34 | 둘째 펄스 pulse 33, busy 35, done 67, pspeed 68 | E = 33, busy 34, done 66, 반영 67 |
| 나눗셈 중 펄스는 요청하지 않음 | 셋째 펄스 pulse 43, start 없음 | |
| sample_tick 에지 T → T + 1에 speed, speed_valid | tick 85, valid·speed 87 | T = 85, 갱신 86 |
| E ~ E + 34 사이 rst → 반영 없이 0 | pulse 119, rst 126, busy '0' 127, pvalid 없음 | E = 119, E + 7 rst로 취소 |
| TIMEOUT_CLOCKS ≤ 34이면 시간 초과가 이김, 35이면 E + 34 반영 뒤 E + 35에 0 | pulse 194, done 228, U_B pspeed 0 유지, U_C pspeed 3982 229 → 0 230 | E = 194, 반영 228, U_C 0은 229 |

준안정과 실제 입력의 관측 지연은 시뮬레이션으로 확인할 수 없어 RTL 구조로만 적었다.

## 생성기

- `tools/generate_vhdl_wrappers.py` : 저장소 사본에서 실행. 생성 래퍼의 연결 42개(generic 4, port 38)가 커밋본,
  정리 전 생성본, 정리 뒤 생성본에서 같다. `axi_vibration_top.vhd` 생성본은 바이트가 같다.
- `tools/render_signal_architecture.py`, `tools/render_state_diagrams.py` : 저장소 사본에서 실행해 둘 다 PASS.
  정리 전 결과와 비교하면 매니페스트 해시와 `port_connections.csv`의 한 칸(`DOWNTO` → `downto`)만 다르다.
  커밋에는 생성 결과를 넣지 않았다.

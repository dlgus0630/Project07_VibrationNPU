# SystemVerilog 작성 형식 정리 (main, 2026-12-09)

승인한 대표 RTL(`fourier/rtl/motor/encoder_speed_hybrid.sv`)과 대표 TB(`fourier/tb/unit/tb_encoder_speed_hybrid.sv`)의 작성 형식을 main의 SystemVerilog 파일에 적용했다. 기능, 구조, 포트, 비트 폭, FSM, 리셋·타이밍, 자극, 기대값, 판정 문구는 바꾸지 않았다. 모두 gate 밖에서 Vivado/XSim 2024.2로 실행했고 구현과 보드 측정은 하지 않았다.

## 커밋

| 커밋 | 내용 | 파일 |
|---|---|---:|
| `9acde79` | main RTL 작성 형식 정리 | 10 |
| `6b46f64` | main TB 작성 형식 정리 (단위 9, 동등성 10, VHDL판용 10) | 29 |
| `16e39ce` | main Package 작성 형식 정리 (Package 8, `fft64_features.sv` 머리말 수치 설명) | 9 |

`tb_encoder_speed_hybrid.sv`는 이 작업 전에 승인한 판이라 그대로 두었다.

## 대상에서 뺀 파일

| 파일 | 까닭 |
|---|---|
| `fourier/rtl/pkg/generated/constants_pkg.sv` | `tools/generate_constants.py`의 출력이다. 손으로 고치지 않고 생성기도 바꾸지 않았다. |
| `reference/verilog_2026-09/` (`.v` 24개) | 비교 기준으로 둔 Verilog 참조 사본 |
| `docs/study/reference/` (15개), `docs/evidence/readability_complete_2026-11-15/` (4개) | 공부용 참조와 지난 증거 사본 |
| `build/` | 실행 산출물 |

## 토큰 비교 (`token_compare.txt`)

정리 전 커밋 `e3eb5c4`와 지금 파일을, 주석과 공백을 뺀 토큰으로 비교했다. 47개 결과는 다음과 같다.

| 판정 | 개수 | 뜻 |
|---|---:|---|
| SAME | 26 | 토큰이 모두 같다. 속성 `(* … *)` 안의 줄 나눔도 공백으로 본다. |
| SAME+DECL+BLOCK | 20 | 더한 `begin`/`end`만 다르고, 더한 블록마다 문장이 하나다. 한 줄에 여러 개 쓴 선언을 나눈 것도 같은 형으로 본다. |
| DIFF | 1 | `encoder_speed_hybrid.sv` : 승인한 대표 RTL이라 프로세스 순서를 다시 짰다. 합성 netlist가 같다(아래). |

## 회귀

| 실행 | 결과 | 비교 |
|---|---|---|
| `python3 tools/run_sv_regression.py` (`sv_regression_validation.json`) | 20개 PASS | 로그와 출력 데이터가 정리 전 실행과 같다. 시각, 장비 정보, socket 번호, CPU 시간, `$finish` 줄 번호, 컴파일 산출물 `xsim.mem`만 다르다. |
| `python3 tools/run_vhdl_validation.py` (`vhdl_validation.json`) | 13개 PASS | 같은 기준으로 같다. |

두 JSON의 입력 SHA-256(SystemVerilog 회귀 93개, VHDL 64개)은 `16e39ce`의 파일과 모두 같다.

## 합성 비교

xc7z020clg400-1, out-of-context, 기본 parameter. `axi_vibration_top`, `encoder_quadrature`, `encoder_speed_hybrid`, `reset_sync` 4개 top의 netlist(`write_verilog -mode funcsim`)를 머리 주석을 빼고 비교했다.

| 비교 | 결과 |
|---|---|
| RTL 정리 전 → 정리 뒤 (`9acde79`) | 4개 모두 같다. |
| RTL 정리 뒤 → Package 정리 뒤 (`16e39ce`) | 4개 모두 같다. 사용률 보고서는 날짜와 경로 줄만 다르다. |

## 오류 주입 (`fault_injection_tb.txt`, `fault_injection_speed.txt`)

설계에 오류를 하나씩 넣고 TB 정리 전·후로 같은 시험을 돌렸다. 넣은 뒤에는 원래대로 되돌리고 파일 비교로 확인했다.

| 묶음 | 결과 |
|---|---|
| SystemVerilog RTL 9개 (R1, M1, N1, F1, V1, P1, A1, Q1, D1), 단위·동등성 TB 18건 | 18건 모두 검출, 정리 전·후 결과 줄이 같다. |
| VHDL 9개 (H1 ~ H9), VHDL판용 TB 11건 | 10건 검출. 결과 줄은 9건이 같고, H1·H5의 `tb_fft_npu_vhdl` 2건은 xsim이 이름 없는 `initial`에 붙이는 줄 번호 이름(`Initial71_2` → `Initial99_2`)만 다르다. |
| `encoder_speed_hybrid` 8개 (S1 ~ S8), 단위·동등성 TB 16건 | 16건 모두 검출, 이전 결과와 문구까지 같다. |

못 잡은 H8은 `motor_run_control_rtl.vhd`의 `enabled` 식에서 `NOT stop_button`을 뺀 경우다. `stop_button`은 리셋 동기화기(`async_reset <= NOT reset_n OR stop_button`)로 `rst`를 바로 올리므로 이 항은 원래 중복이고 출력이 바뀌지 않는다. 정리 전 TB도 같은 결과다.

Package 정리는 토큰이 모두 같아 오류 주입을 다시 하지 않았다.

## 알려진 사항 (이번 작업에서 고치지 않음)

- 합성 경고는 정리 전·후 개수와 내용이 같다 (`axi_vibration_top` 94, `encoder_quadrature` 3, `encoder_speed_hybrid` 5, `reset_sync` 3건). 그중 `encoder_speed_hybrid`의
  `filter_step_up_reg`·`filter_step_down_reg`를 32비트에서 13비트로 줄였다는 경고(Synth 8-3936)는 원래부터 있던 것이다.
- PASS·FAIL 문구가 120자를 넘는 `$display` 줄은 판정 문구를 바꾸지 않으려고 그대로 두었다.
- `` `timescale``은 있던 파일에 그대로 두었다.

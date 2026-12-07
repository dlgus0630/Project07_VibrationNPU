# SystemVerilog 이전 회귀 (2026-12-07)

모듈을 하나씩 SystemVerilog로 옮기고, 옮길 때마다 Verilog 참조(`reference/verilog_2026-09/rtl/`)와 VHDL 설계에 같은 입력을 넣어 비교했다. 모두 gate 밖에서 `python3 tools/run_sv_regression.py`로 실행한 XSim 시뮬레이션이며, 합성·구현·보드 측정은 하지 않았다. SystemVerilog 코드는 `--relax` 없이 elaboration했다(컴파일·elaboration 경고 0건).

| 모듈 | 단위 시험 | Verilog 참조·VHDL 동등성 | 오류 주입 확인 | 출처 |
|---|---|---|---|---|
| `reset_sync` | PASS (TC1~TC4, SVA 해제 검사 3회) | PASS (1 ns마다 200,030회 : 전원 투입 구간 30회와 무작위 구간 200,000회, 인가·해제 12,537번, 1 ps 펄스 2,983번) | 동기화 단수 3, 전원 투입 값 0 모두 두 시험에서 실패 | XSim, SystemVerilog (2026-12-07) |
| `mac_pe` | PASS (TC1~TC7, 65,536쌍 전수, SVA 검사 rst 2·clear 65,538·누산 65,538·유지 4회) | PASS (리셋 전 1회와 매 클럭 200,000회, rst+clear 383번, clear+enable 18,387번, bias 끝값 적재 3,102번, INT32 wrap 1,494번) | 곱 0 확장, clear를 rst보다 우선 모두 두 시험에서 실패 | XSim, SystemVerilog (2026-12-07) |

## reset_sync

- 파일 : `reset_sync/validation.json`(소스 SHA-256 포함), `reset_sync/*_console.txt`
- 전원 투입 구간 : 세 판 모두 전원 투입 값이 1이다(Verilog `initial reset_pipe = 2'b11`, VHDL `:= "11"`, SystemVerilog 선언 초기값 `'1`). 처음 시험은 0.25 ns부터 비교했지만 같은 시드에서 첫 자극이 9.5 ns(1 ps 펄스)라, 인가 없이 15 ns에 저절로 풀리는 구간을 지나지 않았다. 그래서 무작위 구간 앞에 자극 없는 30 ns를 두고, 세 판이 같은지와 함께 기대값(두 번째 상승 에지 전 1, 뒤 0)도 확인한다. 결과는 1이 15회, 해제 뒤 0이 15회다.
- 오류 주입 (동등성 시험은 전원 투입 구간을 넣은 뒤 다시 돌린 결과) :

  | 바꾼 곳 | 단위 시험 | 동등성 시험 |
  |---|---|---|
  | `STAGES` 2 → 3 | "TC2 not released on second clock" (25 ns) | 15.25 ns에서 sv=1, ref=0, vhd=0 |
  | 전원 투입 값 `'1` → `'0` | "TC1 power-on reset missing" (1 ps 비교) | 0.25 ns에서 sv=0, ref=1, vhd=1 |

  확인한 뒤 원래대로 되돌리고(파일 비교로 확인) 다시 돌린 결과가 위 PASS다.
- 시험을 만들면서 고친 점
  - 1 ns보다 짧은 지연은 `realtime`으로 둔다. `time`은 정수형이라 1 ns 단위에서 1 ps가 0으로 잘려, 에지와 같은 시각에 확인하는 경합이 생겼다.
  - XSim은 클럭 사이의 짧은 펄스로 `disable iff`가 진행 중인 검사를 끝내지 않았다. 그래서 해제 검사(A2)는 TB 기준 카운터와 매 에지를 비교하는 방식으로 썼다.
  - XSim은 `$urandom(seed)`로 시드를 주는 방식을 지원하지 않아, 시드 변수를 쓰는 `$random(seed)`로 난수를 만든다.

## mac_pe

- 파일 : `mac_pe/validation.json`(이 실행은 reset_sync 시험 2개도 함께 돌렸다), `mac_pe/*_console.txt`
- 공통 정수 형은 `fourier/rtl/pkg/vibration_types_pkg.sv`(INT8·INT16·INT32)에 두었다.
- 리셋 전 구간 : 세 판 모두 acc에 초기값이 없다(Verilog `reg`, VHDL 기본값 `U`, SystemVerilog `logic`). 첫 상승 에지(5 ns) 전 1 ns에 비교해 셋 다 `xxxxxxxx`로 같았고, 리셋 두 클럭 뒤 셋 다 0이었다.
- 무작위 구간 : rst·clear·enable을 서로 독립으로 뽑아 우선순위 조합을 모두 만들었다. wrap 횟수는 TB가 64비트로 계산한 합이 INT32 범위를 넘은 누산 횟수다.
- 단위 시험에 더한 것 : 원래 TB(VHDL TC1~TC5, 옛 `tb_mac.sv` 전수)에는 rst와 clear가 함께 1인 경우가 없어 TC7(rst 우선)을 넣었다. SVA 기대값은 DUT와 다른 방식(32비트 int 연산)으로 계산한다.
- 오류 주입 :

  | 바꾼 곳 | 단위 시험 | 동등성 시험 |
  |---|---|---|
  | 곱을 부호 확장 대신 0 확장 (`int32_t'(unsigned'(product))`) | "TC3 signed product" (30 ns) | cycle 2에서 sv=8000e989, ref=vhd=7fffe989 |
  | clear를 rst보다 먼저 검사 | "TC7 rst priority over clear and enable" (70 ns) | cycle 71에서 sv=595d6fb2, ref=vhd=00000000 |

  두 번째 오류는 TC7이 없으면 단위 시험에서 드러나지 않는다. 확인한 뒤 원래대로 되돌리고(파일 비교로 확인) 다시 돌린 결과가 위 PASS다.

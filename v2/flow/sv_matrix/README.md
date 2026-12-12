# v2 0-1 : SystemVerilog 도구 호환 매트릭스

상태 : 14개 행(R01 ~ R14, 사례 17개)을 모두 시험했다(2026-12-13). 행별 판정과 규칙은 `v2/docs/sv_subset.md`에 있다. 결정은 7절(A·B·C)과 8절(B 확장·D·E)에 있다. 0-1 결과는 2026-12-13에 승인되었다.

## 1. 목적

v2 코어 RTL에 쓸 SV 문법 범위를 도구별 실측으로 정한다. "이 문법을 쓰면 FPGA 흐름, 오픈소스 검증, ASIC 흐름 앞단이 모두 같은 회로를 만든다"를 행마다 확인한다. 결과는 `v2/docs/sv_subset.md`(사용·금지 목록)로 정리하고, 린트 단계를 실행기에 넣는 근거로 쓴다.

## 2. 도구 (열)

| 열 | 도구 | 하는 일 | 통과 기준 |
|---|---|---|---|
| xsim | Vivado 2024.2 xvlog·xelab·xsim | RTL과 TB 시뮬레이션 | `sim_runner.judge_simulation`이 PASS |
| viv_syn | Vivado 2024.2 `synth_design` (out of context, xc7z020clg400-1) | 합성 뒤 `write_verilog -mode funcsim` 넷리스트를 같은 TB로 xsim | 합성 오류 0, 넷리스트 시뮬레이션 PASS |
| vl_lint | Verilator 5.055 `--lint-only -Wall` | 문법·경고 검사 | 오류 0 (경고는 기록) |
| vl_sim | Verilator 5.055 `--binary --timing` | RTL과 TB 시뮬레이션 | 종료 코드 0, `TEST PASS` 줄 하나, `%Error` 없음 |
| ys_sv | Yosys 0.71 `read_verilog -sv` → `synth` → `write_verilog` | 넷리스트를 같은 TB로 xsim | 오류 0, 넷리스트 시뮬레이션 PASS (참고용, 판정에 쓰지 않는다 : 결정 C) |
| ys_slang | Yosys 0.71 + slang 플러그인 `read_slang` → 이하 같음 | 같음 | 같음 |
| sv2v_ys | sv2v 0.0.13 → Yosys `read_verilog` → 이하 같음 | 같음 | 같음 |
| sby | SymbiYosys v0.71, 앞단 slang(`read_slang -D FORMAL`), 엔진 `smtbmc yices`, prove 모드 (형식 검증 행 R11 ~ R13만) | 작업 두 개 : 참 속성 증명, 음성 사례의 거짓 속성 반례 | 참 속성 작업 PASS이고 거짓 속성 작업 FAIL(반례)이면 PASS. 어느 작업이든 끝까지 못 돌면 ERROR |

- 넷리스트 시뮬레이션은 모두 xsim으로 한다. TB를 돌리는 시뮬레이터를 하나로 고정해서, 결과 차이가 합성 앞단에서만 나오게 하려는 것이다.
- ASIC 흐름(OpenROAD-flow-scripts)의 앞단은 Yosys다. 결정 C에 따라 0-2 전까지는 ys_slang 열을 ASIC 앞단의 대리 결과로 보고, sv2v_ys 열을 예비 경로로 본다. OpenROAD 설치와 slang 지원 여부는 0-2에서 확인한다.
- 도구 위치는 저장소 밖 `~/tools`다(설치 기록 `~/tools/INSTALLED.txt`). 실행기는 전체 경로로 부른다.

## 3. 문법 (행)

04 지시서 §4.1의 행이다. "제안"은 지시서가 제안한 판정이고, 매트릭스 결과로 확정한다.

| 행 | 문법 | 제안 | 시험 방법 |
|---|---|---|---|
| R01 | `logic`, `always_ff`, `always_comb`, 이름 붙인 블록, 선언하지 않은 net 검출 | 사용 | 카운터 하나. 음성 사례 : 선언하지 않은 net 두 곳(연속 대입 왼쪽, 인스턴스 포트 연결)을 vl_lint가 `IMPLICIT`로 잡는지 (결정 A) |
| R02 | `package`, 모듈 머리 `import`, `localparam`, `typedef` (스칼라) | 사용 | 패키지 상수로 폭을 정한 레지스터 |
| R03 | `typedef enum` 상태 기계 | 사용 | 3상태 FSM, 상태 출력 |
| R04 | `typedef struct packed` (패키지 안, 포트에 사용) | 안쪽 모듈 포트만 사용 (결정 B) | R04a : 최상위는 평범한 벡터 포트, 안쪽 모듈 사이를 구조체 포트로 연결. R04b : 최상위 포트에 구조체 (대표 사례였던 것, △ 기록용) |
| R05 | 다차원 packed 배열 `logic [3:0][7:0]` | 사용 | 바이트 선택과 전체 대입 |
| R06 | `generate` for·if, `$clog2`, `parameter int` | 사용 | 매개변수로 폭과 단 수가 바뀌는 지연선 |
| R07 | `function automatic` | 사용 | 포화 덧셈 함수 |
| R08 | `interface`, `modport` | 금지 | 감싸는 최상위 안에서 인터페이스로 두 모듈 연결 |
| R09 | `unique case`, `priority case` | 금지 | 해당 없는 값이 들어왔을 때 도구별 동작 |
| R10 | `'0`, `'1`, `'x` 채움 | `'x` 대입만 금지 | 각 채움의 합성 결과 |
| R11 | 즉시 assert와 `$past` (`` `ifdef FORMAL`` 안) | 형식 검증 전용 | sby 증명과 다른 도구에서 무시되는지 |
| R12 | 동시 assert `property … \|-> ##n` | 형식 검증 전용 | sby 증명, xsim·Verilator 시뮬레이션 |
| R13 | `bind` | 형식 검증 전용 | 검사 모듈을 설계 밖에서 붙임 |
| R14 | unpacked 배열 포트 | 금지 | 포트 배열을 받아 더함 |

## 4. 칸 기호

| 기호 | 뜻 |
|---|---|
| ○ | 그대로 통과 |
| △ | 통과했지만 이 문법 때문에 경고가 나거나 우회가 필요했다 (내용을 칸 아래에 적는다) |
| × | 거부했거나, 받아들였지만 결과가 틀렸다 (넷리스트 시뮬레이션 FAIL 포함) |
| — | 해당 없음 |

경고의 분류(○와 △)는 사람이 로그를 읽고 정한다. 실행기는 상태와 경고 수, 로그 위치만 모은다.

## 5. 파일

| 위치 | 내용 |
|---|---|
| `cases/rNN_*.sv` | 행마다 시험 대상 모듈 (패키지가 있으면 `rNN_*_pkg.sv`로 따로) |
| `cases/negative/rNN_*.sv` | 음성 사례. 도구가 잡아야 하는 잘못을 일부러 넣은 파일이며 정상 설계가 아니다. 매트릭스 칸이 아니라 요약의 음성 사례 절에 따로 적는다 |
| `tb/tb_rNN_*.sv` | 행마다 TB. RTL과 같은 TB로 넷리스트도 시뮬레이션한다 |
| `vivado_synth.tcl` | viv_syn 열의 Vivado 배치 스크립트 |
| `run_sv_matrix.py` | 열마다 함수 하나. 행은 `Case`, 형식 검증 행은 `Formal`(참·거짓 속성 작업의 최상위와 소스, 깊이)로 정의한다. 결과는 `build/sv_matrix/run_*/`(Git 제외)에 남긴다. 사용 : `python3 -B v2/flow/sv_matrix/run_sv_matrix.py [--case 행 이름]` |

TB와 RTL은 Project07 SV 작성 표준(승인된 `encoder_speed_hybrid.sv`, `tb_encoder_speed_hybrid.sv`)을 따른다.

## 6. 판정의 한계

- 행마다 작은 시험 하나다. "이 쓰임새에서 통과했다"는 뜻이고, 그 문법의 모든 쓰임새를 보장하지 않는다.
- 넷리스트 시뮬레이션은 TB가 보는 출력만 비교한다. 등가성 검사(eqy)는 이 단계에 넣지 않는다.
- 도구 버전이 바뀌면 다시 돌린다. 이번 결과는 2절의 버전에만 해당한다.

## 7. 결정 (2026-12-12)

R04 대표 사례 결과를 보고 정했다.

| 결정 | 내용 | 까닭 |
|---|---|---|
| A | `` `default_nettype none``을 쓰지 않는다. 선언하지 않은 net은 vl_lint(`--lint-only -Wall`)의 `IMPLICIT` 경고로 잡는다. 실제로 잡는지는 R01 음성 사례로 확인한다 | Vivado 2024.2의 xvlog와 `synth_design`이 `none` 아래의 `input logic clk`를 오류로 처리했다(VRFC 10-1103, Synth 8-6735). 승인된 표준의 포트 형식 `input logic`을 그대로 쓰기 위해서다 |
| B | 따로 합성되는 블록(OOC 합성, IP, ASIC 매크로 경계)의 최상위 포트는 평범한 벡터로 쓴다. 구조체 포트는 그 안쪽 모듈 사이에서만 쓴다 | Vivado funcsim 넷리스트가 구조체 포트를 필드별 포트(`\in_sample[data]` 등)로 나눠, 같은 TB를 그대로 붙일 수 없었다. 변환 모듈을 끼우면 TC1~TC5가 통과해 회로는 맞았다 |
| C | 오픈소스·ASIC 앞단은 slang(`read_slang`)으로 하고 sv2v를 예비로 둔다. 모듈 머리 `import`는 바꾸지 않는다. ys_sv 열은 참고용으로 돌린다 | Yosys `read_verilog -sv`가 모듈 머리의 `import`를 받지 않았다(`unexpected TOK_IMPORT`). 도구 한계 때문에 승인된 작성 방식을 바꾸지 않는다 |

시험 방법 : 한 행에 다른 행의 문제가 섞이지 않도록, 각 행에는 시험할 문법 하나와 앞 행에서 ○로 확인된 문법만 쓴다. 그래서 R01부터 차례로 시험한다.

## 8. 결정 (2026-12-13)

R05·R08·R14 결과를 보고 정했다.

| 결정 | 내용 | 까닭 |
|---|---|---|
| B 확장 | 따로 합성되는 블록의 최상위 포트는 1차원 벡터 `logic [N-1:0]`만 쓴다. 구조체와 다차원 packed 배열은 안쪽 모듈 사이에서만 쓴다 | Vivado funcsim 넷리스트가 `logic [3:0][7:0]` 최상위 포트도 `\word_in[3]` ~ `\word_in[0]`으로 나눴다(R05b). 안쪽 모듈 사이에 두면 최상위 포트가 `[31:0]`로 나왔다(R05a) |
| D | `interface`, `modport`를 쓰지 않는다 | 판정 열은 모두 받았다(R08). 그러나 결정 B 때문에 최상위 포트로 쓸 수 없고, 안쪽 연결은 구조체 포트(R04a)로 같은 일을 할 수 있으며, 넷리스트·ILA에서 이름이 `\link\.data`처럼 바뀐다 |
| E | unpacked 배열 포트를 쓰지 않는다. packed 2차원으로 대신한다 | 최상위에서는 도구마다 포트 모양이 달라졌다(R14b). 안쪽에서는 받았지만(R14a) packed 2차원 포트(R05a)로 같은 일을 할 수 있어, 포트 규칙을 "포트에는 packed 형식만"으로 단순하게 둔다 |

# v2 코어 RTL의 SystemVerilog 사용 범위

상태 : 승인 (2026-12-13). 0-1 SV 도구 호환 매트릭스의 14개 행(R01 ~ R14, 사례 17개)을 모두 시험한 결과다. 승인 뒤 0-2 준비로 R15·R16을 더했고, 이 두 행은 추천안 일괄 승인(2026-12-13)에 따라 적용한다. R17 ~ R22는 빠진 문법 후보 목록에서 v2 코어가 쓸 것을 골라 더한 행이다(`flow/sv_matrix/README.md` 9절). 이 여섯 행의 판정과 거기서 나온 3절 규칙은 2026-12-14에 작업자가 승인했다.

## 1. 기준

- 시험 방법, 열의 통과 기준, 결정은 `flow/sv_matrix/README.md`에 있다(A·B·C는 7절, B 확장·D·E는 8절).
- 판정 열 : xsim, viv_syn, vl_lint, vl_sim, ys_slang, sv2v_ys. ys_sv는 참고 열이다(결정 C).
- 판정은 아래 도구 버전에만 해당한다. 버전이 바뀌면 매트릭스를 다시 돌린다.

| 도구 | 버전 |
|---|---|
| Vivado (xsim, synth_design) | 2024.2 |
| Verilator | 5.055 |
| Yosys | 0.71+234 |
| slang 플러그인 | slang 12.1.0+42710c788 |
| sv2v | 0.0.13 |
| SymbiYosys | v0.71-7 |

## 2. 행별 판정

최종 전체 실행 : `build/sv_matrix/run_yukzwnpc` (2026-12-13, 25개 사례). R01 ~ R14의 17개 사례는 0-1 승인 때의 `run_sufasc62`와 칸 상태가 같다. R15·R16은 0-1 승인 뒤 0-2 준비로, R17 ~ R22는 그 뒤 README 9절에 따라 더한 행이다. R17 ~ R22를 넣기 전의 19개 사례는 직전 전체 실행 `run__zv1tjk7`과 칸 상태, 경고 수, 사유가 같다.

칸 기호 : ○ 그대로 통과, △ 통과했지만 경고나 우회가 필요함, × 거부했거나 결과가 틀림, — 해당 없음 (README 4절).

| 행 | 문법 | xsim | viv_syn | vl_lint | vl_sim | ys_slang | sv2v_ys | ys_sv (참고) | 판정 |
|---|---|---|---|---|---|---|---|---|---|
| R01 | `logic`, `always_ff`, `always_comb`, 이름 붙인 블록 | ○ | ○ | ○ | ○ | ○ | ○ | ○ | 사용 |
| R02 | `package`, 모듈 머리 `import`, `localparam`, `typedef` (스칼라) | ○ | ○ | ○ | ○ | ○ | ○ | × | 사용 |
| R03 | `typedef enum` 상태 기계 | ○ | ○ | ○ | ○ | ○ | ○ | × | 사용 |
| R04a | `typedef struct packed`, 안쪽 모듈 사이 포트 | ○ | ○ | ○ | ○ | ○ | ○ | × | 사용 |
| R04b | `typedef struct packed`, 최상위 포트 | ○ | △ | ○ | ○ | ○ | ○ | × | 최상위 포트에는 쓰지 않음 (결정 B) |
| R05a | 다차원 packed `logic [3:0][7:0]`, 안쪽 모듈 사이 포트 | ○ | ○ | ○ | ○ | ○ | ○ | ○ | 사용 |
| R05b | 다차원 packed `logic [3:0][7:0]`, 최상위 포트 | ○ | △ | ○ | ○ | ○ | ○ | ○ | 최상위 포트에는 쓰지 않음 (결정 B, 2026-12-13 확장) |
| R06 | `generate` for·if, `$clog2`, `parameter int unsigned` | ○ | ○ | ○ | ○ | ○ | ○ | ○ | 사용 |
| R07 | `function automatic` (모듈 안, `return`) | ○ | ○ | ○ | ○ | ○ | ○ | × | 사용 |
| R08 | `interface`, `modport` (안쪽 모듈 사이) | ○ | ○ | ○ | ○ | ○ | ○ | × | 금지 (결정 D) |
| R09 | `unique case`, `priority case` | ○ | × | ○ | × | ○ | × | × | 금지 |
| R10 | `'0`, `'1` 채움 / `'x` 대입 | ○ | ○ | ○ | ○ | ○ | ○ | ○ | `'0`·`'1` 사용, `'x` 대입 금지 (메모 참고) |
| R14a | unpacked 배열 포트 (안쪽 모듈 사이) | ○ | ○ | ○ | ○ | ○ | ○ | × | 금지 (결정 E) |
| R14b | unpacked 배열 포트 (최상위) | ○ | △ | ○ | ○ | × | × | × | 금지 |
| R11 | 즉시 `assert`와 `$past` (`` `ifdef FORMAL`` 안) | — | — | — | — | — | — | — | 형식 검증 전용 (2026-12-13 확인) |
| R12 | 동시 assertion `property … \|-> ##n` | — | — | — | — | — | — | — | 쓰지 않음, 즉시 `assert` + `$past`로 씀 (2026-12-13 확인). sby × |
| R13 | `bind` (검사 모듈을 설계 밖에서 붙임) | — | — | — | — | — | — | — | 형식 검증 전용. sby ○ |
| R15 | `logic signed`, signed 곱셈·덧셈, 크기 캐스트 `26'(x)`로 부호 확장, `>>>` | ○ | ○ | ○ | ○ | ○ | ○ | ○ | 사용 (2026-12-13 추가) |
| R16 | 모듈 안 unpacked 메모리 배열 `mem [2**ADDR_W]`, 변수 인덱스 동기 쓰기·조합 읽기 | ○ | ○ | ○ | ○ | ○ | ○ | ○ | 사용 (2026-12-13 추가). 포트에는 쓰지 않음 (결정 E) |
| R17 | 패키지 `typedef`의 signed 형(`int8_t`·`int16_t`·`int32_t`), 이름 형 캐스트 `int32_t'(x)`, 안쪽 모듈의 signed 형 포트 | ○ | ○ | ○ | ○ | ○ | ○ | × | 사용 (2026-12-13 추가, 2026-12-14 승인). 최상위 포트는 1차원 벡터 (결정 B) |
| R18 | 식 규칙 : 부분 선택 결과의 부호, 폭이 다른 signed 비교, 단항 음수의 폭, 연결 안의 곱, `?:`의 두 값, signed·unsigned 섞인 비교 | ○ | ○ | ○ | ○ | ○ | ○ | ○ | 도구가 모두 IEEE 규칙대로 계산함 (2026-12-13 추가, 2026-12-14 승인). 3절의 식 규칙을 따름 |
| R19 | 가변량 `>>>`·`<<`, 축약 OR | ○ | ○ | ○ | ○ | ○ | ○ | ○ | 사용 (2026-12-13 추가, 2026-12-14 승인) |
| R20 | 가변 위치 부분 선택 `[base +: 8]` 읽기와 바이트 쓰기 | ○ | ○ | ○ | ○ | ○ | ○ | ○ | 사용 (2026-12-13 추가, 2026-12-14 승인) |
| R21 | 모듈 안 메모리의 동기 읽기, 같은 주소를 읽는 중 쓰기(옛 값) | ○ | ○ | ○ | ○ | ○ | ○ | ○ | 사용 (2026-12-13 추가, 2026-12-14 승인) |
| R22 | 반복 횟수가 상수인 절차적 `for` (함수, `always_ff` 리셋, `always_comb`) | ○ | ○ | ○ | ○ | ○ | ○ | × | 사용 (2026-12-13 추가, 2026-12-14 승인) |

R11 ~ R13의 검사 구문은 `` `ifdef FORMAL`` 안에 있어 sby 밖 열에서는 컴파일되지 않았다. 그 열들은 같은 파일의 회로 부분만 돌렸으므로(R13은 R01의 설계와 TB를 다시 돌렸다) 해당 없음으로 적는다. 판정은 sby 결과로 한다.

### R01 메모

- 실행 : `build/sv_matrix/run__o8uh819` (2026-12-12). TB `tb_r01_counter` TC1~TC6이 모든 열에서 같은 `TEST PASS` 줄을 냈다.
- 경고 : viv_syn의 `WARNING: [Synth 8-7080] Parallel synthesis criteria is not met` 한 줄. 문법과 무관한 합성 진행 안내라 ○로 본다.
- 음성 사례(결정 A) : `cases/negative/r01_implicit_net.sv`의 선언하지 않은 net 두 곳을 vl_lint가 모두 `%Warning-IMPLICIT`로 잡았다(연속 대입 왼쪽 29행, 인스턴스 포트 연결 37행).
- 거짓 PASS 대조 : 저장소 밖 사본에서 `at_max` 비교값을 15에서 14로 바꾸자 xsim과 Verilator 모두 TC4에서만 FAIL을 냈다.

### R02 ~ R04 공통

- 실행 : `build/sv_matrix/run_hjahoptm` (2026-12-13, R01 ~ R04b 전체 실행).
- 경고 : 행마다 viv_syn의 `Synth 8-7080` 한 줄뿐이다(R01과 같은 안내). 나머지 열의 경고는 0이다.
- ys_sv × : 모두 모듈 머리 `import`에서 `syntax error, unexpected TOK_IMPORT`로 멈췄다. 참고 열이라 판정에 쓰지 않는다(결정 C).

### R02 메모

- 패키지의 `localparam int unsigned DATA_W`, `typedef logic [DATA_W-1:0] data_t`, `localparam data_t LIMIT_VALUE`를 포트와 비교에 썼다. 비교 상수를 `data_t` 형으로 두어 vl_lint 폭 경고가 없었다.
- 거짓 PASS 대조 : 비교값을 45에서 44로 바꾸자 TC2·TC3만 FAIL.

### R03 메모

- Vivado는 상태 레지스터를 FSM으로 인식해 one-hot으로 다시 인코딩했다(`Synth 8-802`, `Synth 8-3354`, 00·01·10 → 001·010·100). 그래도 넷리스트 시뮬레이션의 `state_code`는 TC1 ~ TC7에서 RTL과 같았다.
- Yosys(ys_slang, sv2v_ys)는 상태 레지스터가 포트로 나가므로 인코딩을 바꾸지 않았다.
- TB는 패키지를 import하지 않고 `state_code`를 비트 값으로 확인한다. 다시 인코딩한 넷리스트가 같은 값을 내는지 직접 보려는 것이다.
- 거짓 PASS 대조 : ST_DONE에서 ST_IDLE로 돌아가지 않게 하자 TC6(그리고 TC7의 사전 확인)이 FAIL.

### R04 메모

- R04a : 최상위 포트는 `logic [11:0]`이고, 안쪽 모듈 `r04a_struct_stage` 사이를 구조체 포트로 이었다. Vivado funcsim 넷리스트의 최상위 포트가 `input [11:0]in_bits;`, `output [11:0]out_bits;`로 나와 같은 TB가 그대로 붙었다. 거짓 PASS 대조 : tag 반전을 빼자 TC2 ~ TC4만 FAIL.
- R04b viv_syn △ : 합성은 오류 없이 끝났다. 넷리스트가 구조체 포트를 `\in_sample[data]`, `\in_sample[tag]`, `\in_sample[valid]`처럼 필드별 포트로 나눠, 같은 TB가 `VRFC 10-3180 cannot find port 'in_sample'`로 붙지 못했다. 변환 모듈을 끼우면 TC1 ~ TC5가 통과한다는 것은 2026-12-12 저장소 밖 확인이며, 매트릭스 실행기에는 넣지 않았다.
- R04b의 `r04_struct_port.sv`에는 R10 문법 `'0`이 남아 있다. 실패 원인이 포트 분해라 판정에는 영향이 없고, R10 결과를 본 뒤 다시 본다.

### R05 ~ R07 공통

- 실행 : `build/sv_matrix/run_6_01cfl7` (2026-12-13, R01 ~ R07 전체 실행). 경고는 행마다 viv_syn의 `Synth 8-7080` 한 줄뿐이다.

### R05 메모

- R05b viv_syn △ : 합성은 오류 없이 끝났지만, Vivado funcsim 넷리스트가 `logic [3:0][7:0]` 최상위 포트를 바깥 차원마다 `\word_in[3]` ~ `\word_in[0]`의 8비트 포트 네 개로 나눴다. 그래서 같은 TB가 `VRFC 10-3180 cannot find port 'word_in'`으로 붙지 못했다. R04b의 구조체 포트와 같은 현상이다.
- Yosys 세 열의 넷리스트는 `input [31:0] word_in;`처럼 1차원 벡터로 냈다.
- 저장소 밖에서 넷리스트 앞에 변환 모듈을 끼우면 같은 TB로 TC1 ~ TC6이 통과했다. 회로는 맞고 포트 모양만 다르다.
- 거짓 PASS 대조 : 바이트 하나를 잘못 옮기자 TC5만 FAIL.

### R06 메모

- 포트 폭에 `$clog2(DEPTH)`를 바로 썼다(`input logic [$clog2(DEPTH)-1:0] tap_sel`). 본문의 localparam은 그보다 앞에 있는 ANSI 포트 목록에서 쓸 수 없기 때문이다.
- 넷리스트의 `tap_sel`은 모든 합성 열에서 `[2:0]`이었다($clog2(5) = 3). 저장소 밖에서 폭을 2비트로 줄이자 TC4(tap 4)만 FAIL이었다.
- 기본 parameter가 적용된 증거 : 플립플롭 수가 Vivado 40개(Slice Registers), Yosys 40개(`$_SDFF_PP0_`)로 8비트 × 5단과 같다. 두 도구 모두 parameter 값을 로그에 따로 적지는 않았다.
- generate 반복마다 다른 `always_ff`가 packed 배열 `stage_data`의 다른 단을 쓴다. 모든 도구가 경고 없이 받았지만, 이 형식은 도구가 `stage_data[stage]`를 정적 접두사로 따로 보는 데 기댄다.

### R07 메모

- 기존 승인 코드처럼 데이터 경로 함수를 모듈 안에 두었다(`fft64_features.sv`의 `saturate_half`와 같은 형식, `return` 사용).
- ys_sv × : `return` 문을 받지 않았다(`syntax error, unexpected TOK_CONSTVAL`). 저장소 밖에서 함수 이름에 대입하는 형식은 통과했다. 승인 코드도 `return`을 쓰므로 결정 C(slang 앞단)의 근거가 하나 늘었다.
- 거짓 PASS 대조 : 포화를 없애자 TC3·TC5만 FAIL이었고, 경계값 TC4(128 + 127 = 255)는 통과했다.

### R05a, R08 ~ R10, R14 공통

- 실행 : `build/sv_matrix/run_149wuaz_` (2026-12-13, 14행 전체 실행). 행별 단독 실행과 칸 상태·경고 수가 같았다.
- 경고 : 행마다 viv_syn의 `Synth 8-7080` 한 줄이 있고, 그 밖의 경고는 R09에만 있다.

### R05a 메모

- 최상위는 `logic [31:0]` 포트이고 안쪽 `r05_packed_bytes`를 `logic [3:0][7:0]` 포트로 이었다. Vivado funcsim 최상위 포트가 `input [31:0]word_bits;`, `output [31:0]swapped_bits;`로 나왔다. R04a와 함께 "최상위만 1차원 벡터" 규칙의 근거다.
- 거짓 PASS 대조 : 바이트 하나를 잘못 옮기자 TC5만 FAIL.

### R08 메모

- 판정 열은 모두 받았다. ys_sv만 `endinterface : r08_link_if`의 끝 이름표에서 멈췄다.
- Vivado funcsim은 인터페이스를 `\link\.data`, `\link\.valid` 같은 이름의 넷과 하위 모듈 포트로 펼쳤다.
- 도구 한계로 금지할 근거는 없다. 설계 방침으로 금지한다(결정 D) : 결정 B에 따라 최상위 포트로는 쓸 수 없고, 안쪽 연결은 구조체 포트(R04a)로 같은 일을 할 수 있으며, 넷리스트·ILA에서 이름이 `\link\.data`처럼 바뀐다. 등가성 검사(eqy)에서의 처리는 시험하지 않았다.
- 거짓 PASS 대조 : 받는 쪽의 +1을 빼자 TC2·TC4만 FAIL.

### R09 메모

- 맞는 항목이 없는 sel 3에서 RTL(xsim)은 표준대로 앞의 기본값 8'h00을 남기고 `WARNING: ... none of the conditions were true for unique case`를 냈다.
- 합성 결과는 도구마다 달랐다. Vivado는 unique를 parallel_case로, priority를 full_case로 처리했고(`Synth 8-294`, `Synth 8-293`), 넷리스트는 sel 3에서 8'h22를 냈다. ys_sv·sv2v_ys 넷리스트는 8'h11, ys_slang 넷리스트는 8'h00이었다.
- Verilator는 `CASEINCOMPLETE` 경고로 빌드를 멈췄다(vl_sim ERROR). 저장소 밖에서 경고를 풀고 돌리면 실행 중 `unique case, but none matched` assertion으로 멈췄다.
- 합성 전후 결과가 어긋나므로 금지한다. 필요한 경우는 `default`를 둔 보통 `case`로 쓴다.

### R10 메모

- `'0`·`'1` : 12비트 `mask_out`에서 `'1`이 모든 열에서 12'hFFF였다(1'b1 확장인 12'h001이 아님). R04b 파일의 `'0`도 이 결과로 문제가 없다.
- `'x` : `case`의 `default`에 `'x`를 대입한 경로(sel 3)의 값을 판정 없이 기록했다. RTL xsim은 `xx`, Verilator는 `00`, Vivado 넷리스트는 `22`, Yosys 세 넷리스트는 `11`로 도구마다 달랐다. 시뮬레이션과 합성 결과가 어긋나므로 `'x` 대입은 금지한다.
- 이 행의 칸 ○는 TC1 ~ TC5(`'0`·`'1`과 정상 경로)에 대한 것이고, TC6(`'x`)은 판정하지 않는다.

### R14 메모

- R14a : 최상위는 `logic [31:0]`이고 안쪽 모듈만 `input logic [7:0] values [4]`를 썼다. 판정 열은 모두 통과했고, Vivado는 안쪽 포트를 `input [31:0]value_bits;` 하나로 바꿨다. ys_sv는 unpacked 포트 선언에서 멈췄다.
- R14b : 최상위에 unpacked 배열 포트를 두면 Vivado는 `\values[0]` ~ `\values[3]`로 나눴고, slang·sv2v 넷리스트는 `input [31:0] values;`로 바꿔 같은 TB가 `VRFC 10-395 cannot assign an unpacked type to a packed type`으로 붙지 못했다. Vivado 넷리스트는 저장소 밖에서 변환 모듈을 끼우면 TC1 ~ TC4가 통과했다(viv_syn △). slang·sv2v 넷리스트의 회로와 원소 순서는 확인하지 않아 ×로 둔다.
- 안쪽 모듈 사이에서는 도구가 받지만, 같은 일을 packed 2차원 포트(R05a)로 할 수 있어 금지한다(결정 E).
- 거짓 PASS 대조(R14a) : 합의 폭을 9비트로 줄이자 TC3만 FAIL.

### R11 메모

- 실행 : `build/sv_matrix/run_ifp3e2xz` (2026-12-13, R11 단독). 여덟 열이 모두 통과했다. 그 전 전체 실행 `run_694spl99`에서 기존 14행의 결과는 바뀌지 않았다.
- sby 열 : 작업 두 개를 돌린다. 참 속성 작업은 `successful proof by k-induction`, `DONE (PASS, rc=0)`이었다. 거짓 속성 작업(`cases/negative/r11_false_property.sv`의 `assert (count != 4'd15)`)은 `DONE (FAIL, rc=2)`로 반례를 냈다. 앞단은 slang(`read_slang -D FORMAL`), 엔진은 `smtbmc yices`, 깊이 20이다.
- 대조 시험(저장소 밖) : 15 다음에 15를 유지하게 바꾸자 참 속성 작업이 P2(`count == $past(count) + 4'd1`)에서 2단계 반례를 냈다.
- `past_valid`는 `initial`로 시작값을 주고 `always @(posedge clk)`로 바꾼다. 처음 쓴 `always_ff`는 `initial`과 같은 변수를 써서 IEEE 1800 9.2.2.4를 어겼고, FORMAL을 정의하면 xelab이 `VRFC 10-3818` 오류를, Verilator가 `MULTIDRIVEN` 경고를 냈다. 고친 뒤 FORMAL을 정의한 Verilator `-Wall`과 xvlog·xelab이 경고 없이 끝났다.
- 주석 줄을 낱말 "verilator"로 시작하면 Verilator가 지시 주석으로 읽어 `BADVLTPRAGMA` 오류를 낸다. `ifdef FORMAL` 안의 주석이라 FORMAL을 정의했을 때만 드러났다. Project07의 다른 SV·Verilog 파일에는 이런 줄이 없다.
- P4(조합 속성)는 `past_valid` 뒤에만 본다. FORMAL을 정의한 xsim에서 시작 순간(0 ps) count·at_max가 X라 P4가 한 번 거짓 경보를 냈기 때문이다(R13 검사 모듈도 같음). `$isunknown`으로 감싸면 slang이 `unsupported system task`로 거부해서 `past_valid`를 썼다. 고친 뒤 FORMAL을 정의한 xsim의 경보는 0건이다.
- 한계 : 거짓 속성의 반례는 0단계에서 나왔다. count에 시작값이 없어 증명기가 처음부터 15를 골랐기 때문이다. 증명이 헛돌지 않는다는 근거는 위 대조 시험의 P2 반례다.

### R12 메모

- sby × : slang이 `p1_req_to_ack : assert property (@(posedge clk) disable iff (rst) req |-> ##2 ack);`를 `encountered unsupported SVA feature`로 거부했다. Yosys 기본 앞단(`read -formal`)은 `syntax error, unexpected '@'`였다.
- 저장소 밖에서 slang이 받는 범위를 나눠 보았다. `|->`, `|=>`가 들어간 형태(`##n` 유무, `disable iff` 유무)는 모두 거부했고, 함의 없는 `@(posedge clk) (식)`과 `@(posedge clk) disable iff (rst) (식)`은 받았다(받는지만 보았고 증명은 하지 않았다).
- 같은 속성을 R11 방식으로 다시 쓰면 증명된다 : `$past(req, 2)`이면 `assert (ack)`, 리셋 조건은 `!$past(rst, 2) && !$past(rst) && !rst`. 참 사본 `DONE (PASS)`, 지연을 1로 잘못 쓴 사본은 3단계 반례 `DONE (FAIL)`이었다.
- 시뮬레이터는 동시 assertion을 평가한다(FORMAL 정의, 저장소 밖). 지연을 `##1`로 틀리게 쓴 사본에서 xsim은 `ERROR: Assertion failed.`를 세 번 냈고, Verilator는 `Assertion failed in tb_r12_delay2.dut.p1_req_to_ack`로 멈췄다.
- xsim은 assertion이 실패해도 TB가 값만 판정하므로 `TEST PASS` 줄을 찍었다. 형식 검증 구역을 시뮬레이션에서도 쓰려면 이런 실패를 판정에 넣는 방법을 따로 정해야 한다.
- 거짓 PASS 대조 : ack 지연을 1클럭으로 바꾸자 TB는 TC2·TC3에서 4건 FAIL, R11 방식 사본의 sby는 3단계 반례를 냈다.

### R13 메모

- 설계 `r01_counter.sv`와 TB `tb_r01_counter.sv`를 바꾸지 않고, `cases/r13_counter_checker.sv`(R11의 P1 ~ P4)와 `cases/r13_bind.sv`(`bind r01_counter r13_counter_checker u_checker (…);`)를 붙였다. 두 파일은 내용 전체가 `` `ifdef FORMAL`` 안이다.
- sby ○ : slang이 bind를 받아 검사 모듈의 assert 4개로 `successful proof by k-induction`이 되었다. 거짓 검사 모듈(`count != 4'd15`)은 반례를 냈다.
- 시뮬레이터도 bind한 검사 모듈을 넣는다(FORMAL 정의, 저장소 밖) : P2를 틀리게 한 사본에서 xsim과 Verilator가 `u_checker`의 P2 위반을 냈다.
- 거짓 PASS 대조 : 15 다음에 15를 유지하게 바꾸자 sby가 P2에서 2단계 반례를, TB가 TC5에서 FAIL을 냈다.

### R15 메모

- 실행 : 단독 `build/sv_matrix/run_p60t0_7i`, 전체 `build/sv_matrix/run_raic09i2` (2026-12-13, 18개 사례). 기존 17개 사례의 칸은 `run_sufasc62`와 같다. 경고는 viv_syn의 `Synth 8-7080` 한 줄뿐이다.
- 0-2 mac_pipe의 전제다. INT8 × INT8 곱(signed 16비트)을 26비트로 누산하고 `>>> 4`를 낸다. TB TC1 ~ TC8은 음수 곱, 최소 곱(−128 × 127), 부호 있는 시프트(−1 >>> 4 = −1), 리셋 우선을 확인한다.
- 부호 확장 : 대입으로 맡긴 첫 판(`product_ext = product;`, `run_lzvo_ef_`)은 값은 맞았지만 Verilator가 `WIDTHEXPAND` 경고를 내 vl_sim이 멈췄다. 크기 캐스트 `26'(product)`로 바꾸자 모든 열이 경고 없이 통과했다. 크기 캐스트는 signed 여부를 바꾸지 않는다. 복제 연결 `{{10{product[15]}}, product}`도 저장소 밖에서 깨끗했지만 결과가 unsigned라 쓰지 않는다.
- Vivado는 OOC 합성에서 8 × 8 곱셈을 LUT로 만들었다(모듈 전체 : 곱셈, 26비트 누산, clear·en 선택, 레지스터를 합쳐 DSP 0, LUT 87, CARRY4 19. 곱셈기만 따로 잰 값은 없다). 로그에 그렇게 정한 까닭은 없다. 저장소 밖에서 `(* use_dsp = "yes" *)`를 붙이자 DSP48E1 1개가 되었고 그 넷리스트도 같은 TB를 통과했다.
- 거짓 PASS 대조 : 누산 덧셈을 0 확장(`{10'b0, product}`)으로 바꾸자 음수 곱을 더하는 TC4만 FAIL(`acc_out 65649 … expected 113`).

### R16 메모

- 실행 : 단독 `build/sv_matrix/run_cz_jxvge`, 전체 `build/sv_matrix/run__zv1tjk7` (2026-12-13, 19개 사례). 기존 18개 사례의 칸은 `run_raic09i2`와 같다. 경고는 viv_syn의 `Synth 8-7080` 한 줄뿐이다.
- 0-2 async_fifo 메모리의 전제다. `logic [DATA_W-1:0] mem [2**ADDR_W]`(C 형식 크기 선언)에 `always_ff`로 쓰고 `always_comb`로 읽는다. 메모리는 리셋하지 않는다. C 형식 선언을 거부한 열이 없었다.
- Vivado는 분산 RAM으로 만들었다(LUT as Distributed RAM 8, 플립플롭 0, 셀은 RAM32M 1 + RAM32X1D 2). 로그의 매핑 표는 `RAM32M x 2`로 적어 셀 보고와 다르다.
- Yosys 일반 `synth`(ys_slang)는 조합 읽기로 인식한 뒤 `memory_map`으로 플립플롭 64개와 MUX로 만들었다(셀 170개). ASIC에서는 이 형태가 면적의 기준선이 된다.
- 거짓 PASS 대조 : 쓰기 주소를 `rd_addr`로 바꾸자 TC1 ~ TC5가 모두 FAIL(오류 16건).

### R17 메모

- 실행 : 단독 `build/sv_matrix/run_z4jjmvnj`, 전체 `build/sv_matrix/run_yukzwnpc` (2026-12-13, 25개 사례). 경고는 viv_syn의 `Synth 8-7080` 한 줄뿐이다.
- 후보 : C01 패키지 `r17_types_pkg`의 `typedef logic signed [N-1:0]` 형, C02 이름 형 캐스트 `int32_t'(x)`, C03 `32'(int8_t'(바이트))`, C06 안쪽 모듈 `r17_int8_mul`의 `int8_t`·`int16_t` 포트. 최상위 `r17_signed_types`의 포트는 1차원 unsigned 벡터다(결정 B).
- TB : TC1(C01·C02) 16'hFF80 → 32'hFFFFFF80, TC2(C03) 8'h80·8'hFF·8'h7F → 32'hFFFFFF80·32'hFFFFFFFF·32'h0000007F, TC3(C06) −128 × 2 → 16'hFF00(−256).
- ys_sv × : 안쪽 모듈 머리의 `import`에서 구문 오류(`r17_int8_mul.sv:17`). R02와 같은 원인이다.
- 거짓 PASS 대조 : `int8_t`를 unsigned로 바꾸자 xsim에서 `TEST FAIL … errors 3`.

### R18 메모

- 실행 : 단독 `build/sv_matrix/run_x0c6hnw8`(첫 판), `build/sv_matrix/run_8qpx6ms8`, 전체 `build/sv_matrix/run_yukzwnpc`.
- 첫 판은 머리 주석의 한 줄이 낱말 "verilator"로 시작해 Verilator가 `BADVLTPRAGMA`로 멈췄다(vl_lint·vl_sim ERROR). 문구만 고친 뒤 모든 열이 통과했다. 3절의 주석 규칙이 다시 걸린 사례다.
- 후보와 기대값(IEEE 1800-2017 11.4.4, 11.6.1, 11.8.1) :
  - C04 : signed 16비트의 `[7:0]`은 unsigned다. 16'hFF80 → `32'(w[7:0])` = 32'h00000080.
  - C07 : 34비트로 부호 확장한 한계(−32768, 32767)와 signed 비교. v = −32769, −32768, 32767, 32768 → (below, above) = (1, 0), (0, 0), (0, 0), (0, 1).
  - C10 : 단항 음수의 폭은 피연산자와 대입 대상의 폭이다. 17비트 −(−32768) = 32768, 16비트 −(−32768) = −32768(되돌아감).
  - C12 : 연결 안의 곱은 자기 폭(8비트)으로 계산되고 연결 결과는 unsigned다. 100 × 3 = 300 → 8'h2C → 16'h002C.
  - C30 : `?:`의 두 값이 모두 signed 16비트면 결과도 signed다. −1 → 16'hFFFF, 2 → 16'h0002.
  - C35 : `32'(u) > s`는 한쪽이 unsigned라 unsigned 비교다. s = −1 : u = 255 → 0, u = 0 → 0. s = 127 : u = 127 → 0, u = 128 → 1.
- 경고 : viv_syn 81줄은 `Synth 8-3917`(상수 출력 64줄 : `c04_low_ext[31:8]`, `c12_out[15:8]`), `Synth 8-7129`(쓰지 않는 입력 16줄 : `c04_word[15:8]`), `Synth 8-7080` 1줄이다. vl_lint 1줄은 `UNUSEDSIGNAL c04_word[15:8]`이다. 모두 시험 구조(입력의 일부 비트만 씀, 0으로 채운 출력)에서 나온 것이고 시험한 문법 때문이 아니라 ○로 둔다(README 4절).
- 거짓 PASS 대조 : (a) `c35_s`를 unsigned로 선언 → IEEE상 같은 식이라 `TEST PASS`(기대대로). (b) C35 비교만 signed로 바꿈 → `TEST FAIL … errors 2`.

### R19 메모

- 실행 : 단독 `build/sv_matrix/run_bhnc4fky`, 전체 `build/sv_matrix/run_yukzwnpc`. 경고는 viv_syn의 `Synth 8-7080` 한 줄뿐이다.
- 후보 : C08 signed 값의 가변량 `>>>`, C09 가변량 `<<`, C39 축약 OR. 시프트 양은 늘 unsigned다(11.4.10).
- TB : TC1(C08) −3 >>> 0, 1, 31, 32 → −3, −2, −1, −1. TC2(C09) 7비트 `1 << 0, 5, 6, 7` → 1, 32, 64, 0. TC3(C39) → 0, 1, 1, 1.
- 거짓 PASS 대조 : `>>>`를 `>>`로 바꾸자 `TEST FAIL … errors 3`.

### R20 메모

- 실행 : 단독 `build/sv_matrix/run_6tym__sn`, 전체 `build/sv_matrix/run_yukzwnpc`. 경고는 viv_syn의 `Synth 8-7080` 한 줄뿐이다.
- 후보 : C13 조합 읽기 `word_in[{rd_lane, 3'b000} +: 8]`, C14 레지스터의 바이트 쓰기 `word_out[{wr_lane, 3'b000} +: 8] <= wr_byte`(나머지 비트 유지). 시작 위치는 곱셈 없이 연결로 만든다.
- TB : TC1(C13) 32'h44332211의 lane 0 ~ 3 → 11, 22, 33, 44. TC2(C14) lane 1에 AA → 32'h4433AA11, 이어서 lane 3에 55 → 32'h5533AA11.
- 거짓 PASS 대조 : 쓰기에서 lane을 무시하게 바꾸자 `TEST FAIL … errors 2`.

### R21 메모

- 실행 : 단독 `build/sv_matrix/run_8lxrbs95`, 전체 `build/sv_matrix/run_yukzwnpc`. 경고는 viv_syn의 `Synth 8-7080` 한 줄뿐이다.
- 후보 : C15 동기 읽기(`rdata <= mem[raddr]`), C18 같은 에지에 같은 주소를 쓰고 읽기. 쓰기와 읽기가 한 `always_ff` 안의 비블로킹 대입이라 읽기는 옛 값을 낸다(read-first). 메모리 선언은 R16과 같은 C 형식이다.
- TB : TC1(C15) raddr를 바꾼 뒤 상승 에지 전 rdata 11, 뒤 22. TC2(C18) 같은 주소에 3C를 쓰는 에지의 rdata는 옛 값 33, 다음 에지에 3C.
- Vivado는 분산 RAM(매핑 표 `RAM32M x 2`, LUT 8)과 출력 레지스터 8개(FDRE)로 만들었다. Yosys 일반 `synth`(ys_slang)는 플립플롭 72개(`$_DFFE_PP_` 64 + `$_DFF_P_` 8)와 MUX 56개로 만들었다.
- 거짓 PASS 대조 : 읽기를 조합 읽기로 바꾸자 `TEST FAIL … errors 2`.

### R22 메모

- 실행 : 단독 `build/sv_matrix/run_9p__oldq`, 전체 `build/sv_matrix/run_yukzwnpc`. 경고는 viv_syn의 `Synth 8-7080` 한 줄뿐이다.
- 후보 : C24 `function automatic` 안의 for(6비트 비트 뒤집기), C25 `always_ff` 리셋 안의 for(레지스터 배열 원소 네 개를 0으로), C27 `always_comb` 안의 for(바이트 네 개 합, `[i*8 +: 8]`). 반복 횟수는 모두 상수다.
- TB : TC1(C24) 1, 3, 13 → 32, 48, 44. TC2(C25) A1 ~ D4를 쓴 뒤 리셋 → 네 원소 모두 0. TC3(C27) 바이트 합 10, 14.
- ys_sv × : 함수의 `return`에서 구문 오류(`r22_procedural_for.sv:58`). R07과 같은 원인이다.
- 거짓 PASS 대조 : 리셋에서 0번 원소만 지우게 바꾸자 `TEST FAIL … errors 3`.

## 3. 규칙

이 절의 문법 규칙은 합성하는 RTL 전체(코어와 셸)에 적용한다. TB는 대상이 아니다. 구조 문서 4절의 이식성 규칙(제조사 속성, 메모리 배열, 클럭 게이팅, `$readmemh`)은 코어에만 적용한다. 글자로 잡을 수 있는 규칙은 [이식성 검사](../flow/lint/README.md)가 본다(2026-12-21 추천안대로 승인).

| 규칙 | 근거 |
|---|---|
| `` `default_nettype``을 쓰지 않는다. 선언하지 않은 net은 vl_lint(`--lint-only -Wall`)의 `IMPLICIT` 경고로 잡는다 | 결정 A, R01 음성 사례 |
| 따로 합성되는 블록(OOC 합성, IP, ASIC 매크로 경계)의 최상위 포트는 1차원 벡터 `logic [N-1:0]`만 쓴다. 구조체와 다차원 packed 배열은 안쪽 모듈 사이에서만 쓴다 | 결정 B (2026-12-13 확장), R04a ○, R04b △, R05a ○, R05b △ |
| 포트에는 packed 형식만 쓴다. unpacked 배열 포트는 쓰지 않고 packed 2차원으로 대신한다 | 결정 E, R14a, R14b |
| `interface`, `modport`를 쓰지 않는다. 안쪽 연결은 구조체 포트로 한다 | 결정 D, R08 |
| 오픈소스·ASIC 앞단은 slang(`read_slang`)으로 읽고 sv2v를 예비로 둔다 | 결정 C, ys_sv가 R02 ~ R04·R17의 모듈 머리 `import`, R07·R22의 `return`, R08의 끝 이름표, R14의 unpacked 포트를 받지 않음 |
| `unique case`, `priority case`를 쓰지 않는다. `default`를 둔 보통 `case`로 쓴다 | R09 |
| `'0`, `'1` 채움은 쓴다. `'x`와 x 자리가 든 수(`8'hxx`, `1'bx` 등)는 대입하지 않는다 | R10 (x 자리 수는 2026-12-21 더함) |
| 형식 검증 코드는 `` `ifdef FORMAL`` 안에만 둔다. 합성하는 RTL에서는 그 안에서만 `initial`(증명기 시작 상태)과, `initial`이 함께 쓰는 변수의 `always @(posedge clk)`를 쓴다. FORMAL 구역 밖에서는 `always_ff`, `always_comb`만 쓰고 그냥 `always`는 쓰지 않는다(2026-12-21 명시). TB는 합성하지 않으므로 이 규칙의 대상이 아니다. v2 코어는 가중치를 실행 중에 받으므로 `$readmemh`·`$readmemb`로 ROM을 초기화하지 않는다 | R11 (2026-12-13 확인) |
| 주석을 낱말 "verilator"로 시작하지 않는다. 코드 뒤 주석도 같고, Verilator 5.055는 `Verilator`처럼 첫 글자만 대문자인 꼴도 지시 주석으로 읽는다 | R11 (범위는 2026-12-21 확인) |
| 형식 검증 속성은 즉시 `assert`와 `$past(x, n)`, `past_valid`로 쓴다. 동시 assertion의 함의(`\|->`, `\|=>`, `##n`)는 쓰지 않는다 | R12 (2026-12-13 확인) |
| 검사 모듈은 설계 파일 밖에 두고 `bind`로 붙일 수 있다 | R13 |
| signed 연산은 식에 들어가는 신호와 상수를 모두 signed로 둔다(`$signed`로 고치지 않는다). 폭을 늘리는 곳은 크기 캐스트 `N'(x)`로 드러낸다 | R15 |
| signed 정수 형은 패키지의 `typedef logic signed [N-1:0]`(`int8_t` 등)로 이름을 붙여 쓸 수 있다. 다른 signed 형으로 넓힐 때는 이름 형 캐스트(`int32_t'(x)`)를 쓴다 | R17 |
| 부분 선택(`x[7:0]`)과 연결(`{ }`)의 결과는 원래 신호가 signed여도 unsigned다. signed로 쓸 때는 이름 형 캐스트로 다시 본다. 연결 안의 연산은 자기 폭으로 계산되므로 넘침을 막으려면 연결에 넣기 전에 넓힌다 | R18 C04·C12 |
| 한 식(비교 포함)에 signed와 unsigned를 섞지 않는다. 섞이면 식 전체가 unsigned로 계산된다 | R18 C35 |
| 모듈 안 메모리는 조합 읽기(R16) 또는 쓰기와 같은 `always_ff` 안의 동기 읽기(R21)로 쓴다. 동기 읽기에서 같은 에지에 같은 주소를 쓰면 옛 값이 나온다. 코어에서는 메모리 래퍼와 작은 FIFO 안에서만 쓴다([구조 문서 4절](architecture.md#4-이식성-규칙) 메모리 행) | R16, R21 |
| 코어 안의 작은 레지스터 묶음(R22의 원소 네 개 같은 것)은 unpacked 배열이 아니라 packed 2차원(`logic [3:0][7:0] regs`)으로 쓴다. 메모리 배열 검사가 래퍼 밖 unpacked 배열을 모두 메모리로 보기 때문이다 | R22, 2026-12-21 추천안대로 승인 |
| 합성하는 RTL에서 `#` 지연을 쓰지 않는다. parameter 목록 `#(`는 쓴다 | 합성 의미가 없다 [판단], 2026-12-21 추천안대로 승인 |
| 합성하는 RTL에서 `class`, `string`, `real`, `shortreal`, `realtime`, DPI를 쓰지 않는다. TB는 대상이 아니다 | 합성 대상이 아니다 [판단]. string은 매트릭스 README 9절의 미룬 후보다. 2026-12-21 추천안대로 승인 |

## 4. 남은 점

- 실행 폴더 `build/sv_matrix/run_*`는 Git 제외 폴더다. 최종 전체 실행의 요약을 절대 경로를 `<저장소>`로 바꿔 `docs/evidence/sv_matrix_2026-12-13/`에 남긴다.
- 3절 규칙 가운데 글자 검사로 잡을 수 있는 것은 [이식성 검사](../flow/lint/README.md)의 L01 ~ L19로 골랐다(2026-12-21). 코어 린트 단계는 Verilator `--lint-only -Wall` 경고 0을 통과 기준으로 한다(0-2 설계 5절). 매트릭스의 vl_lint 열은 문법 지원을 보는 것이라 경고를 기록만 한다. 실행기에 넣는 일은 1단계 코어 때 한다.
- 형식 검증 구역을 시뮬레이션에서도 켜면(FORMAL 정의), xsim은 assertion이 실패해도 TB가 `TEST PASS`를 찍는다(R12 메모). v2 실행기에서 그런 실패를 판정에 넣는 방법을 정해야 한다. 지금 매트릭스의 xsim 열은 FORMAL을 정의하지 않는다.
- vl_sim 열은 Verilator 빌드 경고를 오류로 다룬다(`-Wno-fatal` 없음). R09에서만 이 때문에 ERROR가 났고, 실행 중 assertion으로도 같은 결론(×)이었다.
- 빠진 문법 후보 가운데 signed 연산은 R15로, 모듈 안 메모리 배열은 R16으로 시험했다(0-2 준비). 그 밖에 v2 코어가 쓸 후보는 R17 ~ R22로 시험했다. 미룬 후보(두 포트 메모리, 나눗셈, `casez`, `inside` 등)는 README 9절에 적었다.
- 주석 줄을 낱말 "verilator"로 시작하지 않는 규칙(R11)이 R18 첫 판에서 다시 걸렸다(`BADVLTPRAGMA`). 린트 단계를 정할 때 grep 검사 후보로 넣는다.
- 행마다 작은 시험 하나다. "이 쓰임새에서 통과했다"는 뜻이고 그 문법의 모든 쓰임새를 보장하지 않는다(README 6절).

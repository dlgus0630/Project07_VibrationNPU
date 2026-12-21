# v2 코어 이식성 검사 (1-5 준비)

상태 : 준비 (2026-12-21). 1-5 코어 RTL의 완료 조건 "코어 이식성 검사 PASS"에 쓸 도구를 코어 RTL보다 먼저 만들었다. 코어 RTL이 아직 없어 시험 조각과 0-1 매트릭스 사례로만 돌려 보았다. 실행기(`flow/flow02` 같은 v2 실행기)에 넣는 일은 1단계 코어 때 한다(7절).

규칙은 저장소 문서에서 가져왔다. 같은 SV 규칙을 다시 적지 않고 근거 문서의 절을 잇는다.

- [SV 사용 범위 3절](../../docs/sv_subset.md#3-규칙) : SV 문법 규칙
- [구조 4절](../../docs/architecture.md#4-이식성-규칙) : 제조사 IP·primitive·속성, 메모리, 초기값, 클럭과 래치
- [0-2 설계 7절](../../docs/0-2_flow_test_design.md#7-결정-안건) : M5(재사용 RTL에 FPGA 전용 속성을 넣지 않음), F6(ASYNC_REG는 XDC로), F3·F5(작은 FIFO의 모듈 안 배열)

## 1. 파일

| 파일 | 내용 |
|---|---|
| `check_portability.py` | 검사 도구. Python 3.12 표준 라이브러리만 쓴다 |
| `test_check_portability.py` | 시험 (6절) |
| `test_cases/l01_*.sv` ~ `l19_*.sv` | 규칙마다 걸리는 조각. 이름의 번호가 규칙번호다 |
| `test_cases/l07_ok_*.sv`, `l08_ok_*.sv`, `l09_ok_*.sv`, `ok_*.sv` | 예외가 지켜지는 조각 (위반 0) |
| `test_cases/clean.sv` | 모든 규칙을 지킨 조각 (글자 검사, 구조 검사, 린트 모두 위반 0) |
| `test_cases/y03_*.sv`, `y04_*.sv` | 구조 검사 조각 (글자 검사로는 위반 0) |
| `test_cases/l17_allow.cfg` | 설정 파일 시험 (4절 형식) |

조각은 규칙을 보여 주는 몇 줄짜리 시험 입력이고 설계로 쓰는 모듈이 아니다. L13 조각만은 시험이 `build/lint/` 아래 임시 폴더에 써서 쓴다. 저장소의 SV 파일에 낱말 verilator로 시작하는 주석을 두지 않으려는 것이다.

## 2. 규칙

### 2.1 범위와 FORMAL 구역

- 범위 **코어** : FPGA 셸과 ASIC 셸에 똑같이 끼우는 코어 RTL. 메모리 래퍼의 동작 모델과 작은 FIFO도 이 범위로 검사하고, 배열 선언만 허용 목록(4절)으로 뺀다. `--scope core`(기본값)로 검사한다.
- 범위 **RTL 전체** : 코어와 셸(FPGA 셸, ASIC 셸)의 합성하는 RTL. 셸은 `--scope shell`로 검사하며 이 범위의 규칙만 돈다.
- TB는 이 검사의 대상이 아니다. TB 파일을 경로에 넣지 않는다.
- **FORMAL 구역** : FORMAL을 정의했을 때만 컴파일되는 곳. `` `ifdef FORMAL``의 첫 가지, `` `elsif FORMAL`` 가지, `` `ifndef FORMAL``의 `` `else``·`` `elsif`` 가지와 그 안에 중첩된 모든 가지다. `` `ifdef FORMAL``의 `` `else`` 가지와 `` `ifndef FORMAL``의 첫 가지는 FORMAL 구역이 아니다.
- 글자 검사는 주석과 문자열을 뺀 글에서 찾는다. L13만 주석을 본다.

### 2.2 글자 검사 (늘 돈다)

| 번호 | 검사 내용 | 범위 | 예외 | 근거 |
|---|---|---|---|---|
| L01 | 제조사 primitive·IP 인스턴스. 이름이 `RAMB*`, `RAM32M` 같은 분산 RAM, `DSP48*`, `BUFG*`, `IBUF*`, `OBUF*`, `IOBUF*`, `IDDR*`·`ODDR*`, `FDRE`·`FDCE`·`FDPE`·`FDSE`, `LDCE`·`LDPE`, `LUT1` ~ `LUT6`, `CARRY4`·`CARRY8`, `MUXF7` ~ `MUXF9`, `SRL16E`·`SRLC32E`, `MMCM*`, `PLLE*`, `STARTUPE*`·`XADC`·`PS7` 등이거나 Vivado IP의 기본 인스턴스 이름(`clk_wiz_0`, `blk_mem_gen_0`, `fifo_generator_0`, `axi_*_0` 등)이고, 인스턴스 자리(다음 토큰이 `#`이나 인스턴스 이름)에 있음 | 코어 | 같은 이름이 인스턴스 자리가 아니면 걸리지 않음 | 구조 4절 "제조사 IP·primitive·속성" 행, 0-2 설계 7절 M5 |
| L02 | `xpm_`로 시작하는 이름 (Xilinx 매크로) | 코어 | — | 구조 4절 "제조사 IP·primitive·속성" 행, 4절 아래 금지 패턴 검사 항목 |
| L03 | `(* … *)` 속성 모두 | 코어 | `@(*)`, `(*)`는 속성이 아님 | 구조 4절 "제조사 IP·primitive·속성" 행(FPGA 전용 속성은 XDC로), 0-2 설계 7절 M5·F6 |
| L04 | `` `default_nettype`` | RTL 전체 | — | SV 사용 범위 3절 첫 행 (결정 A) |
| L05 | `interface`, `modport`, 모듈 머리의 `인터페이스.modport` 포트 | RTL 전체 | — | SV 사용 범위 3절 (결정 D, R08) |
| L06 | `unique`, `unique0`, `priority` (case와 if 모두) | RTL 전체 | — | SV 사용 범위 3절 R09 |
| L07 | `'x`와 x 자리가 든 수(`8'hxx`, `1'bx`) | RTL 전체 | `'0`, `'1`, 크기 캐스트 `16'(x)` | SV 사용 범위 3절 R10 |
| L08 | `initial` | RTL 전체 | FORMAL 구역 | SV 사용 범위 3절 R11 행, 구조 4절 초기값 행 |
| L09 | `#` 지연(`#1`, `<= #(2)`) | RTL 전체 | parameter 목록 `#(` : 모듈 머리, 모듈 머리 `import` 문 뒤, 인스턴스. `##`는 L14가 본다 | 저장소 문서에 아직 없음 (7절) |
| L10 | `always_latch` | RTL 전체 | — | 구조 4절 "클럭과 래치" 행 |
| L11 | `class`, `string`, `real`, `shortreal`, `realtime`, DPI `import "DPI…"`·`export "DPI…"` | RTL 전체 | — | 저장소 문서에 아직 없음 (7절). `string`은 매트릭스 README 9절의 미룬 후보 |
| L12 | `$readmemh`, `$readmemb` | 코어 | — | SV 사용 범위 3절 R11 행(ROM을 초기화하지 않음), 구조 4절 초기값 행 |
| L13 | `//`나 `/*` 바로 뒤(공백 다음)가 낱말 verilator인 주석. 대소문자를 가리지 않고, 코드 뒤에 붙은 주석도 본다 | RTL 전체 | 주석 가운데의 verilator, 여러 줄 주석의 둘째 줄부터 | SV 사용 범위 3절 R11 행(주석 규칙), 4절 |
| L14 | 동시 assertion의 `\|->`, `\|=>`, `##` | RTL 전체 | 없음 (FORMAL 구역 안도 본다) | SV 사용 범위 3절 R12 |
| L15 | unpacked 배열 포트 : ANSI 머리의 포트, 쉼표로 이어진 포트, 몸통의 포트 선언(`input … ;`) | RTL 전체 | function·task의 인자 | SV 사용 범위 3절 (결정 E, R14) |
| L16 | `$signed`, `$unsigned` | RTL 전체 | — | SV 사용 범위 3절 R15 |
| L17 | 메모리 배열 선언 : 이름 뒤에 unpacked 차원이 있는 변수 선언(기본 형, 사용자 형, 패키지 형, generate 안) | 코어 | 허용 목록 파일(4절), FORMAL 구역, `parameter`·`localparam` 상수 배열, 원소에 쓰는 문장(`mem[a] <= …`) | 구조 4절 메모리 행과 4절 아래 금지 패턴 검사 항목, SV 사용 범위 3절 R16·R21 |
| L18 | 클럭 게이팅 의심 : (가) `assign` 오른쪽에 클럭 이름, (나) 클럭 이름 바로 앞이나 뒤에 `&` `\|` `^` `~` `!` `&&` `\|\|` `~&` `~\|` `~^` `^~` `?`. 클럭 이름은 `--clock-pattern`(기본값 : 이름에 clk가 든 신호, 대소문자 무시) | 코어 | FORMAL 구역. `@(posedge clk)`, `.clk (clk)`, 왼쪽 이름은 걸리지 않음 | 구조 4절 "클럭과 래치" 행 |
| L19 | `always` (always_ff·always_comb·always_latch가 아닌 것) | RTL 전체 | FORMAL 구역 | SV 사용 범위 3절 R11 행 ("그 안에서만 … `always @(posedge clk)`를 쓴다") |

### 2.3 구조 검사 (`--yosys`)

Yosys + slang 플러그인으로 아래 스크립트를 돌린다. 처음 실패한 단계에서 멈추고 그 단계의 위반을 낸다.

```
read_slang --empty-blackboxes [--blackboxed-module <메모리 래퍼> …] --top <최상위> <파일 …>
hierarchy -check -top <최상위>
proc
write_json after_proc.json
select -assert-none t:$dlatch t:$adlatch t:$dlatchsr
check -assert
synth -flatten -top <최상위>
write_json after_synth.json
```

| 번호 | 검사 내용 | 근거 |
|---|---|---|
| Y01 | 읽기·elaboration·hierarchy 오류. 정의 없는 모듈(제조사 primitive 등)이 여기서 걸린다 | 구조 4절 "제조사 IP·primitive·속성" 행 |
| Y02 | proc 뒤 래치 셀(`$dlatch`, `$adlatch`, `$dlatchsr`). 위치는 셀의 src 속성 | 구조 4절 "클럭과 래치" 행 |
| Y03 | `check -assert`의 문제(조합 되먹임, 여러 구동, 구동 없는 선 등). Warning 묶음 하나가 한 줄 | 구조 4절 "클럭과 래치" 행 |
| Y04 | `synth -flatten` 뒤 Yosys 내부 셀(`$`로 시작)이 아닌 셀 가운데 메모리 래퍼(`--memory-wrapper`)가 아닌 것. 포트만 있는 빈 모듈(`--empty-blackboxes`)도 셀로 남아 여기서 걸린다 | 구조 4절 "제조사 IP·primitive·속성" 행과 메모리 행 |
| Y05 | 그 밖의 Yosys 실패 (벽시계 제한 120 s를 넘김, 위의 어느 꼴도 아닌 ERROR) | — |

- slang은 `always_comb`에서 값을 주지 않는 경로를 래치 셀이 아니라 조합 되먹임으로 만든다. 그래서 always_comb의 래치는 Y02가 아니라 Y03(`found logic loop`)으로 걸리고, `always_latch`는 Y02로 걸린다(시험 조각 `y03_comb_latch.sv`, `l10_always_latch.sv`).
- `read_slang`은 SYNTHESIS를 정의하고 FORMAL은 정의하지 않는다. FORMAL 구역은 구조 검사에 들어가지 않는다.
- 메모리 래퍼는 `--memory-wrapper`(여러 번)나 설정 파일 `memory_wrapper`로 준다. 그 모듈은 내용을 읽지 않는 blackbox가 되고 셀로 허용된다. 래퍼의 정의(또는 포트만 있는 껍데기) 파일이 입력에 있어야 한다.

### 2.4 린트 (`--verilator`)

`verilator --lint-only -Wall -Wno-fatal [--top-module <최상위>] <파일 …>`(SV 사용 범위 3절 첫 행, 결정 A). 경고 한 줄(`%Warning-코드: 파일:줄:열: 설명`)이 위반 한 줄 V01이 되고, 오류 한 줄은 V02가 된다. 0-2 설계 5절의 린트 기준(경고 0)과 같다. `-Wno-fatal`은 경고를 종료 코드로 오류와 섞지 않으려는 것이고 경고는 모두 위반으로 낸다. FORMAL은 정의하지 않는다.

| 번호 | 검사 내용 |
|---|---|
| V01 | Verilator 경고 한 줄 (예 : `IMPLICIT`, `LATCH`, `UNUSEDSIGNAL`, `WIDTH…`) |
| V02 | Verilator 오류 한 줄. 요약 줄 `Exiting due to …`는 옮기지 않는다 |

## 3. 사용법

저장소 루트에서 부른다. 도구는 PATH에 없어도 된다(`~/tools/oss-cad-suite-20261211/oss-cad-suite/bin`에서 먼저 찾고, 없으면 PATH).

```
python3 -B flow/lint/check_portability.py rtl/core                       # 글자 검사 (코어, 폴더 아래 *.sv)
python3 -B flow/lint/check_portability.py --scope shell <셸 파일 …>      # 셸 : "RTL 전체" 규칙만
python3 -B flow/lint/check_portability.py --config <설정 파일> \
        --yosys --verilator --top <최상위 모듈> <파일 …>                 # 글자 검사 + 구조 검사 + 린트
```

| 옵션 | 뜻 |
|---|---|
| `경로 …` | RTL 파일이나 폴더. 폴더는 아래의 `*.sv`를 모두 이름 순서로 본다 |
| `--scope core\|shell` | 2.1절. 기본값 core |
| `--config 파일` | 설정 파일 (4절) |
| `--memory-allow 패턴` | 메모리 배열을 둘 수 있는 파일 (L17, 여러 번) |
| `--memory-wrapper 모듈` | 구조 검사에서 blackbox로 읽고 셀로 허용하는 메모리 래퍼 (Y04, 여러 번) |
| `--clock-pattern 정규식` | 클럭 이름 (L18, 대소문자 무시). 기본값 `clk` |
| `--top 모듈` | 최상위 모듈. `--yosys`에는 꼭 필요하고 `--verilator`에는 선택 |
| `--yosys` | 구조 검사를 더 한다 |
| `--verilator` | 린트를 더 한다 |
| `--build-dir 폴더` | 구조 검사·린트의 스크립트, 로그, JSON을 남길 폴더. 기본값은 `build/lint/run_*`(새 폴더) |

출력 :

- 표준 출력 : 위반 한 줄씩 `파일:줄: 규칙번호 설명`. 파일은 명령줄에 준 모양 그대로다(도구가 경로를 바꿔 내도 되돌린다). 파일, 줄, 규칙번호, 설명 순서로 정렬하고, 네 가지가 모두 같은 줄은 한 번만 낸다(비트마다 나오는 Yosys 래치 셀, 한 줄의 `$signed` 두 번).
- 위치가 없는 도구 메시지는 로그 파일의 그 줄(예 : `build/lint/run_*/yosys.log:<줄>`)을 위치로 쓴다.
- 표준 오류 : 로그 폴더와 "파일 n개, 위반 n건" 요약.

종료 코드 :

| 코드 | 뜻 |
|---|---|
| 0 | 위반 없음 |
| 1 | 위반 있음 |
| 2 | 사용법 오류 : 경로가 없음, 검사할 `.sv`가 없음, 설정 파일이 없거나 알 수 없는 키, 클럭 패턴이 정규식이 아님, `--yosys`에 `--top` 없음, yosys·verilator가 없음, argparse 인자 오류 |

## 4. 허용 목록과 설정 파일

메모리 배열 허용 목록(L17)은 명령줄 `--memory-allow`나 설정 파일 `memory_allow` 줄로 준다. 둘을 함께 주면 합친다.

- 패턴에 `/`가 없으면 파일 이름과 glob으로 비교한다. 예 : `async_fifo.sv`, `mem_*.sv`
- 패턴에 `/`가 있으면 경로 glob이다. 기준 폴더는 명령줄이면 현재 폴더, 설정 파일이면 그 파일이 있는 폴더다.
- 구조 4절 메모리 행에 따라 넣을 것은 메모리 래퍼의 동작 모델(`mem_1rw`, `mem_1r1w`)과 작은 FIFO(`async_fifo`)다.

설정 파일 형식 : 줄마다 `키 값`. `#` 뒤는 주석이다. 알 수 없는 키는 사용법 오류(종료 코드 2)다.

```
# 코어 검사 설정 (예)
memory_allow   async_fifo.sv      # 작은 FIFO : 모듈 안 배열과 조합 읽기 (0-2 F3·F5)
memory_allow   mem_1rw.sv         # 메모리 래퍼 동작 모델
memory_allow   mem_1r1w.sv
memory_wrapper mem_1rw            # 구조 검사 : blackbox로 읽고 셀로 허용
memory_wrapper mem_1r1w
clock_pattern  clk                # 클럭 이름 정규식 (여러 줄이면 마지막 것, 명령줄 --clock-pattern이 이김)
```

## 5. 한계

글자 검사로 못 잡는 것 :

- 전처리를 하지 않는다. `` `define`` 매크로를 펼치지 않고 `` `include`` 파일을 따라가지 않는다. 매크로 안의 금지 구문은 매크로 정의 줄에서만 보인다. 조건부 컴파일은 FORMAL 구역만 가리고, 그 밖의 가지는 정의 여부와 상관없이 모두 본다.
- FORMAL 구역은 매크로 이름이 정확히 `FORMAL`인 것만 안다.
- 결정 B(따로 합성되는 블록의 최상위 포트는 1차원 벡터만) : 포트 형 이름(`data_t`)이 1차원 벡터인지 구조체인지 글자로는 모르고, 어느 모듈이 따로 합성되는지도 모른다. 매트릭스 R04b·R05b 사례가 걸리지 않는다.
- 인터페이스 인스턴스(`r08_link_if link ();`)는 모듈 인스턴스와 글자로 구별되지 않는다. 인터페이스를 쓰는 파일은 `interface` 선언 파일(L05)과 `인터페이스.modport` 포트(L05)로 잡힌다. modport 없이 `r08_link_if link`로 쓴 포트는 사용자 형 포트와 구별되지 않는다.
- L01 : 목록에 없는 primitive와 이름을 바꾼 IP 인스턴스는 못 잡는다. 정의가 없으면 구조 검사의 Y01, 빈 껍데기가 있으면 Y04가 잡는다.
- L17 : 쉼표로 이어진 둘째 선언(`logic a, b [4];`의 `b`)과 typedef로 만든 unpacked 배열 형(`typedef logic [7:0] arr_t [4];` 뒤의 `arr_t m;`)은 못 잡는다.
- L18 : 클럭 이름이 패턴에 맞지 않으면 못 잡는다. `?:`의 둘째 값으로 쓴 클럭(`sel ? a_clk : b_clk`의 `b_clk`)과 `always_comb` 안의 대입(`x = clk;`)은 못 잡는다.
- 래치, 여러 구동, 선언하지 않은 net 같은 회로 문제는 글자로 못 잡는다. 구조 검사(Y02·Y03)와 린트(V01 `LATCH`, `IMPLICIT`)가 잡는다.
- 메모리 래퍼의 "같은 사이클에 같은 주소를 읽고 쓰지 않는다"(구조 4절 메모리 행)는 형식 검증 단언으로 본다. 이 도구의 일이 아니다.

거짓 경보가 날 수 있는 꼴 :

- L18 : 기본 패턴 `clk`가 클럭이 아닌 신호(`clk_en`, `clk_div_cnt`)에 맞으면 걸린다. `--clock-pattern`으로 좁힌다.
- L01 : 사용자 모듈 이름이 Vivado IP 기본 이름 꼴(`axi_*_0`)이면 걸린다.
- L03 : FPGA 전용이 아닌 속성(Yosys `(* keep *)` 등)도 모두 걸린다.
- L09 : Verilog-1995 꼴 parameter 값(`mod #8 u_mod (…)`)은 지연으로 걸린다.
- L17 : 인스턴스 배열(`mod u_mod [4] (…)`)은 배열 선언으로 걸린다.
- L13 : Verilator 5.055는 `// verilator …`과 `// Verilator …`을 지시 주석으로 읽고 `// VERILATOR …`는 읽지 않았다(2026-12-21 확인). 검사는 대소문자를 가리지 않아 Verilator보다 넓게 잡는다. `verilatorx`처럼 붙여 쓴 낱말은 Verilator도 지시 주석으로 읽어 같이 잡는다.

구조 검사와 린트 :

- 구조 검사는 처음 실패한 단계에서 멈춘다. 읽기 오류(Y01)가 있으면 래치와 셀 검사는 돌지 않는다.
- 판정은 `docs/sv_subset.md` 1절의 도구 버전(Yosys 0.71+234, slang 플러그인, Verilator 5.055)에서만 확인했다.

## 6. 시험

```
python3 -B -m unittest discover -s flow/lint -p 'test_*.py' -v
```

- `TextRuleTest` : 규칙(L01 ~ L19)마다 걸리는 조각 하나. 걸리는 줄 번호와 규칙번호를 모두 비교한다.
- `TextExceptionTest` : 예외 조각(FORMAL 구역 안의 `initial`·`always`, 허용 파일의 배열(명령줄 파일 이름, 경로 glob, 설정 파일), parameter `#(`, `'0`·`'1`, 주석 안의 금지어, 문자열 안의 금지어), `--clock-pattern`, `--scope shell`, 깨끗한 조각이 위반 0인지.
- `CommandLineTest` : 출력 줄 형식, 폴더 인자, 종료 코드 0·1·2, 명령줄 직접 실행.
- `YosysTest` : 깨끗한 조각(0), always_comb 래치(Y03), always_latch(L10 + Y02), 정의 없는 primitive(L01 + Y01), 빈 껍데기 셀(Y04)과 `--memory-wrapper`로 허용(0). yosys가 없으면 건너뛴다.
- `VerilatorTest` : 깨끗한 조각(0), always_comb 래치(V01 `LATCH`). verilator가 없으면 건너뛴다.

시험의 로그는 `build/lint/` 아래 임시 폴더에 쓰고 끝나면 지운다.

## 7. 남은 일

- 실행기 연결 : 1단계 코어 때 한다. 코어 파일 목록, 최상위 모듈, 설정 파일(4절의 허용 목록과 메모리 래퍼)을 정하고, 실행기의 린트 단계에서 글자 검사와 `--yosys`·`--verilator`를 돌려 종료 코드 0을 "코어 이식성 검사 PASS"로 본다. 셸 RTL은 `--scope shell`로 따로 돈다.
- 문서 반영 : L09(`#` 지연)와 L11(`class`, `string`, `real`, DPI)은 저장소 문서에 아직 규칙이 없다. SV 사용 범위 3절에 행을 더하고 이 표의 근거를 그 행으로 바꾼다. SV 사용 범위 4절의 "3절 규칙 가운데 린트나 grep으로 잡을 수 있는 것을 고르는 일"과 구조 4절 아래의 금지 패턴 검사 항목은 이 도구를 가리키게 고친다.
- 결정 B(최상위 포트 1차원 벡터) 검사는 없다(5절). slang의 형 정보를 쓰는 검사가 필요하면 그때 정한다.

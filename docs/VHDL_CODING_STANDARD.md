# VHDL RTL·TB 작성 표준

Project07의 VHDL RTL(`fourier/vhdl`, `common/reset_sync.vhd`)과 VHDL TB(`fourier/tb_vhdl/*.vhd`)에 적용하는 작성 표준이다.
처음 읽는 설계자가 인터페이스, 데이터 경로, 제어 경로, 클럭·리셋 우선순위, 레지스터 갱신 시점, 비트 폭과 단위,
지연, 시험 판정을 코드에서 바로 찾을 수 있게 하는 것이 목적이다. AMD UG901(Vivado 2024.2)의 HDL Coding Techniques와
Analog Devices HDL Coding Guidelines를 참고했고, Project07 SystemVerilog 작성 표준(대표 RTL
`fourier/rtl/motor/encoder_speed_hybrid.sv`, 대표 TB `ip/reset_sync/tb/tb_reset_sync.sv`)과 같은 모양이 되게 맞췄다.

이 문서는 세 부분으로 나뉜다.

| 부분 | 적용 대상 |
|---|---|
| A. 공통 작성 규칙 (1 ~ 6절) | 새 코드와 기존 코드 모두 |
| B. 신규 설계 권장 구조 (7절) | 새로 쓰는 RTL·TB |
| C. 기존 코드 형식 정리 (8 ~ 9절) | 이미 있는 파일을 이 표준에 맞출 때 바꿔도 되는 범위와 검증 |

대표 파일은 다음 세 개다. `fourier_motor_struct.vhd`의 인스턴스 작성 형식이 구조 RTL의 기준이다.

| 구분 | 파일 |
|---|---|
| 기능 RTL | `fourier/vhdl/encoder_speed_rtl.vhd` |
| 구조 RTL | `fourier/vhdl/fourier_motor_struct.vhd` |
| TB | `fourier/tb_vhdl/tb_reset_sync_vhdl.vhd` |

| 적용 범위 | 파일 |
|---|---|
| 대상 RTL | `fourier/vhdl/*.vhd` 19개 (Package 2개 포함), `common/reset_sync.vhd` |
| 대상 TB | `fourier/tb_vhdl/*.vhd` 4개 |
| 제외 (생성물) | `fourier/vhdl/axi_vibration_top.vhd`, `fourier/vhdl/fourier_motor_control.vhd` (`tools/generate_vhdl_wrappers.py` 출력) |
| 제외 (보관본) | `docs/evidence/` 아래 VHDL 사본, `reference/` |

## A. 공통 작성 규칙

## 1. 형식

- 들여쓰기는 공백 3칸이다. Tab은 쓰지 않는다. 3칸은 블록 계층에만 적용하고, 여러 줄 식의 세로 정렬은 예외다.
- 한 줄은 120자 이내로 쓴다 (한글 한 글자를 1자로 센다).
- VHDL 예약어는 소문자로 쓴다 (`library`, `entity`, `signal`, `process`, `if`, `downto`, `others` 등).
- 식별자는 선언한 표기 그대로 쓴다. generic과 상수는 대문자로 선언하므로 generic map의 왼쪽(형식 인자)도
  대문자로 쓴다 (`CLK_HZ => CLK_HZ`). 인스턴스 이름은 `U_*` 대문자다.
- `use` 절은 `library` 아래에 3칸 들여 쓴다.
- port, generic, signal, constant, variable은 한 줄에 하나씩 선언한다. 자료형이 같아도 묶지 않는다.
- 정렬 : 빈 줄이나 주석 줄로 나눈 기능 묶음 안에서는 `:`, 방향, 자료형, `:=`, `=>`, 줄 끝 주석을 같은 열에 맞춘다.
  묶음마다 따로 맞춰도 되고 목록 전체(generic 절, port 절, 한 map, 선언부)를 한 열에 맞춰도 된다.
  한 파일 안에서는 한 방식을 쓴다. 대표 파일은 목록 전체를 한 열에 맞췄다.
- 방향은 `in` 뒤 두 칸, `out` 뒤 한 칸을 띄워 자료형 열을 맞춘다 (`in  std_logic`, `out std_logic`).
- 줄 끝 주석은 코드와 세 칸 이상 띄운다.
- if·elsif 조건은 괄호로 감싼다 (`if (rst = '1') then`). `rising_edge(clk)`처럼 함수 호출 하나뿐인 조건은 예외다.
- process와 generate에는 역할을 나타내는 이름을 붙이고 `end process <이름>;`으로 닫는다.
  entity와 architecture도 닫는 줄에 이름을 쓴다.
- 연산은 `ieee.numeric_std`의 `unsigned`/`signed`로 한다.

## 2. 인터페이스

- generic은 하나뿐이어도 여러 줄로 쓴다. 줄 끝에 단위나 뜻을 적는다.
- port는 `-- 입력 신호`, `-- 출력 신호` 한 줄 주석으로 나눈다. port 목록 안에는 구분선 상자를 넣지 않는다.
  기존 포트 순서가 입력과 출력을 기능별로 섞어 두었으면 순서를 바꾸지 않고 기능 묶음마다 주석으로 방향을 적는다
  (예 : `fourier_motor_struct.vhd`).
- 포트와 신호의 줄 끝 주석은 필수가 아니다. 이름만으로 알 수 없는 정보가 있을 때 쓴다 :
  단위와 범위, 극성(active-low), 유효 시점(한 클럭 펄스 등), 클럭 도메인(비동기 입력), 리셋 때 값.
  `clk -- 클럭`처럼 이름을 되풀이하는 주석은 쓰지 않는다.

```vhdl
entity example_core is
   generic (
      G_DATA_WIDTH : positive := 16   -- 데이터 폭 (비트)
   );
   port (
      -- 입력 신호
      clk_i   : in  std_logic;
      rst_i   : in  std_logic;                                     -- 동기 리셋 ('1' = 리셋)
      valid_i : in  std_logic;                                     -- data_i 유효 (한 클럭 '1')
      data_i  : in  std_logic_vector(G_DATA_WIDTH - 1 downto 0);

      -- 출력 신호
      valid_o : out std_logic;                                     -- data_o 유효 (한 클럭 '1', 리셋 때 '0')
      data_o  : out std_logic_vector(G_DATA_WIDTH - 1 downto 0)    -- valid_o 클럭에 바뀌고 리셋 때 0
   );
end entity example_core;
```

생성 래퍼의 원본(`axi_vibration_struct.vhd`, `fourier_motor_struct.vhd`)은 `tools/generate_vhdl_wrappers.py`가
entity 본문을 주석까지 복사하고, generic·port 절을 `;`로 나눠 `:` 앞의 영문 식별자를 이름으로 모은다.
괄호 짝도 주석 안까지 센다. 그래서 이 두 파일의 generic·port 절 안 주석에는 영문 글자, `:`, `;`, 짝이 맞지 않는
괄호를 쓰지 않는다. 포트별 설명은 entity 앞 머리말에 쓴다. 이 제약을 없애는 생성기 개선은 형식 작업과 따로
진행한다 (`docs/VHDL_FOLLOWUPS.md`).

## 3. 하위 모듈 연결

- 연결은 한 줄에 하나, 이름 기반으로 쓴다. 상수와 `open` 연결도 각각 한 줄이다. 연결이 하나여도 여러 줄로 쓴다.
- 입력 묶음 뒤에 출력 묶음이 오게 쓰고 `-- 입력 신호`, `-- 출력 신호` 주석으로 나눈다.
- 인스턴스 앞 주석에는 하위 모듈의 역할과 이 연결에서 알아야 할 지연이나 전제(기본값으로 남긴 generic 등)를 적는다.

```vhdl
U_CORE : entity work.processing_core(rtl)
   generic map (
      G_DATA_WIDTH => G_DATA_WIDTH
   )
   port map (
      -- 입력 신호
      clk_i   => clk_i,
      rst_i   => rst_i,
      valid_i => valid_i,
      data_i  => data_i,

      -- 출력 신호
      valid_o => valid_o,
      data_o  => data_o
   );
```

## 4. 조합 논리와 순차 논리

- 조합 process는 `process (all)`을 쓰고, 출력마다 모든 경로에서 값을 주는지 확인한다 (래치 금지).
- 순차 process 앞 주석에 리셋 종류와 극성, 우선순위, enable 조건, 갱신 시점을 적는다.
  예 : `우선순위 : rst → pulse(0으로) → 증가`.
- 기본값 뒤에 조건 대입이 오는 구조(마지막 대입이 이김)는 주석으로 우선순위를 밝힌다.
- 폭이 바뀌는 곳(`resize`, 이어 붙이기, 자르기)에는 폭과 잃는 비트가 없는 조건을 적는다.
- FSM은 현재 상태, 다음 상태, 전이 조건, 출력의 관계를 주석이나 상태 표로 보인다.
- 비동기 입력 동기화기, 리셋 동기화기, `async_reg` 같은 합성 속성은 이름과 구조로 드러나게 둔다.

## 5. 주석

주석의 수를 줄이는 것이 목적이 아니다. 필요한 기술 정보를 한 번씩만 쓰는 것이 목적이다.

- 머리말에는 회로 전체의 역할과 주요 구조를 쓴다 : 목적, 단위, 구조(경로와 단계), 클럭, 지연 요약,
  알려진 동작, 근거(요구사항·계약), 기준(동등성 시험), 구성(파일 안 순서).
- 상세 연산, 우선순위, 시점표는 해당 process나 인스턴스 앞에 쓰고, 머리말에서는 그 위치만 가리킨다.
- 신호 이름을 되풀이하는 주석은 지운다. 같은 성질의 신호는 묶음 주석 한 줄로 설명한다
  (예 : `1단계 저장 값 : sample_tick 클럭에 이름에서 _snap을 뺀 신호를 저장한다`).
- 지우지 않는 정보 : 비트 폭, 물리 단위와 스케일, 극성, 유효 시점, 클럭 도메인, 예외 조건,
  요구사항 추적 정보, 알려진 동작 제한.
- 시점표는 기준 에지(예 : `pulse를 받은 에지 E`)를 정의하고, 정상 조건과 예외(리셋, 시간 초과, 받아들이지 않는 요청)를
  나눠 적는다. 에지 번호는 시뮬레이션으로 확인한 값만 쓰고, 시뮬레이션할 수 없는 경로는 `RTL에서 유도`라고 적는다.
- 비동기 입력은 표본 에지 기준의 클럭별 동작과 실제 입력의 관측 지연을 나눠 적는다. 신호가 생기는 에지와
  다음 순차 논리가 그 신호를 받는 에지도 나눠 적는다. 동기화기는 준안정이 퍼질 확률을 낮추는 구조일 뿐
  준안정이 풀리는 시간의 상한을 보장하지 않으므로, 준안정이 생겼을 때의 지연에 상한을 쓰지 않는다.
- generic 값에 따라 달라지는 시간과 주파수는 계산식과 기본값을 함께 적는다. 값이 잘리는 generic 조건이 있으면
  적고, 그 조건을 검사하는 assert가 없으면 없다고 적는다.
- 근사 연산은 등식이 아니라 근삿값(≈)으로 적는다. 확인하지 않은 동작은 쓰지 않는다.
- 구분선 상자(`----` 두 줄 사이의 제목)는 파일 머리말, entity 앞, 내부 상수, 내부 신호, process·인스턴스·연속 대입
  묶음 앞에만 둔다. port 목록, map, process 본문 안에서는 한 줄 주석만 쓴다.
- 작업 이력, 표준화 단계, 대표 파일 여부 같은 정보는 코드에 쓰지 않는다.

## 6. TB

- 머리말 : 목적, DUT, 근거, 대응 SV TB, 확인 항목, 판정.
  확인 항목에는 TC 수와 assert 수를 나눠 적고(`TC 3개, assert 8개`), TC마다 assert 수를 적는다.
- 세부 시험은 `-- TC2-1 : 조건 → 기대 [관측 시점]` 한 줄로 시작한다. 관측 시점은 절대 시각이 아니라
  `해제 뒤 상승 에지 2 + SETTLE_TIME`, `대입 + SETTLE_TIME`처럼 에지나 자극 기준으로 쓴다.
- 한 assert만으로 성질을 입증하지 못하면 그 이유와 실제로 입증하는 assert를 적는다
  (예 : 출력이 이미 '1'이라 비동기 인가를 구별하지 못함 → TC3-1이 확인).
- 초기 조건, 입력 자극, 기대값, 관측 시점, 판정 기준이 본문에서 보이게 쓴다. 세부 시험 사이에는 빈 줄을 둔다.
- report 문구는 영어(`"TC2 FAIL: …"`), 주석은 한글이다.

## B. 신규 설계 권장 구조

## 7. 새 RTL·TB의 영역 순서와 명명

RTL 영역 순서는 VHDL과 SystemVerilog에 공통이다 (역할이 없는 영역은 쓰지 않는다).

1. 파일 머리말 (5절)
2. 라이브러리와 패키지
3. 인터페이스 (VHDL entity의 generic·port, SV module의 parameter·port)
4. 내부 상수, 자료형, 신호 (generic 조건 포함, 신호는 경로별로 묶는다 : 입력 동기화, 경로 이름, 단계별 저장 값)
5. 하위 모듈 연결
6. 데이터 경로
7. 제어 경로 (FSM 포함)
8. 출력 처리

조합 논리와 순차 논리는 각 영역 안에서 영역 제목으로 나눈다 (예 : `데이터 경로 (저속) : … (조합)`, `제어 경로 : … (순차)`).
기존 RTL의 process와 인스턴스는 이 순서에 맞추려고 옮기지 않는다 (8절).

TB 영역 순서 : 머리말 → 시간·시험 상수 → DUT 연결 신호(`넣는 선 (TB → DUT 입력)`, `읽는 선 (DUT 출력 → TB)`)
→ 기대값·판정 변수 → DUT 선언과 인스턴스 → 클럭 생성 → 공통 procedure → 연속 감시 → 시험 순서 → 시험 종료와 timeout.

| 대상 | 규칙 |
|---|---|
| 입력 / 출력 port | `_i` / `_o` |
| 레지스터 현재 값 / 다음 값 | `_q` / `_d` |
| active-low | `_n` |
| generic / 상수 / 자료형 | `G_` / `C_` / `T_` |
| process | 역할 + `_proc` |

새 TB의 판정 방식(TC별 PASS/FAIL, 실패 누적, 최종 집계, timeout, 러너 종료 상태 연동)은 별도 개선 작업에서
정한다 (`docs/VHDL_FOLLOWUPS.md`). 정해지기 전까지는 기존 방식(`assert … severity failure`, 끝에 `TEST PASS`)을 쓴다.

## C. 기존 코드 형식 정리

## 8. 바꾸지 않는 것과 허용하는 변경

형식 정리는 동작과 구조를 바꾸지 않는다. 다음은 바꾸지 않는다.

- 기능, 포트·generic 이름과 순서·자료형·비트 폭, 기본값, 신호 연결, 클럭·리셋 구조
- process 배치와 실행 구조, 마지막 대입이 이기는 우선순위 구조, FSM 구조(단일 process FSM 포함),
  CDC·리셋 동기화기, 합성 속성
- 기존 이름 (7절 명명 규칙은 새 코드에만 적용한다)
- 시험의 TC 수, 자극 순서와 시간, 기대값, 판정 시점, assert 조건과 severity, report 문구, 판정 방식

허용하는 코드 변경은 다음뿐이다. 모두 의미가 같다는 것을 비교 도구로 확인한다.

- 묶음 선언(`a, b : T`)을 한 줄에 하나로 나누기
- architecture 선언부 안에서 신호 선언을 경로별로 다시 묶기 (속성 지정은 대상 선언 뒤에 둔다)
- if·elsif 조건 전체를 괄호로 감싸기
- 식별자의 대소문자를 선언 표기에 맞추기 (VHDL은 대소문자를 구분하지 않는다)
- 닫는 줄에 이름 붙이기 (`end entity;` → `end entity <이름>;`), 선택 키워드 `is` 붙이기 (`process (clk) is`)
- 공백, 정렬, 빈 줄, 주석

process의 위치는 옮기지 않는다. 기존 배치가 7절 순서와 다르면 영역 제목을 실제 process 위치에 붙이고,
머리말의 `구성`에 실제 순서를 적는다. 구조를 바꿔야 나아지는 곳은 `docs/VHDL_FOLLOWUPS.md`에 따로 적는다.

## 9. 검증

형식을 바꾼 파일마다 다음을 확인하고 결과를 증거 폴더에 남긴다. 실행하지 못한 항목은 미검증으로 적는다.

1. 바꾸기 전 기준선 (회귀 실행, 합성 netlist)
2. 토큰 비교 : 주석과 공백을 빼고 대소문자를 접은 토큰이 같은지, 다르면 8절의 허용 변경으로만 다른지.
   문자열과 문자 리터럴은 대소문자를 그대로 비교한다. `python3 -I tools/vhdl_semantic_compare.py <정리 전> <정리 뒤>`가
   `SAME` 또는 `SAME+<허용 차이>`(DECL, PAREN, CLOSE, IS, REORDER)를 내야 한다. 닫는 줄 이름의 값은 4번 compile이 확인한다.
3. port·generic 연결 비교, 생성 래퍼의 연결 목록 비교
4. compile과 elaboration (`xvhdl --2008`, `xelab`)
5. 기능 시험 (`tools/run_vhdl_validation.py`, 러너 밖 VHDL TB `tb_pwm_scope_vhdl`)
6. SystemVerilog·Verilog 참조·VHDL 동등성 시험 (`tools/run_sv_regression.py`)
7. 결함 주입 : 바꾸기 전·후 파일에 같은 결함을 넣고 결과 줄을 비교한다
8. 같은 조건의 합성 netlist·사용률과 경고·오류 비교
9. VSG 검사 (10절)
10. 구조도 생성기를 바꾸기 전·후 사본에서 돌려 결과 비교
11. 주석에 새로 쓴 시점과 조건은 RTL과 시뮬레이션으로 대조한다

## D. 도구

## 10. VSG 설정 (`tools/vhdl_style.yaml`)

### 설정 근거 (조사)

VSG(VHDL Style Guide) 3.36.0을 썼다. 규칙의 기본값과 선택지는 `vsg -rc <규칙>`으로 확인했다.

| 표준 항목 | VSG 규칙과 설정 |
|---|---|
| 예약어 소문자 | `case::keyword` lower |
| generic·상수 대문자, generic map 형식 인자 대문자 | `generic_007`, `constant_004`, `generic_map_002` upper |
| 인스턴스 이름 대문자 | `instantiation_008` upper |
| `in` 뒤 두 칸, `out` 뒤 한 칸 | `port_007` 2, `port_008` 1 |
| 기능 묶음 안 정렬, 묶음별·목록 전체 정렬 모두 허용 | `entity_017`, `entity_020`, `instantiation_010`, `architecture_026`, `architecture_027` compact_alignment no (빈 줄·주석 줄이 묶음을 끝내는 기본값 유지) |
| if 조건 괄호 | `if_002` (기본값) |
| 한 줄 120자 | `length_001` (기본값, 경고) |
| 여러 줄 상수의 둘째 줄은 한 단계 들여쓰기 | `constant_014` align_left |
| entity 바로 위 머리말 상자 허용 | `entity_003` allow_comment |
| 기존 초기값과 직접 entity 연결 유지 | `signal_007`, `variable_007`, `instantiation_034` 끔 |

VSG가 검사하지 않는 항목 : 주석 내용, 줄 끝 주석의 최소 간격(세 칸), 한 파일 안 정렬 방식 통일.

### 검사 방법

```
vsg -f <파일> -c tools/vhdl_style.yaml --all_phases
```

VSG는 앞 단계(구조)에서 위반이 나면 뒤 단계(공백·정렬) 결과를 보여 주지 않으므로 `--all_phases`를 쓴다.
`--fix`는 `--all_phases`와 함께 쓸 수 없고, 저장소 밖 사본에서만 돌려 결과를 검토한 뒤 반영한다.

### 실행 결과 (2026-12-10, VSG 3.36.0)

| 대상 | 위반 |
|---|---|
| 대표 3개 (목록 전체 정렬) | 0, 0, 0 |
| 대표 3개를 `--fix`로 묶음별 정렬한 사본 | 0, 0, 0 |
| 묶음 안 한 줄을 어긋낸 사본 5개 (port `:`, signal `:`, `=>`, 줄 끝 주석) | 5개 모두 위반 검출 |
| 형식 정리 전 대표 3개 (HEAD) | 391, 191, 111 (대부분 예약어 대문자) |
| 확대 적용 21개 (2026-12-11, RTL 16개, Package 2개, TB 3개) | 모두 0 |

이 설정은 표준을 적용한 파일의 기준이다. 2026-12-11 확대 적용으로 적용 범위의 RTL 20개와 TB 4개가 모두 표준을 따른다.
제외한 생성 래퍼 2개는 위반으로 나온다.

## 11. 다른 도구와의 호환

- `tools/run_sv_regression.py`와 `tools/run_vhdl_validation.py`는 entity 이름을 대소문자 구분 없이 찾아 바꾼다.
- `tools/render_signal_architecture.py`, `tools/render_state_diagrams.py`는 대소문자 구분 없이 읽고,
  `render_signal_architecture.py`는 주석을 먼저 지운다. `render_state_diagrams.py`는 FSM 파일의
  `nextstate_proc`, `case state is … end case;`, `if … then … end if;` 형태를 읽으므로 이 형태를 유지한다.
  두 도구는 결과를 저장소의 `docs/architecture`, `docs/state_diagrams`에 쓰므로 비교는 저장소 사본에서 한다.
- 생성 래퍼의 제약은 2절 끝을 따른다.

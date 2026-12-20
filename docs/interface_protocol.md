# v2 스트림 인터페이스 규약

상태 : 초안 (2026-12-20), 작업자 승인 전. v2 모듈 사이의 valid-ready 스트림이 지킬 규칙에 번호를 붙인다. 검사기 `tb/common/stream_checker.sv`가 이 번호로 실패를 알린다(`S2 FAIL : …`).

## 1. 범위

- 한 클럭 도메인 안에서 보내는 쪽 모듈과 받는 쪽 모듈을 잇는 스트림 한 갈래에 적용한다. 도메인을 건너는 곳은 async_fifo 같은 경계 모듈이 맡고, 그 양쪽이 각각 한 갈래다(5절).
- 신호 :

| 신호 | 방향 | 뜻 |
|---|---|---|
| `valid` | 보내는 쪽 → 받는 쪽 | '1' = 이번 클럭에 넘길 데이터가 있음 |
| `ready` | 받는 쪽 → 보내는 쪽 | '1' = 이번 클럭에 받을 수 있음 |
| `data` | 보내는 쪽 → 받는 쪽 | 데이터 |
| 부가 신호 (`last` 등) | 보내는 쪽 → 받는 쪽 | 데이터와 함께 넘기는 표시 |

- 리셋은 그 도메인에 동기된 active high 리셋이다(0-2 설계 문서 7절 R1, 결정 D6).
- 이 문서에서 "클럭"은 그 도메인 클럭의 상승 에지 하나이고, 신호 값은 그 에지에서 본 값이다.
- 이 문서가 정하지 않는 것 : 멈춤 방식(전역 enable / 모듈마다 valid-ready / 스키드 버퍼)과 CSR·대용량 데이터 버스 선택은 1단계 구조 결정 표에서 정한다. 이 문서는 valid-ready 스트림을 쓰기로 한 곳의 규칙만 적는다.

## 2. 규칙

| 번호 | 규칙 |
|---|---|
| S1 | 전송은 같은 클럭에서 `valid`와 `ready`가 모두 '1'일 때만 일어난다 |
| S2 | `valid` '1', `ready` '0'이면(멈춤) 다음 클럭에도 `valid`는 '1'이고 `data`와 부가 신호는 그대로다 |
| S3 | `valid`는 같은 클럭의 `ready`에 조합으로 의존하지 않는다. `ready`는 `valid`에 의존해도 된다 |
| S4 | 리셋 중과 리셋을 푼 첫 클럭에 `valid`는 '0'이다 |
| S5 | `last` 같은 부가 신호는 `data`와 같은 규칙을 따른다 |

규칙을 읽는 법 :

- S1 : 리셋이 '1'인 클럭은 전송으로 보지 않는다. 리셋이 걸린 첫 클럭에 `valid`·`ready`가 모두 '1'이어도 두 쪽 모두 그 에지에 리셋된다.
- S2 : 다음 클럭에 리셋이 '1'이면 S2를 보지 않는다. 리셋이 멈춘 데이터를 버린다.
- S3 : `valid`가 `ready`를 보고 정해지고 받는 쪽 `ready`도 `valid`를 보고 정해지면 두 모듈을 이었을 때 조합 루프가 생긴다. 그래서 한쪽(`valid`)만 막는다. 받는 쪽은 "데이터가 있을 때만 받는다"처럼 `ready`를 `valid`로 정해도 된다.
- S4 : 동기 리셋이라 리셋이 '1'인 첫 클럭에는 레지스터가 아직 리셋 전 값이다. 그래서 "리셋 중"은 리셋 '1'을 받은 클럭의 다음 클럭부터다. 같은 말로, 앞 클럭에 리셋이 '1'이었으면 이번 클럭의 `valid`는 '0'이다. 리셋을 푼 첫 클럭에는 전송이 없으므로 받는 쪽은 그 클럭의 `ready`를 무엇으로 두어도 된다.
- S5 : 멈춘 동안 부가 신호도 그대로다. 받는 쪽이 받지 않은 데이터의 `last`가 바뀌면 묶음 경계가 틀어진다.

## 3. 어떻게 확인하나

| 번호 | 시뮬레이션 검사기 | 형식 검증 | 린트·구조 검토 |
|---|---|---|---|
| S1 | 정의로 쓴다. 검사기가 이 식으로 멈춤(`valid` '1', `ready` '0')과 전송을 가른다 | 같음 | — |
| S2 | `stream_checker` (`S2 FAIL`) | 같은 `stream_checker` (보내는 쪽은 assert, 받는 쪽은 assume) | — |
| S3 | 보이지 않음 (아래) | 보이지 않음 (아래) | Yosys 구조 검사, RTL 검토 |
| S4 | `stream_checker` (`S4 FAIL`) | 같은 `stream_checker` | — |
| S5 | `stream_checker` (`S5 FAIL`, 부가 신호를 `side`에 이어 붙임) | 같은 `stream_checker` | — |

- S1은 규칙이라기보다 정의다. 받는 쪽이 이 조건 밖에서 데이터를 가져가지 않는지는 모듈마다의 TB와 형식 검증 속성이 본다. 예 : async_fifo의 형식 검증은 받아들인 쓰기를 `wr_en && !wr_full`, 꺼냄을 `rd_en && !rd_empty`로 세어 넘침·빈 읽기·순서(P1 ~ P4)를 증명한다(`formal/async_fifo/README.md` 1절).
- 검사기 사용법, 두 모드, 자체 시험은 `tb/common/README.md`에 있다.

### 3.1 S3을 시뮬레이션과 형식 검증으로 보기 어려운 까닭

검사기는 상승 에지에서 본 값만 본다. `valid`가 같은 클럭의 `ready`를 따라 바뀌어도 에지 값은 규칙을 지킨 것처럼 보인다. 예를 들어 `valid = 데이터 있음 && ready`로 만든 송신은 `ready` '0'인 클럭에 `valid`도 '0'이라 멈춤 자체가 생기지 않고, S2·S4·S5를 모두 지킨다. 형식 검증도 같은 에지 값으로 단언을 보므로 마찬가지다. 자체 시험의 `stream_send_valid_from_ready`가 이 경우이고, xsim·Verilator·sby 모두 PASS다(`tb/common/README.md` 3절).

받는 쪽 자리에 `ready = valid`를 두어 조합 루프로 드러내는 방법은 쓰지 않는다. 2026-12-20 저장소 밖 작은 시험에서 Verilator(`--lint-only -Wall`, `--binary -Wall`)는 루프 경고를 내지 않았고, Yosys는 `prep` 안의 `check`에서 루프 경고를 찍었지만 `flatten` 뒤의 `check -assert`는 문제 0으로 통과했다. 도구와 순서에 따라 결과가 달라 판정에 쓰기 어렵다.

### 3.2 S3을 실제로 확인하는 방법

1. RTL 검토 : `valid`를 레지스터에서 바로 내거나, `valid`를 만드는 조합 논리의 입력에 `ready`가 없는지 본다.
2. Yosys 구조 검사 : 보내는 모듈 하나를 읽어, 플립플롭을 지나지 않는 경로로 `ready` 입력에서 `valid` 출력에 닿는지 고른다. 닿는 경로가 있으면 `ERROR: Assertion failed: selection is not empty`로 끝난다(종료 코드 1).

```
yosys -q -p "plugin -i slang; read_slang <파일들> --top <모듈>; prep -top <모듈>; flatten; memory_map; dffunmap; select -assert-none o:<valid 출력> %ci*:-\$dff i:<ready 입력> %i"
```

- `o:<valid 출력> %ci*:-\$dff`는 `valid` 출력에서 입력 쪽으로 거슬러 가되 `$dff` 셀은 지나지 않는다. `i:<ready 입력>`과 겹치면 조합 경로가 있다.
- `dffunmap`은 리셋·enable이 달린 플립플롭을 `$dff`와 MUX로 풀어 `-\$dff` 하나로 모든 플립플롭에서 멈추게 한다. `memory_map`은 모듈 안 메모리를 플립플롭과 MUX로 풀어, 클럭에 맞춰 쓰는 메모리를 조합으로 지나가지 않게 한다.
- `valid`가 포트가 아니고 식(예 : async_fifo의 `!rd_empty`)이면 그 식의 신호(`rd_empty`)를 `o:`에 쓴다.
- 확인 결과는 `docs/evidence/stream_checker_2026-12-20/README.md`에 있다.

## 4. 검사기를 붙이는 쪽

| 붙이는 곳 | 모드 | 뜻 |
|---|---|---|
| 검증하는 모듈이 보내는 쪽 | `CHECK_MODE 0` (보내는 쪽 검증, assert) | 그 모듈이 규칙을 지키는지 본다. 시뮬레이션과 형식 검증 모두 |
| 검증하는 모듈이 받는 쪽, 형식 검증 | `CHECK_MODE 1` (받는 쪽 검증, assume) | 입력 스트림이 규칙을 지킨다고 가정하고 모듈을 증명한다. 증명 범위가 규칙을 지키는 입력으로 좁아진다 |
| 검증하는 모듈이 받는 쪽, 시뮬레이션 | 어느 쪽이든 (두 모드 모두 실패를 알린다) | TB 자극이 규칙을 지키는지 본다 |

## 5. 0-2 async_fifo에 대응시키기

async_fifo(0-2 설계 문서 4.2절)는 두 도메인의 경계라 스트림 두 갈래로 본다.

| 쪽 | FIFO의 역할 | 클럭·리셋 | `valid` | `ready` | `data` | 부가 신호 |
|---|---|---|---|---|---|---|
| 읽기 쪽 | 보냄 | `rd_clk`, `rd_rst` | `!rd_empty` | `rd_en` | `rd_data` | 없음 |
| 쓰기 쪽 | 받음 | `wr_clk`, `wr_rst` | `wr_en` | `!wr_full` | `wr_data` | 없음 |

- 읽기 쪽 : FIFO가 규칙을 지켜야 한다. `rd_empty`는 꺼냄(전송)이 있어야만 '1'이 되므로 멈춘 동안 `!rd_empty`는 '1'로 남고, show-ahead(7절 F3)라 `rd_data`는 꺼내기 전까지 맨 앞 데이터 그대로다(S2). `rd_empty`는 레지스터라 `rd_en`에 조합으로 의존하지 않는다(S3). 리셋 중 `rd_empty`는 '1'이다(S4).
- 쓰기 쪽 : FIFO가 받는 쪽이다. FIFO의 명세는 "`wr_full`이면 쓰기 요청은 무시된다"(4.2절)이고 리셋 중 쓰기 요청도 받아들이지 않는다(TB TC9). 무시할 뿐이므로 보내는 쪽이 가득 찬 동안 `wr_en`을 내리거나 `wr_data`를 바꿔도, 리셋 중 `wr_en`을 '1'로 두어도 FIFO는 맞게 동작한다. 즉 FIFO는 보내는 쪽에 S2·S4를 요구하지 않는다. 규약을 지키는 보내는 쪽과 이을 수 있지만, 규약보다 느슨한 받는 쪽이다.
- 그래서 쓰기 쪽에 검사기를 붙이면 FIFO 명세상 정상인 TB 자극(TC4 : 가득 찬 동안 쓰기를 시도하다 거둠, TC9 : 리셋 중 `wr_en` '1')이 S2·S4 FAIL로 나온다. 이것은 FIFO 결함이 아니라 TB가 규약보다 넓은 자극을 주는 것이다.
- 형식 검증에서 쓰기 쪽에 받는 쪽 검증(assume)으로 붙이면 증명기가 규칙을 지키는 쓰기만 고르므로, 지금 증명(쓰기 요청이 아무렇게나 와도 P1 ~ P4가 성립)보다 범위가 좁아진다. 그래서 저장소의 형식 검증 설정에는 넣지 않는다.
- 0-2의 기본 작업(`flow/flow02/run_flow02.py`의 29개 작업, `formal/async_fifo/*.sby`)에는 이 검사기를 넣지 않았다. 맞물림 확인 결과는 `docs/evidence/stream_checker_2026-12-20/README.md`에 있다.

읽기 쪽에 붙이는 bind 문 :

```
bind async_fifo stream_checker #(
   .DATA_W     (DATA_W),
   .SIDE_W     (1),
   .CHECK_MODE (0)
) u_rd_stream_checker (
   .clk   (rd_clk),
   .rst   (rd_rst),
   .valid (!rd_empty),
   .ready (rd_en),
   .data  (rd_data),
   .side  (1'b0)
);
```

## 6. 남은 점

- 1단계 구조 결정 표에서 멈춤 방식과 버스 선택이 정해지면, valid-ready를 쓰는 경계마다 이 규약을 적용할지 이 문서에 적는다.
- S3 구조 검사를 v2 실행기의 린트 단계에 넣을지는 실행기의 린트 단계를 정할 때 함께 정한다(`docs/sv_subset.md` 4절).
- TB가 검사기의 FAIL 수를 자기 판정에 넣는 방법(`tb/common/README.md` 2.3절)을 기존 TB에 적용할지는 정하지 않았다. 지금 `tb_async_fifo.sv`는 검사기 FAIL 수를 읽지 않는다.

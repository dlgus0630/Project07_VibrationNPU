# async_fifo 형식 검증

상태 : 준비 (2026-12-13). 작업자의 RTL `v2/rtl/common/async_fifo.sv`가 아직 없어 **실제 증명 결과는 없다**. 저장소 밖에서 포트만 있는 스텁에 붙여, 도구가 파일을 읽고 속성이 실제로 터지는지만 확인했다(4절).

## 1. 무엇을 증명하나

검사 모듈 `async_fifo_checker.sv`를 `async_fifo_bind.sv`로 async_fifo 안에 붙인다(R13 방식). 두 파일은 내용 전체가 `` `ifdef FORMAL`` 안이다. 속성은 즉시 `assert` + `$past` + `past_valid`로 쓴다(R11·R12 규칙).

| 번호 | 내용 | 방식 | 깊이 | cover |
|---|---|---|---|---|
| A1 ~ A3 | 가정 : 시작 상태에서 두 리셋 '1'. 각 리셋은 반대 도메인이 리셋 에지를 하나 받은 뒤 자기 도메인이 리셋 에지 2개를 더 받아야 풀림. 풀린 리셋은 다시 걸리지 않음 | `assume` (전역 단계마다) | — | — |
| P1 | 넘침 없음 : 받아들인 쓰기 수 − 꺼낸 수 ≤ 2^ADDR_W | 두 도메인 카운터(폭 ADDR_W + 2)의 차, 조합 `assert` | prove, ADDR_W 2 | C1 wr_full '1' 도달 |
| P2 | 빈 읽기 없음 : 받아들인 쓰기 수 − 꺼낸 수 ≥ 0 | 같은 차의 부호 비트, 조합 `assert` | prove, ADDR_W 2 | C2 가득 찬 뒤 모두 꺼내 rd_empty '1' |
| P3 | 그레이 포인터는 자기 클럭 에지마다 최대 1비트 바뀜 (리셋 에지 제외) | 도메인 클럭 블록, 앞 에지 값과의 XOR에 `$onehot0` | prove, ADDR_W 2 | — |
| P4 | 순서와 값 : 고른 순번 chosen번째로 쓴 데이터가 chosen번째 꺼낼 때 rd_data로 나옴 | chosen은 리셋·initial 없이 자기 값을 유지하는 레지스터(시작값 자유) | prove, ADDR_W 2 | C3 chosen번째 데이터를 꺼냄 |

- prove : `async_fifo_prove.sby`, `multiclock on`, 엔진 `abc pdr`. 2026-12-13 두 클럭 사전 확인에서 `smtbmc` prove는 참 속성의 귀납이 막혀 UNKNOWN이었고 `abc pdr`은 참 PASS·거짓 FAIL로 맞았다. pdr은 깊이 제한 없이 증명한다.
- cover : `async_fifo_cover.sby`, 같은 설정, 엔진 `smtbmc yices`, depth 60(전역 단계 수).
- chosen을 `(* anyconst *)` 속성으로 만들면 slang 앞단에서 상수가 되지 않는다(단계마다 바뀌는 자유 입력이 되어 "chosen이 바뀌지 않음" 참 속성이 FAIL). `$anyconst`는 slang이 `unknown system name`으로 거부한다. 그래서 자기 값을 유지하는 레지스터를 쓴다(2026-12-13 저장소 밖 사전 확인).

## 2. 깊이를 줄인 까닭

증명은 `read_slang -G ADDR_W=2`(깊이 4)로 읽는다. 기본값 3(깊이 8)과 같은 RTL 코드를 parameter만 바꿔 쓰므로, 포인터 증가, 이진 → 그레이 변환, 2단 동기화, full·empty 비교가 모두 같은 식에 폭만 다르다. 검사 모듈도 ADDR_W에 맞춰 폭을 정한다.

ADDR_W 2는 그 식들의 모든 부분이 남는 가장 작은 값이다. 포인터가 3비트라 그레이 full 비교의 "위 2비트 반전, 나머지 같음"에서 "나머지"가 1비트 남는다(ADDR_W 1이면 포인터가 2비트라 "두 비트 모두 반전"이 되어 깊이 8의 식과 모양이 달라진다). 변환식을 `b ^ (b >> 2)`로 잘못 쓰면(MV8) 3비트에서도 연속한 두 값 사이에 2비트가 바뀐다(예 : 001 → 010).

깊이 8 그대로의 증명이 필요하면 `-G ADDR_W=2`를 빼고 돌린다(시간이 늘어난다, [미확인]).

## 3. 실행

OSS CAD Suite는 PATH에 없으므로 앞에 붙인다. sby는 `.sby` 파일 옆에 작업 폴더를 만들므로 `-d`로 Git 제외 폴더 `build/` 아래에 둔다.

```
export PATH=$HOME/tools/oss-cad-suite-20261211/oss-cad-suite/bin:$PATH
cd v2/flow/formal/async_fifo
sby -f -d ../../../../build/formal/async_fifo_prove async_fifo_prove.sby
sby -f -d ../../../../build/formal/async_fifo_cover async_fifo_cover.sby
```

기대 : prove는 `DONE (PASS, rc=0)`, cover는 C1 ~ C3이 모두 `Reached cover statement`이고 `DONE (PASS, rc=0)`.

## 4. 스텁 확인 (2026-12-13, 저장소 밖)

포트와 상수 출력만 있는 스텁(rd_empty '1', wr_full '0', rd_data 0, 그레이 포인터 0)에 붙였다. 결과는 검사 모듈이 읽히고 속성이 터진다는 것만 말한다. 증명의 옳고 그름은 작업자 RTL로 확인한다.

| 작업 | 결과 |
|---|---|
| prove, 스텁 | P1 FAIL (14단계, 쓰기 5개를 받고 꺼냄 0개 : 깊이 4 초과) |
| prove, 상수만 바꾼 스텁 (wr_full '1', rd_empty '0') | P2 FAIL (7단계) |
| prove, 상수만 바꾼 스텁 (rd_empty '0') + P1·P2를 뺀 검사 모듈 사본 | P4 FAIL (8단계, chosen 0번째 쓰기 0x40, 꺼낼 때 rd_data 0) |
| prove, 검사 모듈만 최상위 + P1·P2·P4를 뺀 사본 | P3 FAIL (rd_ptr_gray 0 → 5) |
| cover, 스텁 | C1 ~ C3 모두 Unreached (스텁이 가득 차거나 꺼내지 않으므로 맞음) |

## 5. 남은 일

- 작업자 RTL이 생기면 prove와 cover를 돌려 결과를 여기에 적는다.
- 뮤테이션 MV7(full 판정에서 상위 비트 반전 누락), MV8(그레이 변환을 `b ^ (b >> 2)`로)은 작업자 RTL이 생긴 뒤 저장소 밖 사본에서 돌린다. 예상 [판단] : MV7은 P1(가득 찬 뒤 쓰기를 받음), MV8은 P3이 FAIL.
- A2는 동기화 레지스터를 리셋하는 설계와 하지 않는 설계를 모두 덮도록 정했다. 증명이 리셋 순서 때문에 FAIL하면 반례의 리셋 구간부터 본다.

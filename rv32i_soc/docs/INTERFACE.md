# M1 CPU와 메모리 계약

이 계약은 기준 CPU와 향후 5단 CPU가 공유합니다. Basys3의 단일 클럭과 동기식 active-high reset을 가정합니다. 보드 핀과 reset 동기화는 보드 래퍼의 책임입니다.

## 포트와 사이클

| 방향 | 신호 | 계약 |
|---|---|---|
| CPU → 메모리 | `req_valid, req_addr[31:0], req_wdata[31:0], req_wstrb[3:0]` | 주소는 4바이트 정렬된 실제 byte 주소. strobe 0은 word read, 그 외에는 byte lane별 write. |
| 메모리 → CPU | `req_ready` | 상승 에지에서 valid와 함께 1이면 명령을 수락. 수락 전까지 valid와 payload를 유지. |
| 메모리 → CPU | `resp_valid, resp_rdata[31:0], resp_error` | 수락한 read/write마다 응답 한 번. 오류 또는 write의 rdata는 0. |
| CPU → 메모리 | `resp_ready` | 상승 에지에서 valid와 함께 1이면 응답 소비. 대기 중 memory는 valid와 payload 유지. |

IF와 LSU는 이 계약의 독립 포트를 사용합니다. IF는 항상 read입니다. M1 BRAM은 포트마다 한 건을 유지하며 요청을 에지 N에 수락하면 N 직후 응답을 등록해 다음 에지에 전달할 수 있습니다. 소비 에지에는 새 요청을 수락하지 않습니다. CPU는 고정 지연을 가정하지 않고 응답 handshake까지 기다립니다. reset은 양 끝에 함께 적용합니다. reset 전 수락한 BRAM write는 이미 메모리에 반영될 수 있으며 BRAM 내용은 reset으로 초기화하지 않습니다.

## 바이트 순서와 주소

- Little-endian입니다. DMEM의 주소 하위 비트로 strobe와 offset을 결정합니다. 예를 들어 `SB 0xAB → 0x10000003`에서는 주소 `0x10000000`, strobe `1000`, 데이터 `0xAB000000`을 전송합니다.
- halfword의 bit 0 또는 word의 bits 1:0이 0이 아니면 CPU가 예외를 보고하고 포트 요청을 발행하지 않습니다. fetch·분기 목적지는 4바이트 정렬입니다. JALR은 bit 0을 지운 뒤 검사합니다.
- CPG236 패키지의 Basys3에서 초기 IMEM은 `0x00000000–0x00003FFF`, DMEM은 `0x10000000–0x10003FFF`로 잡습니다. 정렬된 물리 주소가 포트 범위를 벗어나면 응답 오류입니다. 주소 크기는 파라미터로 조정합니다. 가속기 제어 `0x43C00000`, 공용 BRAM `0x40000000`은 통합 단계에서 연결합니다.
- IMEM 초기 이미지 형식은 한 줄에 32비트 hex word 하나입니다. 테스트용 벡터는 생성 스크립트가 작성합니다.

## 파이프라인 전환 조건

BRAM 응답을 IF/ID에 기록할 때 요청 시점의 PC를 사용합니다. redirect와 오래된 fetch 응답이 겹치면 응답을 소비하고 폐기할 수 있도록 요청 메타데이터를 보존합니다. LSU 응답을 받기까지 MEM은 요청을 한 번만 발행하고 EX/MEM을 유지합니다. 더 오래된 메모리 예외와 젊은 redirect가 경쟁하면 메모리 예외가 우선합니다. M1 trace를 다음 단계에서도 유지해 같은 기준 모델과 비교합니다.

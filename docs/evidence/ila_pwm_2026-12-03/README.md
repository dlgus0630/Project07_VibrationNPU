# PWM ILA 블록 디자인 검증 — 2026-12-03

오실로스코프의 50%·25%·LOW 세 조건을 내부 분류·안전 상태와 함께 관측하는 선택형 Native ILA 구성입니다.
12개 포트, 총 32비트, 16,384 samples, 100 MHz 연속 저장을 사용합니다.

| 파일 | 내용 |
|---|---|
| `block_design.log` | Vivado 2024.2 실제 BD 검증·IP 출력 생성·연결/폭 검사 로그, 종료 코드 0 |
| `system_ila.bd` | 이번에 생성한 ILA 포함 BD 원본 |
| `baseline_system.bd` | 비교에 사용한 기존 2026-11-15 BD 원본 |
| `pwm_ila_probes.tsv` | 번호·이름·폭·연결된 기존 출력과 net |
| `generated_ila_ports.txt` | 실제 생성된 ILA VHDL의 헤더·entity 포트 선언 발췌 |
| `validation.json` | 비교 결과·소스와 원본 계측 사진의 SHA-256 |
| `check_connections.py` | 보관된 두 BD와 생성된 entity 선언의 독립 비교 |

실행: 저장소 루트에서 `python3 docs/evidence/ila_pwm_2026-12-03/check_connections.py`.
Vivado 연결 검사는 `vivado -mode batch -source vivado/check_pwm_ila.tcl`로 다시 실행합니다.

ILA를 제외한 기존 9개 모듈, 외부 포트 13종, AXI/BRAM 인터페이스 7개, 기능 net 47개,
주소 맵이 동일합니다. VHDL 연산 소스 22개와 기존 오실로스코프 사진 3개의 해시는
앞선 [파형 캡처 기록](../gui_2026-12-03/capture_manifest.json)과 같습니다.
기존 20 kHz·50%·25%·래치 LOW VCD 검사도 재확인했습니다.

초기 구성에서 Vivado IPI가 ILA를 AXI 모드로 초기화해 포트 폭이 달라지는 문제를 확인하고,
`C_MONITOR_TYPE=Native`를 명시해 수정했습니다. 보관된 로그·BD는 수정 후 실제 핀 폭까지 통과한 결과입니다.
보드 preset의 DDR skew 및 기존 BRAM 주소 폭 경고는 로그에 남아 있습니다.

이번 결과는 BD 연결과 IP 생성 확인입니다. 전체 디버그 설계의 합성·배치배선·bit/LTX 생성과
실물 ILA 트리거·캡처는 실행하지 않았습니다. 트리거 함수는 Tcl 로드와 인자 검사까지 확인했습니다.
공식 MATLAB/sim gate 마커와 기존 계측 자료·routed 타이밍 보고서는 갱신하지 않았습니다.

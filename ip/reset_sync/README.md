# reset_sync

비동기 인가, 동기 해제 리셋 동기화기입니다. 2026-09 Zybo 보드 검증에 쓴 Verilog 참조(`reference/verilog_2026-09/rtl/reset_sync.v`)를 동작 그대로 SystemVerilog로 옮겼습니다. 옮긴 기존 모듈이므로 동작을 바꾸지 않습니다.

## 기능

- `async_reset`이 1이 되면 클럭과 상관없이 즉시 `sync_reset` = 1
- `async_reset`이 0이 되면 그 뒤 두 번째 `clk` 상승 에지에서 `sync_reset` = 0
- 해제 도중 다시 인가되면(클럭 사이의 짧은 펄스 포함) 즉시 1이 되고 해제를 처음부터 다시 센다
- 전원 투입 직후 값은 1 (FPGA 구성 초기값)

## 인터페이스

| 포트 | 방향 | 폭 | 설명 |
|---|---|---:|---|
| `clk` | 입력 | 1 | 리셋을 받을 클럭 도메인 |
| `async_reset` | 입력 | 1 | 비동기 리셋 요구, 1이 인가 |
| `sync_reset` | 출력 | 1 | `clk` 도메인 리셋, 1이 리셋 |

| 시점 | `sync_reset` |
|---|---|
| `async_reset` 상승 즉시 | 1 |
| 해제 뒤 첫 상승 에지 | 1 |
| 해제 뒤 두 번째 상승 에지 | 0 |

지연 : 인가 0클럭(비동기), 해제 2클럭. 이 모듈이 리셋을 만들므로 자신은 리셋 입력이 없습니다.

## 파라미터

외부 파라미터는 없습니다. 내부 동기화 단수 `STAGES` = 2 (localparam, 현재 값).

## 구현 메모

- 두 플립플롭에 `ASYNC_REG = "TRUE"`를 붙여 가까이 배치하고 동기화기로 표시합니다.
- 순차 논리는 `clk` 에지만 쓰는 것이 설계 규칙이지만, 비동기 인가가 이 모듈의 기능이므로 `async_reset` 에지를 감지 목록에 둡니다. 이 예외는 이 모듈에만 허용합니다.

## 검증

| 항목 | 내용 | 위치 |
|---|---|---|
| 자동 판정 TB | TC1 전원 투입·비동기 인가, TC2 두 번째 에지 해제, TC3 재인가·재시작, TC4 여러 클럭 인가 뒤 해제 | `tb/tb_reset_sync.sv` |
| Assertion | A1 인가 중에는 항상 1, A2 마지막 인가 뒤 정확히 두 번째 상승 에지에서 해제(TB 기준 카운터와 매 에지 비교) | `tb/tb_reset_sync.sv` |
| 경계 조건 | 전원 투입 값과 인가 없는 전원 투입 해제, 해제 도중 재인가, 1 ps 펄스, 여러 클럭 인가 | 위 TB와 동등성 TB |
| 동등성 | Verilog 참조·VHDL과 1 ns마다 200,030회 비교. 인가 없는 전원 투입 30 ns(해제 기대값도 확인) 뒤 무작위 인가·해제와 1 ps 펄스 | `fourier/tb/equivalence/tb_reset_sync_equivalence.sv` |
| 기능 커버리지 | 선택 항목이며 아직 없음. A2가 실제로 해제를 검사한 횟수만 센다 | — |
| 파라미터 회귀 | 해당 없음 (외부 파라미터 없음) | — |
| 합성·타이밍·자원 | SystemVerilog 전체 배치배선(기준선) 보고서에 연결할 예정 | 미실행 |

실행 : `python3 tools/run_sv_regression.py` (gate 밖 XSim, `--relax` 없음)

## 알려진 제약

- `async_reset`의 글리치를 거르지 않습니다. 짧은 펄스도 리셋으로 받아들입니다.
- `clk`가 멈추면 인가는 되지만 해제되지 않습니다.
- `async_reset`에서 동기화 FF로 가는 비동기 경로는 타이밍 예외 대상입니다. 근거는 `docs/timing-exceptions.md`에 정리할 예정입니다.

## 사용 예

클럭 도메인마다 하나씩 둡니다.

```systemverilog
reset_sync u_reset_sync (
    .clk         (clk),
    .async_reset (ext_reset),
    .sync_reset  (rst)
);
```

## 상태

| 단계 | 결과 | 증거 경로 |
|---|---|---|
| 단독 시뮬레이션 | PASS, Verilog 참조·VHDL 동등성 포함 (XSim, SystemVerilog (2026-12-07)) | [docs/evidence/sv_migration_2026-12-07/reset_sync](../../docs/evidence/sv_migration_2026-12-07/README.md) |
| 파라미터 회귀 | 해당 없음 | — |
| 합성 | 미실행 | — |
| 구현 (XC7Z020) | 미실행 | — |
| Project07 통합 시뮬레이션 | 미실행 (최상위를 옮긴 뒤) | — |
| Zybo 보드 | 미실행 | — |

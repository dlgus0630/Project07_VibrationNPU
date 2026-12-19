# 현재 상태

- 기준일 : 2026-12-19
- 기준 커밋 : `40432e9`. 이 뒤의 2026-12-19 정리 커밋은 `.md` 파일과 `docs/` 아래 문서만 바꿨다.

v1은 2026-12에 VHDL 설계(`fourier/vhdl`)를 동작 기준으로 고정했다. SystemVerilog 이전은 Verilog 참조 15개 모듈 중 10개에서 멈췄다([`fourier/rtl/README.md`](fourier/rtl/README.md)). 새 설계는 v2([main 브랜치](https://github.com/dlgus0630/Project07_VibrationNPU/tree/main))에서 SystemVerilog로 진행한다.

## 언어별 상태

| 판 | 위치 | 상태 | 근거 |
|---|---|---|---|
| Verilog 참조 | `reference/verilog_2026-09/` | Zybo 보드에서 확인(2026-09). 합성하지 않는다 | 아래 "빌드" 표의 비트스트림 SHA-256 `96ab94c7…` |
| VHDL | `fourier/vhdl/` | v1 동작 기준(고정). XSim 동등성 통과. Zybo 전체 시스템에서는 아직 실행하지 않았다 | [README](README.md)의 언어 이력 문단, [VHDL RTL 설계·검증](docs/VHDL_DESIGN.md) |
| SystemVerilog | `fourier/rtl/`, `fourier/tb/`, `ip/reset_sync/` | 10/15 모듈에서 멈춤. 빌드에 쓰지 않는다 | [`fourier/rtl/README.md`](fourier/rtl/README.md) |
| v2 | main 브랜치 | 진행 중 | [main](https://github.com/dlgus0630/Project07_VibrationNPU/tree/main) |

Verilog 참조 위치 : `reference/verilog_2026-09/rtl/`(TB는 `reference/verilog_2026-09/tb/`). 2026-12-07 `fourier/rtl/*.v`, `common/reset_sync.v`, `fourier/tb/*.v`에서 내용 변경 없이 옮겼다. 옮긴 뒤 XSim 회귀 22개(Verilog 참조 단독 9개, Verilog↔VHDL 13개)가 이전 기록과 같은 결과로 통과했다([기록](docs/evidence/reference_move_2026-12-07/README.md)).

## 빌드

| 구성 | build_id | 설계 ID | 커밋 | 비트스트림 SHA-256 | 상태 |
|---|---|---|---|---|---|
| 2026-09 Verilog 참조 구현 (참고) | 기록 없음 | 기록 없음 | `6e0d1fb` (비트스트림을 기록한 커밋) | `96ab94c7ae845546146a015df6eda44db279baa734a3c3b6011eb45e0768d017` | 보드에서 확인 |

참고 행의 증거 : [타이밍](docs/evidence/2026-09-17_timing.rpt) · [자원](docs/evidence/2026-09-17_utilization.rpt) · [DRC](docs/evidence/2026-09-17_drc.rpt) · [산출물 해시와 보드 확인 기록](HANDOFF.md#gate와-artifact의-정확한-현재-상태)

## 공통 상수 (W1-7)

`config/constants.json`이 원본이고 `python3 tools/generate_constants.py`가 SystemVerilog package(`fourier/rtl/pkg/generated/`), 펌웨어 C 헤더(`fourier/firmware/generated/`), Python 모듈(`tools/generated/`)을 만든다. [기록](docs/evidence/constants_2026-12-08/README.md)

| 항목 | 상태 |
|---|---|
| 원본과 생성기, 생성 파일 3개 | 완료 |
| 기존 값 대조 (펌웨어 42, Verilog 참조 17, VHDL 32, Vivado 4) | 95개 모두 같음 |
| SystemVerilog 설계·시험이 생성 package 사용 | 완료, 회귀 10개 PASS |
| SystemVerilog 회귀 실행기가 생성 파일 확인 | 완료 |
| `tools/gates.py`에서 생성 파일·펌웨어 값 검사 | v1 고정으로 하지 않음 |
| 펌웨어·Python 도구가 생성 파일 사용 | v1 고정으로 하지 않음. `--check`가 손으로 적은 펌웨어 값을 대조한다 |

## 재실행 기록

2026-12-07 재실행 : README 14-1의 연속 감시 가상 BSP 시험 8개와 PC 수집 시험(3,993 µs)은 저장된 실행 기록이 없어 보드 없이 다시 돌렸고 모두 통과했다([기록](docs/evidence/host_tests_2026-12-07/README.md)).

## 사용자 결정

| 번호 | 항목 | 결정 |
|---|---|---|
| D-P0 | VHDL 이전 이유 | 안전 분야 FPGA에서 많이 쓰는 VHDL 설계 경험을 쌓으려고 같은 설계를 VHDL로 다시 구현했고, 클럭 단위 동등성 시험으로 동작이 같음을 확인했다. |
| D-P0 | v1 고정 태그 이름 | `v1.0` (2026-12-19 결정). 이 `v1` 브랜치의 고정 커밋에 붙인다. 고정 뒤에 v1을 고치면 `v1` 브랜치에 커밋하고 `v1.1`처럼 새 태그를 붙인다. 처음 붙인 `v1-freeze-2026-12`는 같은 날 `v1.0`으로 바꿨다. 2026-12-07에 정한 `vhdl-2026-11-15`는 VHDL판을 작업 폴더에서 내리기 직전 커밋에 붙이기로 한 이름이었으나, VHDL판을 내리지 않게 되어 쓰지 않는다. |
| — | 새 설계·시험 폴더 구조 | 2026-12-07 결정. `reference/verilog_2026-09/` 이동과 옮긴 10개 모듈의 폴더(`fourier/rtl/`, `fourier/tb/`, `ip/reset_sync/`)까지 적용했고, SystemVerilog 이전 중단으로 거기서 멈췄다. |

## 이전 판

2026-12-07 판의 마일스톤(M0 ~ M5)과 대기 결정(D-P1 ~ D-P5), 폴더 구조 계획은 커밋 `c663def`의 STATUS.md에 있다.

# 경로 표 (2026-12 구조 이동)

2026-12에 main을 v2 설계 흐름 구조로 옮겼다. `v2/` 아래에 있던 파일을 맨 위 폴더로 올리고, v2가 쓰던 v1 파일 세 묶음을 새 자리로 옮겼다. 파일 이름은 바꾸지 않았다(SDC만 아래 표대로 `<모듈>.sdc`가 되었다). 옮길 때 `git mv`만 썼으므로 `git log --follow <새 경로>`로 옛 이력을 따라갈 수 있다.

옛 경로를 적은 문서는 이 표로 바꿔 읽는다.

## 1. 옛 경로 → 새 경로

| 옛 경로 | 새 경로 | 비고 |
|---|---|---|
| `v2/docs/*` | `docs/` | `evidence/` 포함 |
| `v2/tb/*` | `tb/` | |
| `v2/flow/formal/<모듈>/` | `formal/<모듈>/` | 검사 모듈과 `.sby`를 같이 |
| `v2/flow/fpga/*.xdc` | `constraints/fpga/` | `sync_2ff.xdc` 포함 |
| `v2/flow/asic/<모듈>/constraint.sdc` | `constraints/asic/<모듈>.sdc` | `config.mk`의 `SDC_FILE`이 이 경로를 쓴다 |
| `v2/flow/fpga/` (나머지) | `flow/fpga/` | `run_fpga.tcl`, README |
| `v2/flow/asic/` (나머지) | `flow/asic/` | `<모듈>/config.mk` 포함 |
| `v2/flow/flow02/` | `flow/flow02/` | |
| `v2/flow/sv_matrix/` | `flow/sv_matrix/` | |
| `tools/sim_runner.py` (v1) | `flow/common/sim_runner.py` | 이제 v2 소유다 |
| `measurements/dataset_50pct/` (v1) | `model/baseline/v1_dataset/` | 단순 기준선의 회귀 확인용 |
| `docs/evidence/baseline_threshold_2026-12-19/` (v1) | `model/baseline/` | 스크립트, 결과, README |
| `v2/rtl/common/`, `v2/rtl/core/` (앞으로) | `rtl/common/`, `rtl/core/` | 작업자 RTL이 들어올 자리. `config.mk`와 TB README가 이 이름을 쓴다 |

- 실행 결과 폴더 `build/<이름>/`(Git 제외)은 바뀌지 않았다. 실행기는 저장소 루트에서 부른다(예 : `python3 flow/flow02/run_flow02.py`).
- `docs/evidence/` 아래 기록 파일과 README의 날짜 있는 확인 기록에는 그때의 옛 경로가 그대로 남아 있다. 기록이라 고치지 않았다.

## 2. v1 파일

위 표의 세 묶음 말고 나머지 v1 파일(`artifacts/` `common/` `config/` `data/` `docs/` `fourier/` `ip/` `matlab/` `measurements/` `reference/` `tests/` `tools/` `vivado/`, 루트의 `.md`·`.m`·`requirements.txt`)은 main에서 지웠다.

v1 파일은 `v1` 브랜치와 `v1.0` 태그에 그대로 있다.

- 태그 : https://github.com/dlgus0630/Project07_VibrationNPU/tree/v1.0
- 파일 하나로 가는 주소 : `https://github.com/dlgus0630/Project07_VibrationNPU/blob/v1.0/<옛 경로>` (폴더는 `tree/v1.0/<옛 경로>`)

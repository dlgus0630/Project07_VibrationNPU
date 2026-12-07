# Verilog 참조 구현 (2026-09)

2026-09 Zybo Z7-20 보드 검증에 쓴 Verilog 설계와 시험 코드입니다. SystemVerilog 설계를 클럭 단위로 비교하는 기준으로만 쓰며, 합성하지 않고 내용도 바꾸지 않습니다. 내용이 바뀌면 `tools/check_vhdl_preservation.py`가 실패합니다.

| 폴더 | 내용 | 옮기기 전 위치 |
|---|---|---|
| `rtl/` | 설계 14개와 `reset_sync.v` | `fourier/rtl/`, `common/reset_sync.v` |
| `tb/` | 자동 판정 시험 9개 | `fourier/tb/` |

- 마지막 내용 변경은 커밋 `6e0d1fb`(2026-09-17)입니다. 2026-12-07에 `git mv`로 위치만 옮겼습니다.
- `$readmemh`는 파일 이름만 씁니다. 시뮬레이션 작업 폴더에 `data/*.mem`을 복사한 뒤 실행합니다.
- 2026-09-17 실행 로그는 `docs/evidence/2026-09-17_tb_*.log`, 옮긴 뒤 다시 돌린 결과는 [`docs/evidence/reference_move_2026-12-07/`](../../docs/evidence/reference_move_2026-12-07/README.md)에 있습니다.
- 학습용 주석 사본은 [`docs/study/reference/verilog_2026-09/rtl/`](../../docs/study/reference/verilog_2026-09/rtl/)에 있습니다.

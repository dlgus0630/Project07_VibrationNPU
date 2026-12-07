# Verilog 참조 이동 뒤 회귀 (2026-12-07)

Verilog 참조를 `fourier/rtl/`, `common/reset_sync.v`, `fourier/tb/`에서 [`reference/verilog_2026-09/`](../../../reference/verilog_2026-09/README.md)로 옮긴 뒤 gate 밖에서 XSim을 직접 실행했다. 이동은 `git mv`이고 내용은 바꾸지 않았다(참조 24개와 학습 사본 15개, 모두 R100). 시뮬레이션만 했으며 합성·구현·보드 측정은 하지 않았다.

| 회귀 | 시험 수 | 결과 | 이전 기록과 비교 | 출처 |
|---|---:|---|---|---|
| Verilog 참조 단독 | 9 | 9/9 PASS | [2026-09-17 로그](../)와 PASS 줄이 같다 | XSim, Verilog 참조 (2026-12-07) |
| Verilog 참조 ↔ VHDL 동등성·기능 | 13 | 13/13 PASS | [2026-11-15 기록](../readability_complete_2026-11-15/validation.json)과 PASS 줄이 같다 | XSim, VHDL (2026-12-07) |

## 실행 방법

Verilog 참조 단독 : 작업 폴더 `build/reference_move_2026-12-07/verilog/`에 `data/*.mem`을 복사한 뒤 Vivado 2024.2로 실행했다.

```sh
xvlog reference/verilog_2026-09/rtl/*.v reference/verilog_2026-09/tb/*.v
xelab --relax work.<tb> -s <tb>
xsim <tb> -runall -log <tb>.log
```

- 시험 목록은 2026-09의 `vivado/run_simulations.tcl`과 같다 : `tb_mac`, `tb_fft_npu`, `tb_core`, `tb_axi`, `tb_spi`, `tb_fault_latch`, `tb_safety_supervisor`, `tb_speed_pi_integration`, `tb_fourier_motor`.
- 판정 : 로그에 `TEST PASS <tb>`가 있고 `TEST FAIL`, `FATAL`, `ERROR:`가 없을 때 PASS.
- `--relax` : TB에는 `` `timescale``이 있고 RTL에는 없어서 기본 설정의 xelab은 elaboration을 거부한다(XSIM 43-4099). 2026-09 Vivado 프로젝트가 생성한 xelab 명령(`build/fourier_sim/.../elaborate.sh`)도 `--relax`를 써서 이 검사를 경고로 처리했다. `--relax` 없이 처음 실행했을 때는 9개 모두 elaboration에서 멈췄다.

Verilog 참조 ↔ VHDL : `python3 tools/run_vhdl_validation.py`. Verilog 참조를 `reference/verilog_2026-09/rtl/`에서 읽도록 경로만 고친 판이다.

## 파일

- `verilog/tb_*.log` : Verilog 참조 단독 시험 로그
- `verilog/verilog_regression.json` : PASS 줄 비교와 소스·`.mem` SHA-256
- `equivalence/*_console.log`, `equivalence/validation.json` : 13개 회귀 로그와 소스 SHA-256

## 커밋 뒤 보존 검사

이동 커밋 `c095ceb` 뒤에 `python3 tools/check_vhdl_preservation.py`를 실행했다. 이 검사는 HEAD와 비교하므로 이동을 커밋한 뒤에만 의미가 있다.

- 결과 : PASS. 원본 138개 파일, 과거 증거 해시 42개, 수집 해시 12개가 바뀌지 않았다. golden.c 동등성은 10,651개 프레임(프레임당 139값) PASS.
- 파일 : `preservation/preservation_console.txt`, `preservation/vhdl_preservation.json`, `preservation/golden_equivalence.json`

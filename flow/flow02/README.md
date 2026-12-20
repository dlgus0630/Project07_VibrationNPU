# v2 0-2 흐름 시험 실행기

상태 : 준비 (2026-12-14). 작업자 RTL(`rtl/core/mac_pipe.sv`, `rtl/common/sync_2ff.sv`·`async_fifo.sv`)이 아직 없어 **실제 결과는 없다**. 저장소 밖 사본에 확인용 구현을 넣어 실행기가 끝까지 도는지, 판정이 맞게 갈리는지만 확인했다(5절). 확인용 구현의 측정값(WNS, 사용량, DSP 수, 전력)은 적지 않는다. 0-2 설계 문서 6절의 예측 기록은 측정 전에 작업자가 적기 때문이다.

0-2 흐름 시험(`docs/0-2_flow_test_design.md` 1절, 5절)의 린트, TB, 형식 검증, FPGA 흐름, 넷리스트 시뮬레이션을 명령 하나로 돌리고 작업마다 PASS·FAIL·ERROR를 정한다. 작업마다 명령과 기준은 이미 있는 README(`tb/`, `formal/*/`, `flow/fpga/`)의 것을 그대로 옮겼다.

## 1. 부르는 법

저장소 루트에서 부른다. 도구는 PATH에 없어도 된다(전체 경로로 부른다).

```
python3 flow/flow02/run_flow02.py                                  # 모든 작업 (29개)
python3 flow/flow02/run_flow02.py --module mac_pipe                # mac_pipe 작업만
python3 flow/flow02/run_flow02.py --only formal                    # 형식 검증만
python3 flow/flow02/run_flow02.py --module async_fifo --only fpga  # async_fifo FPGA 흐름만
```

| 선택 | 값 | 없으면 |
|---|---|---|
| `--module` | `mac_pipe`, `async_fifo` | 두 모듈 모두 |
| `--only` | `lint`, `tb`, `formal`, `fpga`, `gls` | 모든 단계 |

- 도구 : OSS CAD Suite `~/tools/oss-cad-suite-20261211/oss-cad-suite/bin`의 verilator·sby, Vivado 2024.2 `/tools/Xilinx/Vivado/2024.2/bin`의 vivado·xvlog·xelab·xsim(`flow/common/sim_runner.py`의 `VIVADO_BIN`). 고른 단계의 도구가 없으면 돌리지 않고 종료 코드 2로 끝난다.
- 순서 : lint → tb → formal → fpga → gls. formal은 mac prove, mac cover, fifo cover, fifo prove(가장 오래 걸림) 순서다.
- gls는 **같은 실행**의 fpga 작업이 만든 넷리스트를 쓴다. `--only gls`만 돌리면 gls 작업은 모두 ERROR(`netlist missing`)다. 넷리스트 시뮬레이션까지 보려면 `--only` 없이 돌린다.
- 작업에 필요한 소스가 없으면 그 작업만 ERROR(`source missing: <경로>`)이고 나머지 작업은 그대로 돈다. 작업자 RTL이 한 모듈만 있을 때는 `--module`로 고른다.

## 2. 작업

29개. 작업 이름이 실행 폴더 아래 작업 폴더 이름이다.

| 작업 | 하는 일 | 기준 | 근거 문서 |
|---|---|---|---|
| `lint_mac_pipe_ms1` ~ `_ms3` | Verilator `--lint-only -Wall -GMUL_STAGES=n --top-module mac_pipe` | 종료 코드 0, `%Warning`·`%Error` 줄 0 | 0-2 설계 문서 5절 (린트) |
| `lint_async_fifo` | 같은 린트, `sync_2ff.sv async_fifo.sv` | 같음 | 같음 |
| `lint_formal_mac_pipe` | 같은 린트에 `-DFORMAL`, 설계 + 검사 모듈 + bind | 같음 | `formal/mac_pipe/README.md` 4절 |
| `lint_formal_async_fifo` | 같음 (async_fifo) | 같음 | `formal/async_fifo/README.md` 4.2절 |
| `tb_xsim_mac_pipe_ms1` ~ `_ms3` | xvlog → xelab `-generic_top "MUL_STAGES=n"` → xsim | `TEST PASS tb_mac_pipe` 한 줄, 그 뒤 `$finish` 또는 `$stop` 줄 (`sim_runner.judge_simulation`, 0-1 매트릭스와 같은 판정). PASS 줄에 `MUL_STAGES n ` | `tb/README.md` |
| `tb_xsim_async_fifo_10_13`, `_13_10` | 같음, `WR_PERIOD`·`RD_PERIOD` 10/13 ns, 13/10 ns | `TEST PASS tb_async_fifo`. PASS 줄에 `WR_PERIOD wr ns RD_PERIOD rd ns` | 같음 |
| `tb_vl_mac_pipe_ms1` ~ `_ms3` | Verilator `--binary --timing --assert -GMUL_STAGES=n` 빌드 뒤 실행 | 종료 코드 0, `TEST PASS` 한 줄, `%Error` 없음 (0-1 매트릭스 vl_sim 열과 같은 규칙). PASS 줄에 `MUL_STAGES n ` | 같음 |
| `tb_vl_async_fifo_10_13`, `_13_10` | 같음, 두 클럭 비율 | 같음. PASS 줄에 `WR_PERIOD wr ns RD_PERIOD rd ns` | 같음 |
| `formal_mac_pipe_prove` | `sby -f --prefix … mac_pipe_prove.sby` (작업 m1 m2 m3를 한 번에) | 세 작업 모두 `DONE (PASS` | `formal/mac_pipe/README.md` 3절 |
| `formal_mac_pipe_cover` | 같음, `mac_pipe_cover.sby` | 같음 | 같음 |
| `formal_async_fifo_cover` | `sby -f -d … async_fifo_cover.sby` | `DONE (PASS` | `formal/async_fifo/README.md` 3절 |
| `formal_async_fifo_prove` | 같음, `async_fifo_prove.sby` | 같음 | 같음 |
| `fpga_mac_pipe_ms1` ~ `_ms3` | `run_fpga.tcl`, generic `MUL_STAGES=n`, `mac_pipe.xdc` | 종료 코드 0, `ERROR:`·`CRITICAL WARNING:` 줄 0, `RESULT WNS_ns <수>` 줄 있음, 합성 로그에 `Parameter MUL_STAGES bound to: n` 줄 | `flow/fpga/README.md` 3절 |
| `fpga_async_fifo` | `run_fpga.tcl`, generic 없음, `async_fifo.xdc` (`sync_2ff.xdc`는 스크립트가 읽음) | 위 공통 기준 + 아래 CDC 기준 여덟 가지 | 같음 |
| `gls_mac_pipe_ms1` ~ `_ms3` | `fpga_mac_pipe_ms<n>`의 `mac_pipe_funcsim.v` + glbl + TB, xelab `--relax`, 넷리스트와 같은 MUL_STAGES | `TEST PASS tb_mac_pipe`. PASS 줄에 `MUL_STAGES n ` | `flow/fpga/README.md` 4절 |
| `gls_async_fifo_10_13`, `_13_10` | `fpga_async_fifo`의 넷리스트 + TB, 두 클럭 비율 | `TEST PASS tb_async_fifo`. PASS 줄에 `WR_PERIOD wr ns RD_PERIOD rd ns` | 같음 |

`fpga_async_fifo`의 CDC 기준 (FPGA README 3절, 0-2 설계 문서 1절 "CDC 구조") :

1. `route_cdc_summary.rpt` : `wr_clk → rd_clk`, `rd_clk → wr_clk` 두 행이 있고, 행마다 Endpoints = Safe, Unsafe·Unknown·No ASYNC_REG 0
2. `route_cdc.rpt` : 규칙 표에 CDC-3, CDC-6 말고 다른 ID가 없다. 규칙 줄(줄 머리 `CDC-<번호>`)을 하나도 읽지 못하면 ERROR다(두 클럭 사이 끝점이 있는 설계라 규칙 줄이 반드시 있다. 보고서 형식이 바뀌어 못 읽으면 이 검사가 아무것도 보지 않고 통과했다)
3. `route_bus_skew.rpt` : "Bus Skew Report Summary" 표의 행이 2개이고 Slack 둘 다 유한한 수이며 0 이상(`nan`·`inf`는 문제로 적는다. `float()`가 읽고 `nan < 0`은 거짓이라 전에는 통과했다)
4. `route_methodology.rpt` : TIMING-9, TIMING-10이 없다
5. 콘솔 : `RESULT ASYNC_REG_cells 16` (2단 × (ADDR_W 3 + 1)비트 × 2방향)
6. 콘솔 : `RESULT gray_cells wr 4 rd 4` (`set_bus_skew -from`이 잡는 `wr_ptr_gray_reg*`·`rd_ptr_gray_reg*` 셀 수, 방향마다 ADDR_W + 1)
7. `route_bus_skew.rpt` : "Bus Skew Report Per Constraint"의 두 제약 모두 `Endpoints: 4`
8. `route_cdc.rpt` : 방향마다 CDC-6 행이 `<쪽>_ptr_gray_reg`의 4비트를 모두 덮고, 행마다 보내는 핀과 받는 핀의 비트 범위가 같다(비트 i → 비트 i). 받는 셀 이름은 작업자가 정하므로 보지 않는다

- 6 ~ 8은 2026-12-20에 더했다. 그레이 포인터 비트 하나를 다른 레지스터가 보내면(Vivado가 그레이 맨 위 비트를 같은 값의 이진 맨 위 비트와 합친 경우, 같은 값의 복사 레지스터를 둔 경우) 그 비트가 CDC-3 행으로 빠지고 `set_bus_skew`가 3비트만 묶는데, 1 ~ 5는 모두 통과했다(Safe 4/4, 규칙 CDC-3·CDC-6). 그래서 `run_fpga.tcl`은 async_fifo 합성에 `-keep_equivalent_registers`를 붙인다(FPGA README 3절).

FPGA 작업은 기준과 따로 측정값을 기록한다 : WNS(콘솔 `RESULT WNS_ns`), `route_utilization.rpt`의 Slice LUTs·Slice Registers·LUT as Memory·DSPs, `route_power.rpt`의 Total On-Chip Power. WNS가 음수여도 FAIL로 하지 않는다(FPGA README 3절에서 WNS는 적는 값이다).

작업 상태 :

| 상태 | 뜻 |
|---|---|
| PASS | 기준을 채움 |
| FAIL | 끝까지 돌았지만 기준을 못 채움 : 린트 경고, TB가 틀린 값을 찾음(`TEST FAIL`, `$error`), 증명 반례, 닿지 않은 cover, `CRITICAL WARNING`, CDC 기준 불합격 |
| ERROR | 도구가 거부했거나 끝까지 돌지 못함 : 문법 오류, 시간 초과, 비정상 종료, `TEST PASS` 줄 없음, 소스 없음, 넷리스트 없음. PASS 줄이나 합성 로그에 요청한 parameter 값이 없음. CDC 규칙 표를 한 줄도 읽지 못함. 실행 중에 입력 파일이 바뀜 |

- `formal_mac_pipe_*`는 세 작업 중 하나라도 FAIL이면 FAIL, 그렇지 않고 하나라도 PASS가 아니면 ERROR다.
- Verilator 빌드에는 `--assert`를 붙인다. 5.055는 assert를 기본으로 켜지만, 판이 바뀌어 기본값이 달라지면 TB의 `assert … else`가 소리 없이 꺼질 수 있다.
- 두 TB는 범위 밖 parameter(`MUL_STAGES`가 1 ~ 3 밖, 두 주기가 서로 3배 이상)이면 시작할 때 `$fatal`로 멈춘다. `TEST PASS` 줄이 없으므로 PASS가 되지 않는다(xsim은 `Fatal:` 줄, Verilator는 `%Fatal: … Assertion failed` 줄로 FAIL). `MUL_STAGES` 0은 확인용 구현에서 DUT의 배열 크기가 0이 되어 xelab·Verilator가 먼저 ERROR로 멈췄다.
- sby 작업은 `DONE (PASS` 줄이 있어도 sby가 시간 초과로 끝나거나 종료 코드가 0이 아니면(신호로 끝남 포함) ERROR다. `DONE (` 줄을 읽지 못해도 ERROR다. 반례를 찾은 `DONE (FAIL`은 그대로 FAIL이다.
- cover가 닿지 못하면 사유에 sby 요약의 "unreached cover statements:" 다음 줄들(cover 이름과 위치)을 붙인다.
- 린트에서 `-Wall` 경고가 있으면 Verilator가 `%Error: Exiting due to N warning(s)`를 덧붙인다. 이 줄은 경고로 보고 FAIL로 한다. 다른 `%Error` 줄은 ERROR다. Verilator가 신호로 끝나면(종료 코드 음수) 경고가 있어도 ERROR다.
- 사유 글에는 어긋난 것(보고서 이름, 줄, 값, 실패한 assertion)을 적는다.
- TB 작업은 PASS 줄에 요청한 parameter 값(`MUL_STAGES n `, `WR_PERIOD wr ns RD_PERIOD rd ns`)이 있어야 PASS다. 없으면 ERROR(`PASS line does not show the requested parameter`)다. 이름을 틀리게 넘기면 xelab·Verilator가 그 값을 버리고 기본값(MUL_STAGES 1, 10/13)으로 돌아, 다른 조합의 PASS가 요청한 조합의 PASS로 적히기 때문이다. 넷리스트 시뮬레이션도 TB 자신의 parameter는 받으므로 같은 판정을 쓴다.
- `fpga_mac_pipe_*`는 Vivado 합성 로그(`vivado.log`)에서 `Parameter MUL_STAGES bound to: <값>` 줄을 읽는다. Vivado 2024.2는 `int unsigned` 값을 `32'b00000000000000000000000000000010`처럼 2진으로 찍는다. 줄이 없거나 값이 다르면 ERROR다. 이름을 틀리게 넘기면 이 줄 대신 `WARNING: [Synth 8-3301] Unused top level parameter/generic <이름>`만 나오고 기본값으로 합성된다(2026-12-20 확인).

## 3. 걸리는 시간

확인용 구현으로 잰 대략값이다(5절의 전체 실행 두 번, 12코어 PC).

| 단계 | 작업 수 | 시간 |
|---|---|---|
| lint | 6 | 작업마다 1초 안 |
| tb | 10 | 작업마다 8 ~ 13초 (Verilator는 C++ 빌드 포함), 모두 약 2분 |
| formal | 4 | mac_pipe prove 약 4분(m1 m2 m3를 나란히), 두 cover 1초 안, async_fifo prove 15 ~ 19분 |
| fpga | 4 | 작업마다 1.5 ~ 2분, 모두 6 ~ 8분 |
| gls | 5 | 작업마다 12 ~ 20초, 모두 약 1.5분 |
| 전체 | 29 | 29 ~ 34분 |

도구 한 번의 벽시계 제한(초)은 실행기 머리의 상수다. 넘으면 프로세스 묶음을 끝내고 그 작업은 ERROR다.

| 상수 | 값 | 대상 |
|---|---|---|
| `TOOL_S` | 60 | xvlog, xelab, xsim, Verilator가 만든 실행 파일 |
| `LINT_S` | 120 | `verilator --lint-only` |
| `VERILATOR_BUILD_S` | 300 | `verilator --binary` |
| `SBY_MAC_S` | 900 | mac_pipe prove·cover 한 번 (m1 m2 m3 함께) |
| `SBY_FIFO_COVER_S` | 600 | async_fifo cover |
| `SBY_FIFO_PROVE_S` | 3600 | async_fifo prove |
| `VIVADO_FLOW_S` | 1800 | `run_fpga.tcl` 한 번 |

## 4. 출력 파일과 종료 코드

실행마다 새 폴더 `build/flow02/run_<임의>/`(Git 제외)를 만든다.

| 파일 | 내용 |
|---|---|
| `results.json` | `git` : HEAD와 `rtl`·`tb`·`flow`·`formal`·`constraints` 아래 커밋되지 않은 변경(`git status --porcelain` 줄). Git 저장소가 아니면 `error`만. `sources` : 시작할 때 잰 입력 파일마다 sha256, 없으면 null. `sources_changed` : 끝날 때 다시 재서 달라진 파일(없으면 빈 목록). `jobs` : 작업마다 status, reason, warnings, logs, wall_s, FPGA 작업은 measurements |
| `summary.md` | 실행 중에 바뀐 입력 파일, 작업 표(작업, 상태, 걸린 초, 사유), FPGA 측정 기록 표, 로그 위치, ASIC 한 줄 |
| `<작업>/` | 작업의 로그. FPGA 보고서와 넷리스트는 `fpga_*/out/`, sby 작업 폴더는 `formal_*/` 아래 |

- warnings는 작업 로그의 경고 줄 수다(`WARNING:`, `CRITICAL WARNING:`, `%Warning`, Yosys `Warning:`). 기준이 아니라 기록이다.
- 입력 파일(`SOURCES` 목록 : RTL, TB, 검사 모듈, `.sby`, `run_fpga.tcl`, XDC)의 해시를 시작할 때와 끝날 때 잰다. 다르면 어느 작업이 어느 판을 읽었는지 알 수 없으므로 모든 작업을 ERROR로 바꾸고, 사유 앞에 `sources changed during the run (<파일>); was <원래 상태> : `를 붙인다.
- 판정 자체 시험 : `python3 flow/flow02/selftest_run_flow02.py` (저장소 루트에서, 도구 없이). CDC 규칙 표를 못 읽는 보고서, 버스 스큐 Slack `nan`·`inf`·음수·숫자 아님, 실행 중에 바뀐 입력 파일, 그레이 비트가 합쳐지거나 다른 레지스터에서 나가는 보고서(기준 6 ~ 8)를 가짜 입력으로 확인한다. 사례마다 준비 → 실행 → 기대값 비교로 풀어 썼다. 판정 함수나 보고서 읽는 방식을 고치면 다시 돌린다(모두 맞으면 종료 코드 0).
- 콘솔에는 작업이 끝날 때마다 한 줄(작업 이름, 상태, 걸린 초, 사유 앞부분)이 나온다.

| 종료 코드 | 뜻 |
|---|---|
| 0 | 고른 작업이 모두 PASS |
| 1 | 하나라도 PASS가 아님 |
| 2 | 고른 단계의 도구 실행 파일이 없음 (돌리지 않음) |

## 5. 확인 (2026-12-14, 저장소 밖)

저장소 밖 사본(이 실행기, `tools/sim_runner.py`, `v2/tb/`, `v2/flow/`)에 형식 검증 확인에 쓴 확인용 구현(`formal/*/README.md` 4절)을 넣어 돌렸다. 결과는 실행기가 끝까지 돌고 판정이 맞게 갈리는지만 말한다.

| 실행 | 기대 | 결과 |
|---|---|---|
| 전체 (29개 작업), 두 번 | 모두 PASS, 종료 코드 0 | 두 번 모두 29개 PASS, 종료 코드 0. FPGA 네 작업 모두 측정값 여섯 가지가 읽힘. 사본은 Git 저장소가 아니라 `results.json`의 `git`은 `error`로 남고 실행은 이어짐 |
| mac_pipe 결함 사본(곱을 26비트로 늘릴 때 0으로 채움), `--module mac_pipe --only tb` | FAIL | xsim 3작업, Verilator 3작업 모두 FAIL (TC3) |
| 같은 사본, `--module mac_pipe --only formal` | prove FAIL | prove FAIL (m1 m2 m3 모두, 사유에 `failed assertion … mac_pipe_checker.sv:152`). cover PASS |
| async_fifo 동기화 1단 사본(`sync_2ff.sv`), `--module async_fifo --only fpga` | FAIL, 사유에 CDC 행 | FAIL. 사유 : CDC 두 방향 행 Safe 0 · Unknown 4, 규칙 CDC-1 · CDC-4, TIMING-9, `ASYNC_REG_cells` 16이 아님 |
| `mac_pipe.sv`를 치운 사본, `--module mac_pipe --only lint` | ERROR `source missing`, 종료 코드 1 | 네 작업(린트 3 + FORMAL 린트) ERROR `source missing: v2/rtl/core/mac_pipe.sv`, 종료 코드 1 |
| `--only gls` | ERROR `netlist missing` | 다섯 작업 ERROR `netlist missing` |
| 쓰지 않는 신호 `logic spare_probe;`를 더한 `mac_pipe.sv`, `--module mac_pipe --only lint` | FAIL (`%Warning`) | 네 작업 FAIL (`%Warning-UNUSEDSIGNAL`) |

- 처음에는 쓰지 않는 신호를 `unused_probe`로 넣었는데 린트가 PASS였다. Verilator는 이름이 `*unused*`에 맞는 신호에 UNUSED 경고를 내지 않는다(`--unused-regexp` 기본값). 이름을 `spare_probe`로 바꿔 FAIL을 확인했다. 작업자 RTL에서 `unused`가 들어간 이름은 린트가 보지 않는다.
- 위 표의 확인 중에는 실행기의 판정을 고치지 않았다. 확인용 구현도 고치지 않았다.
- 같은 날 교차 검토 뒤 판정 네 가지를 고쳤다(2절) : sby가 PASS여도 시간 초과이거나 종료 코드가 0이 아니면 ERROR, 잘린 `DONE (` 줄은 ERROR, 도달하지 못한 cover 이름을 사유에 적음, 신호로 끝난 Verilator 린트는 ERROR. 고친 실행기로 같은 사본에서 `--only formal`을 다시 돌려 네 작업 모두 PASS, 종료 코드 0이었다. 새 판정 경로는 직접 만든 sby 상태 파일·로그와 린트 결과로 10가지 경우를 넣어 기대대로 갈리는 것을 확인했다.

## 6. 남은 일

- 작업자 RTL이 생기면 0-2 설계 문서 6절 예측을 먼저 커밋한 뒤 전체를 돌려 결과를 각 README에 적는다.
- ASIC 작업 추가 : mac_pipe·async_fifo의 ASIC 설정과 실행기는 `flow/asic/README.md` 7절에 있다(2026-12-14). 이 실행기에 그 네 실행과 ASIC 넷리스트 시뮬레이션 작업을 더하는 일이 남았다. 그때까지 `summary.md`에는 ASIC 실행기를 따로 돌린다는 한 줄만 적는다.
- Fmax 스윕 : 클럭 주기를 바꿔 실제로 통과하는 값을 찾는 작업이 아직 없다(FPGA README 6절). 주기는 XDC 값만 바꾸면 된다.

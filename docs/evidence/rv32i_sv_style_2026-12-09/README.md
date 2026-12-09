# SystemVerilog 작성 형식 정리 (feature/rv32i-soc, 2026-12-09)

승인한 대표 RTL(`fourier/rtl/motor/encoder_speed_hybrid.sv`)과 대표 TB(`fourier/tb/unit/tb_encoder_speed_hybrid.sv`)의 작성 형식을 `rv32i_soc`의 SystemVerilog 44개에 적용했다. 기능, 구조, 포트 이름·순서·폭, 선언 순서, FSM, 리셋·타이밍, 자극, 기대값, 판정 문구는 바꾸지 않았다. 모두 Vivado/XSim 2024.2로 실행했고 구현과 보드 측정은 하지 않았다.

## 커밋

| 커밋 | 내용 | 파일 |
|---|---|---:|
| `d28488e` | RV32I SoC 작성 형식 정리 전 기준선 등록 | 82 |
| `4a4b856` | RV32I 작성 형식 정리 (RTL 21, TB·검증 23) | 44 |

## 대상

| 영역 | 파일 |
|---|---|
| `rtl/cpu` | rv32_alu, rv32_decoder, rv32_immediate, rv32_lsu, rv32_pkg, rv32_reference_core, rv32_regfile |
| `rtl/machine` | rv32_divider, rv32_machine_csrs, rv32_machine_timer, rv32_muldiv, rv32_multiplier, rv32im_pipeline_core |
| `rtl/memory`, `rtl/pipeline` | rv32_sync_bram, rv32_execute, rv32_fetch, rv32_forwarding, rv32_pipeline_core |
| `verification/unit` | tb_alu, tb_decoder, tb_execute, tb_fetch, tb_forwarding, tb_immediate, tb_lsu, tb_machine_csrs, tb_machine_timer, tb_muldiv, tb_regfile, tb_sync_bram |
| `verification/isa`, `pipeline`, `uvm` | tb_reference_core, tb_pipeline, bram_uvm_test_pkg, native_mem_agent_pkg, native_mem_if, tb_native_mem |
| `experiments/alt_direct_fwd` | rtl/rv32_forwarding_df, rtl/rv32_pipeline_core, verification/df_checker, load_use_probe, tb_forwarding_df |
| `experiments/ppa` | rtl/ppa_sys_top, tb/ppa_wait_gate, tb/tb_ppa_perf |

`rv32i_soc` 밖의 SystemVerilog(`fourier/` 등)는 main 작업(`9acde79`, `6b46f64`, `16e39ce`)의 범위다.

## 토큰 비교 (`token_compare.txt`, `ifdef_compare.txt`)

`d28488e`의 파일과 지금 파일을 주석과 공백을 뺀 토큰으로 비교했다. `.*` 연결은 같은 이름의 명시 연결로 펼쳐 비교했다.

| 판정 | 개수 | 뜻 |
|---|---:|---|
| SAME | 2 | 토큰이 모두 같다. |
| SAME+DECL | 7 | 한 줄에 여러 개 쓴 선언을 나눈 것만 다르다. |
| SAME+DECL+BLOCK | 34 | 위에 더해, 더한 `begin`/`end`만 다르고 더한 블록마다 문장이 하나다. |
| DIFF | 1 | `tb_ppa_perf.sv` : `` `ifdef PPA_CORE_M2``로 고르는 모듈 이름만 갈라 두고 포트 목록 하나를 같이 쓰도록 묶었다. `PPA_CORE_M2` 정의·미정의 두 경우로 펼치면 SAME+DECL+BLOCK이다. `ppa_sys_top.sv`도 두 경우 모두 SAME+DECL이다. |

모든 인스턴스(67개, `` `ifdef`` 두 경우 포함)가 모듈 포트를 빠짐없이 연결한다.

## 회귀

| 실행 | 결과 | 비교 |
|---|---|---|
| M1 `scripts/verify.py run` (`m1_pass.json`) | PASS, 단위 시험 6개, 구조 프로그램 17개 | 콘솔이 기준선 실행과 같다 (실행 폴더 이름만 다름). |
| M2 `scripts/verify_m2.py run` (`m2_pass.json`) | PASS, ISA·프로필 67회 (trace 1558건), UVM BRAM scoreboard 응답 51건 | 콘솔과 `pipeline.log`가 같다. |
| M3 단위 시험 (tb_machine_csrs, tb_machine_timer, tb_muldiv, rv32im_pipeline_core 정교화) | PASS, 경고 0 | 같다. |
| `experiments/alt_direct_fwd/run_regression.py run` (`adf_functional_result_after.json`) | FAIL | 기준선과 같은 FAIL이다. 11835 ns에 df_checker "Forwarded rs2 differs from the load response", trace도 같다. 입력 해시, 날짜, df_checker 줄 번호(43 → 86)만 다르다. |
| `experiments/ppa/scripts/perf.py run`, `waves` | PASS | `perf.csv`(150행)와 나머지 결과 파일이 같다. VCD 6개는 생성 날짜 줄만 다르다. |

두 게이트 표시 파일은 지금 소스로 `check`를 통과한다. ADF와 PPA는 저장소의 결과 파일(`FUNCTIONAL_RESULT.json`, VCD)을 바꾸지 않으려고 실행 뒤 커밋된 내용으로 되돌렸고, 이번 ADF 결과는 이 폴더에 사본으로 둔다.

## 합성 비교 (`synth_compare.txt`)

xc7a35tcpg236-1, out-of-context, 기본 parameter. 5개 top의 netlist(`write_verilog -mode funcsim`)를 머리 주석을 빼고 비교했다.

| top | netlist | 사용률 보고서 | 경고 |
|---|---|---|---|
| rv32_reference_core | 같다 | 날짜·경로 줄만 다르다 | 15 → 15 |
| rv32_pipeline_core (M2) | 같다 | 같은 기준 | 19 → 19 |
| rv32_pipeline_core (alt_direct_fwd) | 같다 | 같은 기준 | 19 → 19 |
| rv32im_pipeline_core | 같다 | 같은 기준 | 23 → 23 |
| rv32_sync_bram | 같다 | 같은 기준 | 1 → 1 |

경고는 개수와 문구가 같고 파일 줄 번호만 다르다.

## 오류 주입 (`fault_injection.txt`)

RTL에 오류를 하나씩 넣고, 정리 전 TB(`d28488e`의 TB·검증 23개)와 정리 뒤 TB로 같은 시험을 돌렸다. 두 사본의 RTL은 같다. 모두 저장소 밖 사본에서 돌렸다.

| 오류 | 바꾼 곳 | M1 | M2 | PPA |
|---|---|---|---|---|
| E1 | `rv32_alu` SUB를 더하기로 | 검출 (tb_alu) | 검출 | 검출 |
| E2 | `rv32_alu` SRA를 논리 시프트로 | 검출 (tb_alu) | 검출 | 검출 |
| E3 | `rv32_immediate` S형 부호 확장 제거 | 검출 (tb_immediate) | 검출 | 검출 |
| E4 | `rv32_regfile` x0 쓰기 허용 | 통과 | 통과 | 통과 |
| E5 | `rv32_lsu` LB 부호 확장 제거 | 검출 (tb_lsu) | 검출 | 검출 |
| E6 | `rv32_forwarding` rs2 load-use 정지 제거 | 통과 (참조 코어는 쓰지 않음) | 검출 | 검출 |
| E7 | `rv32_execute` BGE를 부호 없는 비교로 | 통과 (참조 코어는 쓰지 않음) | 검출 | 검출 |
| E8 | `rv32_sync_bram` 바이트 쓰기 허가를 lane 0만 봄 | 검출 (tb_sync_bram) | 검출 | 검출 |
| E9 | `rv32_machine_timer` `>=`를 `>`로 | 통과 | 통과 | 통과 |

E9는 M3 단위 시험 `tb_machine_timer`가 "IRQ missing at equality"로 잡았다. 정리 전·후 TB의 결과 줄은 모든 칸에서 같다.

E4는 CPU 안에서 도달할 수 없는 결함이다. 네 코어 모두 regfile의 쓰기 허가 식에 `rd != 0`이 이미 들어 있어,
결함이 다르게 동작할 입력 조건(쓰기 허가 1, rd = 0)이 생기지 않는다. M1·M2·PPA에서 이 조건을 센 값도 0이다.
regfile 단독으로는 범위 밖 쓰기 규칙과 합성 netlist 동일에만 근거하므로 등가 결함 후보로 둔다.
근거는 `x0_write_fault.md`에 있다.

## 알려진 사항 (이번 작업에서 고치지 않음)

- `alt_direct_fwd` 실험의 FAIL은 정리 전부터 있던 결과다 (DF 변형의 load 직접 forwarding 불일치).
- `rv32i_soc` 밖 파일(main과 같은 `fourier/`)은 이 브랜치에서 따로 고치지 않았다.

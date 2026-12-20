# 0-1 SV 도구 호환 매트릭스 최종 실행 증거 (2026-12-13)

상태 : 0-1 결과의 증거 사본이다. R01 ~ R14(사례 17개)는 2026-12-13에 승인되었고, R15·R16은 그 뒤 0-2 준비로, R17 ~ R22는 `v2/flow/sv_matrix/README.md` 9절의 추가 행으로 더한 행이다.

## 1. 무엇인가

`v2/flow/sv_matrix/run_sv_matrix.py`를 인수 없이 한 번 돌린 최종 전체 실행(25개 사례, 8개 열)의 결과다. 행별 판정과 규칙은 `v2/docs/sv_subset.md`, 시험 방법과 결정은 `v2/flow/sv_matrix/README.md`에 있다.

| 파일 | 내용 |
|---|---|
| `summary.md` | 실행기가 쓴 요약 : 칸 표, 칸별 사유와 로그 이름, 음성 사례 결과 |
| `results.json` | 실행기가 쓴 칸별 결과 전체 (상태, 사유, 경고 수, 로그 이름) |

## 2. 만든 방법

- 명령 : 저장소 루트에서 `python3 -B v2/flow/sv_matrix/run_sv_matrix.py`. 종료 코드 0.
- 원본 실행 폴더 : `build/sv_matrix/run_yukzwnpc` (Git 제외 폴더라 저장소에는 없다).
- R17 ~ R22를 넣기 전의 19개 사례는 칸 상태, 경고 수, 사유, 음성 사례 결과가 그 직전 전체 실행 `run__zv1tjk7`(이 사본의 지난 원본)과 같았다.
- 사본을 만들 때 바꾼 것은 절대 경로뿐이다 : 저장소 경로를 `<저장소>`, OSS CAD Suite 설치 경로를 `<OSS CAD Suite>`, sv2v 설치 경로를 `<sv2v>`로 바꿨다. 그 밖의 내용은 원본과 같다.

## 3. 도구 버전

Vivado 2024.2, Verilator 5.055, Yosys 0.71+234, slang 플러그인 12.1.0+42710c788, sv2v 0.0.13, SymbiYosys v0.71-7 (풀이기 yices). 도구는 저장소 밖에 설치했다.

## 4. 칸 표 (summary.md에서 옮김)

칸은 실행기의 상태다. ○·△·× 판정은 사람이 로그를 읽고 정했으며 `v2/docs/sv_subset.md` 2절에 있다.

| 사례 | xsim | viv_syn | vl_lint | vl_sim | ys_sv | ys_slang | sv2v_ys | sby |
|---|---|---|---|---|---|---|---|---|
| r01_counter | PASS | PASS | PASS | PASS | PASS | PASS | PASS | NA |
| r02_pkg_reg | PASS | PASS | PASS | PASS | ERROR | PASS | PASS | NA |
| r03_enum_fsm | PASS | PASS | PASS | PASS | ERROR | PASS | PASS | NA |
| r04a_struct_top | PASS | PASS | PASS | PASS | ERROR | PASS | PASS | NA |
| r04_struct_port (R04b) | PASS | ERROR | PASS | PASS | ERROR | PASS | PASS | NA |
| r05a_packed_top | PASS | PASS | PASS | PASS | PASS | PASS | PASS | NA |
| r05_packed_bytes (R05b) | PASS | ERROR | PASS | PASS | PASS | PASS | PASS | NA |
| r06_delay_line | PASS | PASS | PASS | PASS | PASS | PASS | PASS | NA |
| r07_sat_add | PASS | PASS | PASS | PASS | ERROR | PASS | PASS | NA |
| r08_iface_top | PASS | PASS | PASS | PASS | ERROR | PASS | PASS | NA |
| r09_unique_case | PASS | FAIL | PASS | ERROR | FAIL | PASS | FAIL | NA |
| r10_fill | PASS | PASS | PASS | PASS | PASS | PASS | PASS | NA |
| r14a_unpacked_top | PASS | PASS | PASS | PASS | ERROR | PASS | PASS | NA |
| r14_unpacked_sum (R14b) | PASS | ERROR | PASS | PASS | ERROR | ERROR | ERROR | NA |
| r11_counter_formal | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS |
| r12_delay2 | PASS | PASS | PASS | PASS | PASS | PASS | PASS | ERROR |
| r13_bind | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS |
| r15_signed_mac | PASS | PASS | PASS | PASS | PASS | PASS | PASS | NA |
| r16_mem_array | PASS | PASS | PASS | PASS | PASS | PASS | PASS | NA |
| r17_signed_types | PASS | PASS | PASS | PASS | ERROR | PASS | PASS | NA |
| r18_expr_rules | PASS | PASS | PASS | PASS | PASS | PASS | PASS | NA |
| r19_shift_reduce | PASS | PASS | PASS | PASS | PASS | PASS | PASS | NA |
| r20_indexed_part_select | PASS | PASS | PASS | PASS | PASS | PASS | PASS | NA |
| r21_sync_read_mem | PASS | PASS | PASS | PASS | PASS | PASS | PASS | NA |
| r22_procedural_for | PASS | PASS | PASS | PASS | ERROR | PASS | PASS | NA |

R11 ~ R13(r11_counter_formal, r12_delay2, r13_bind)의 검사 구문은 `` `ifdef FORMAL`` 안에 있어 sby 밖 열에서는 컴파일되지 않았다. 그 열들의 PASS는 같은 파일의 회로 부분만 돌린 결과다(r13_bind는 R01의 설계와 TB를 다시 돌렸다). 그래서 `docs/sv_subset.md` 2절에는 그 칸을 해당 없음(—)으로 적는다. 판정은 sby 결과로 한다.

음성 사례 `r01_negative`(선언하지 않은 net 두 곳)는 PASS로, 두 곳 모두 vl_lint의 `IMPLICIT` 경고로 잡혔다.

## 5. 이 사본에 없는 것

- 도구 로그 원본(vivado.log, 넷리스트, sby 작업 폴더 등)은 원본 실행 폴더에만 있다. 같은 결과를 다시 얻으려면 같은 도구 버전으로 2절의 명령을 다시 돌린다.
- 저장소 밖에서 한 확인(거짓 PASS 대조 시험, 변환 모듈을 끼운 넷리스트 시뮬레이션, FORMAL을 정의한 린트·시뮬레이션)은 실행기 결과가 아니다. 그 결과는 `v2/docs/sv_subset.md`의 행 메모에 적었다.

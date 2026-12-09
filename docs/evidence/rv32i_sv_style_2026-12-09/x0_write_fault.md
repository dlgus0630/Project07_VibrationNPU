# 오류 주입 E4 (x0 쓰기 허용) 근거

`fault_injection.txt`의 E4는 M1, M2, PPA를 모두 통과해 검출되지 않았다.
이 결함이 동작을 바꿀 수 있는지 regfile 단독과 CPU 안으로 나눠 조사했다. 도구는 Vivado/XSim 2024.2이고,
결함판과 계수기판은 저장소 밖 사본에서만 만들었다.

## 결함이 바꾸는 것

| 항목 | 내용 |
|---|---|
| 결함 | `rtl/cpu/rv32_regfile.sv` 50행 `else if (write_enable && rd != 0) begin` → `else if (write_enable) begin` |
| 원본과 달라질 수 있는 입력 조건 | `reset = 0`, `write_enable = 1`, `rd = 0`이 같은 클럭에 올 때뿐이다 |
| 그때 결함판의 동작 | `registers[0] <= write_data`. 배열이 `logic [31:0] registers [1:31]`이라 0은 선언 범위 밖이다 |
| 읽기 경로 | `rs1_data = (rs1 == 0) ? 32'b0 : registers[rs1]`, rs2도 같다. 결함이 바꾸지 않는다. regfile 안 우회 경로는 없다 |

## CPU 안 : 그 입력 조건이 생기지 않는다

regfile의 `write_enable`에 연결된 신호가 이미 `rd != 0`을 포함한다. 따라서 위 입력 조건은 CPU 안에서 거짓이고,
결함판과 원본은 같은 입력에 같은 상태 변화를 한다. 범위 밖 쓰기를 어떻게 처리하는지와 관계없다.

| 코어 | regfile 연결 | 쓰기 허가 식 |
|---|---|---|
| `rtl/cpu/rv32_reference_core.sv` | `.rd(rd)`, `.write_enable(register_write)` | `register_write = retire && execute_write && rd != 0` (load는 `retire && kind == OP_LOAD && rd != 0`) |
| `rtl/pipeline/rv32_pipeline_core.sv` | `.rd(wb_rd)`, `.write_enable(wb_write)` | `wb_write = mem_wb.valid && !mem_wb.trap && mem_wb.rd_write && wb_rd != 0 && !halted` |
| `rtl/machine/rv32im_pipeline_core.sv` | `.rd(wb_rd)`, `.write_enable(wb_write)` | `wb_write = mem_wb.valid && !mem_wb.trap && mem_wb.rd_write && wb_rd != 0` |
| `experiments/alt_direct_fwd/rtl/rv32_pipeline_core.sv` | `.rd(wb_rd)`, `.write_enable(wb_write)` | 파이프라인 코어와 같은 식 |

경로별 영향은 다음과 같다.

- 읽기 값 : regfile 읽기 식은 결함과 무관하고 저장 배열 상태가 원본과 같으므로 같다.
- writeback : 쓰기 허가와 rd가 원본과 같은 값으로 들어오고, 결함이 다르게 동작할 조건이 생기지 않으므로 같다.
- forwarding : `rv32_forwarding`은 코어의 `mem_write`, `wb_write`, rd를 받으며 regfile 출력이나 내부 조건을 쓰지 않는다.
  결함 위치와 무관하다.
- 다른 레지스터 : 결함이 다르게 동작할 조건이 생기지 않으므로 x1 ~ x31의 갱신이 원본과 같다.

### 시뮬레이션 계수

저장소 밖 사본에서 regfile에 계수기만 더하고(동작 불변) M1, M2, PPA를 돌렸다. 세 실행 모두 PASS였다.
계수기는 `reset`이 아닌 클럭마다 `write_enable`과 `write_enable && rd == 0`을 센다.

| 인스턴스 (실행 수) | 클럭 | 쓰기 | `write_enable && rd == 0` |
|---|---:|---:|---:|
| `tb_reference_core.dut.u_registers` (M1, 18) | 4,305 | 297 | 0 |
| `tb_pipeline.dut.u_registers` (M2, 1) | 10,652 | 954 | 0 |
| `tb_ppa_perf.dut.u_registers` (PPA, 4) | 225,250 | 26,604 | 0 |
| `tb_regfile.dut` (단위 시험, 1) | 5 | 4 | 2 |

M1의 directed 프로그램(`verification/isa/programs.py`)에는 rd = x0인 ALU 즉시값 명령 `i(0, 1, 5)`와
load `load(0, 20, 0)`이 있다. 이 명령들도 regfile에는 쓰기 허가 없이 도착했다.
M3는 `rv32im_pipeline_core`를 elaboration만 하므로, 머신 코어와 실험 코어의 근거는 위 표의 쓰기 허가 식뿐이다.

## regfile 단독 : 범위 밖 쓰기 규칙에 기대는 부분

`tb_regfile`처럼 regfile을 직접 구동하면 위 입력 조건이 생긴다. 이때 결과는 범위 밖 첨자 쓰기의 처리에 달려 있다.

- 시뮬레이션 : IEEE 1800-2017 7.4.6에 따라 범위 밖 첨자로 쓰면 아무 일도 하지 않는다. `tb_regfile`은 x0에
  `32'hffffffff`를 쓰고 0을 읽는지 확인한다. 읽기 경로가 항상 0을 내므로 쓰기 처리와 관계없이 통과한다.
- 합성 : out-of-context, `write_verilog -mode funcsim`, 날짜·경로 머리 줄을 빼고 비교했다.

| top | 부품 | netlist | LUT | FF | 경고 |
|---|---|---|---:|---:|---|
| rv32_regfile | xc7a35tcpg236-1 | 같다 | 607 → 607 | 992 → 992 | 2 → 2, 문구 같음 |
| rv32_regfile | xc7z020clg400-1 | 같다 | 607 → 607 | 992 → 992 | 2 → 2, 문구 같음 |
| rv32_pipeline_core | xc7a35tcpg236-1 | 590줄 다르다 | 1615 → 1615 | 1835 → 1835 | 19 → 19, 문구 같음 |
| rv32_reference_core | xc7a35tcpg236-1 | 1437줄 다르다 | 1573 → 1572 | 1240 → 1240 | 15 → 15, 문구 같음 |

CPU 단위 netlist가 다른 까닭은 결함판이 regfile 안의 중복 조건(`rd != 0`)을 지웠기 때문으로 본다. 같은 조건을 이미
가진 `write_enable`과 함께 최적화되면서 합성기가 다른 구조를 골랐다는 설명이다. 이 설명은 netlist 비교로 직접
보이지 못했다. 형식 등가 검사 도구가 없어 하지 않았다 (미검증).

## 판단

- CPU 안 (참조, 파이프라인, 머신, 실험 코어) : E4가 바꾸는 입력 조건이 쓰기 허가 식 때문에 생기지 않는다.
  M1·M2·PPA 계수도 0이다. 읽기 값, writeback, forwarding, 다른 레지스터에 영향이 없다.
  CPU 경계에서는 관측할 수 없는 결함이다.
- regfile 단독 : 범위 밖 쓰기를 무시하는 언어 규칙과 Vivado netlist가 같다는 데만 근거한다. 다른 도구나 형식 검사로는
  확인하지 않았으므로 등가 결함 후보로 기록한다.
- 검출률을 셀 때 E4는 "CPU 안에서 도달할 수 없는 결함"으로 따로 표시한다.

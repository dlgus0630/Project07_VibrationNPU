# v2 공통 검증 모듈

상태 : 2026-12-20 추가. 여러 모듈의 TB와 형식 검증이 함께 쓰는 검사 모듈을 둔다. 지금은 스트림 규약 검사기 하나다.

## 1. 파일

| 파일 | 내용 |
|---|---|
| `stream_checker.sv` | valid-ready 스트림 규약(`docs/interface_protocol.md`) S2, S4, S5 검사기. bind로 붙인다 |
| `stream_checker_test/` | 검사기 자체 시험 : 시험용 송신 모듈 6개, 고르개, bind 문, 시뮬레이션 TB, 형식 검증 설정 (3절) |

## 2. stream_checker

### 2.1 parameter와 포트

| 이름 | 방향 | 형 | 뜻 |
|---|---|---|---|
| `DATA_W` | parameter | `int unsigned`, 기본 8 | `data` 폭 |
| `SIDE_W` | parameter | `int unsigned`, 기본 1 | 부가 신호를 이어 붙인 폭. 부가 신호가 없으면 1로 두고 `1'b0`을 잇는다 |
| `CHECK_MODE` | parameter | `int unsigned`, 기본 0 | 0 = 보내는 쪽 검증(규칙을 assert), 1 = 받는 쪽 검증(규칙을 assume). 다른 값은 쓰지 않는다(0과 같이 동작) |
| `clk`, `rst` | 입력 | `logic` | 스트림의 클럭과 그 도메인에 동기된 리셋 (active high) |
| `valid`, `ready` | 입력 | `logic` | 스트림의 `valid`, `ready` |
| `data` | 입력 | `logic [DATA_W-1:0]` | 데이터 |
| `side` | 입력 | `logic [SIDE_W-1:0]` | 부가 신호 (`last` 등을 이어 붙임) |

- 모든 포트가 입력이다. 설계에 값을 내보내지 않는다.
- 같은 파일을 xsim, Verilator, sby에서 쓴다. 문법은 `docs/sv_subset.md`가 세 도구 모두에 허용하는 것만 쓴다. `$past`와 동시 assertion(`property … |-> ##n`)을 쓰지 않고, 앞 에지 값을 레지스터에 담아 즉시 `assert`·`assume`으로 본다. cover C1 ~ C3만 `` `ifdef FORMAL`` 안에 있다(xsim이 cover를 받지 않고 `XSIM 43-4127` 경고를 낸다).
- 실패 메시지는 규칙 번호로 시작한다 : `S2 FAIL : …`, `S4 FAIL : …`, `S5 FAIL : …`.
- 시뮬레이션에서는 `assume`도 실패하면 `assert`처럼 `$error`를 낸다(xsim `Error:` 줄, Verilator `%Error: … Assertion failed`). 그래서 두 모드 모두 TB 자극을 검사하는 데 쓸 수 있다.

### 2.2 붙이는 법

설계 파일을 고치지 않고 bind로 붙인다(`docs/sv_subset.md` R13). 오른쪽 이름은 붙이는 모듈 안의 이름이고, 식도 쓸 수 있다(예 : async_fifo 읽기 쪽의 `!rd_empty`, `docs/interface_protocol.md` 5절).

```
bind <모듈> stream_checker #(
   .DATA_W     (8),
   .SIDE_W     (1),
   .CHECK_MODE (0)
) u_stream_checker (
   .clk   (clk),
   .rst   (rst),
   .valid (out_valid),
   .ready (out_ready),
   .data  (out_data),
   .side  (out_last)
);
```

- 형식 검증에서는 `read_slang`에 `-D FORMAL`과 함께 `stream_checker.sv`와 bind 파일을 더한다. 시뮬레이션에서는 xvlog·Verilator 파일 목록에 더한다.
- 받는 쪽 검증(`CHECK_MODE 1`)은 형식 검증에서 검사기가 보는 스트림 신호가 증명기의 자유 입력일 때 쓴다. 증명 범위가 규칙을 지키는 입력으로 좁아진다.

### 2.3 TB 판정에 넣기

검사기는 시뮬레이션에서 규칙마다 FAIL을 낸 상승 에지 수를 `s2_fail_count`, `s4_fail_count`, `s5_fail_count`(`int unsigned`)에 센다. 한 에지에 같은 규칙의 단언 둘(S2의 `valid`와 `data`)이 모두 틀려도 1만 늘어난다. TB는 끝에서 계층 이름으로 읽어 자기 FAIL 수에 더한다. 그러면 검사기가 FAIL을 냈을 때 TB가 `TEST PASS`를 찍지 않는다.

```
error_count = error_count + dut.u_stream_checker.s2_fail_count + dut.u_stream_checker.s4_fail_count
            + dut.u_stream_checker.s5_fail_count;
```

- 수는 상승 에지의 비블로킹 대입으로 늘어나므로 마지막 상승 에지 뒤(예 : 하강 에지)에 읽는다.
- 형식 검증에서는 읽는 곳이 없어 회로에서 빠진다.
- 지금 `tb/tb_async_fifo.sv`·`tb/tb_mac_pipe.sv`는 이 수를 읽지 않는다. 검사기를 붙여 돌리면 FAIL이 `Error:` 줄로만 나오고 TB는 `TEST PASS`를 찍을 수 있다. 이때 `flow/common/sim_runner.py`의 xsim 판정은 `Error:` 줄을 먼저 보아 FAIL로 하고, Verilator는 첫 `$error`에서 멈춰 종료 코드가 0이 아니다.

### 2.4 보지 않는 것

- S1은 정의로만 쓴다(멈춤 = `rst` '0', `valid` '1', `ready` '0'). 받는 쪽이 전송 조건 밖에서 데이터를 가져가는지는 모듈마다의 검사가 본다.
- S3(`valid`가 같은 클럭의 `ready`에 조합으로 의존하지 않음)은 에지 값으로 보이지 않는다. Yosys 구조 검사(3.4절)로 본다.
- `data`나 `side`가 X인 채로 멈추면 시뮬레이션에서 `==` 비교가 X가 되어 S2·S5 FAIL로 나온다. 멈춘 동안의 X 데이터는 FAIL로 본다.

## 3. 자체 시험

### 3.1 시험 모듈

`stream_checker_test/`의 송신 모듈은 모두 8비트 `out_data`와 1비트 `out_last`를 보낸다. `stream_send_select`가 parameter `SENDER`로 하나를 넣고, `stream_checker_test_bind.sv`가 고르개에 보내는 쪽 검증(`CHECK_MODE 0`)으로 검사기 `u_stream_checker`를 붙인다.

| SENDER | 모듈 | 하는 일 | 기대 (xsim, Verilator, sby) | 기대 (S3 구조 검사) |
|---|---|---|---|---|
| 0 | `stream_send_ok` | 규칙을 지킴. 4개마다 `last`, 그 뒤 한 클럭 쉼 | PASS | 경로 없음 |
| 1 | `stream_send_drop_valid` | 멈추면 기다리지 않고 `valid`를 내렸다가 같은 데이터를 다시 냄 | FAIL, S2 (`valid`) | 경로 없음 |
| 2 | `stream_send_change_data` | `ready`를 보지 않고 클럭마다 `data`를 바꿈 | FAIL, S2 (`data`) | 경로 없음 |
| 3 | `stream_send_change_last` | `last`를 클럭마다 뒤집음 | FAIL, S5 | 경로 없음 |
| 4 | `stream_send_valid_at_release` | `valid = !rst` : 리셋을 푼 첫 클럭에 `valid` '1' | FAIL, S4 | 경로 없음 |
| 5 | `stream_send_valid_from_ready` | `valid = 데이터 있음 && ready` | PASS (S3 위반은 검사기에 보이지 않음) | 경로 있음 (S3 위반) |

- `stream_send_change_data`는 `out_ready`를 읽지 않는 것이 결함이라 Verilator `-Wall` 린트가 `UNUSEDSIGNAL out_ready`를 낸다. 시험 모듈이라 그대로 둔다.
- 시뮬레이션 TB `tb_stream_checker.sv`는 같은 스트림에 받는 쪽 검증(`CHECK_MODE 1`) 검사기 `u_assume_checker`를 하나 더 직접 붙여, 시뮬레이션에서 assume 모드도 같은 FAIL을 내는지 본다.
- 형식 검증의 받는 쪽 검증 시험 `stream_checker_assume_test.sv`는 스트림 신호를 모두 자유 입력으로 두고, assume 검사기와 assert 검사기를 같은 신호에 붙인다. 가정이 있으면 단언이 증명되고(`assume_on` PASS), 가정을 빼면 반례가 나와야 한다(`assume_off` FAIL).
- 자체 시험에 따로 없는 경우(2026-12-21 대조) : 리셋 첫 에지에 `valid`와 `ready`가 모두 1인 경우(S1의 제외), 리셋이 이어지는 동안에만 `valid`를 올리는 송신기(S4의 지속 리셋), `ready`가 `valid`를 조합으로 따르는 수신기(S3의 허용 방향). 규칙과 검사식이 어긋난 곳은 없었다. 1단계 코어에서 실행기에 넣을 때 송신기를 더할지 정한다.

### 3.2 시뮬레이션

도구는 PATH에 없으므로 전체 경로로 부른다. 작업 폴더는 Git 제외 폴더 `build/` 아래에 둔다. 아래는 저장소 루트에서 시작한다. `SENDER`는 0 ~ 5를 하나씩 돌린다.

xsim (Vivado 2024.2) :

```
V=/tools/Xilinx/Vivado/2024.2/bin
T=../../../tb/common/stream_checker_test
mkdir -p build/stream_checker/xsim && cd build/stream_checker/xsim
$V/xvlog -sv --nolog ../../../tb/common/stream_checker.sv $T/stream_send_ok.sv $T/stream_send_drop_valid.sv \
   $T/stream_send_change_data.sv $T/stream_send_change_last.sv $T/stream_send_valid_at_release.sv \
   $T/stream_send_valid_from_ready.sv $T/stream_send_select.sv $T/stream_checker_test_bind.sv $T/tb_stream_checker.sv
$V/xelab --nolog --timescale 1ns/1ps tb_stream_checker -generic_top "SENDER=1" -s sc_1
$V/xsim sc_1 -runall --nolog
```

Verilator 5.055 (같은 폴더 구조, `build/stream_checker/vl`에서) :

```
VL=$HOME/tools/oss-cad-suite-20261211/oss-cad-suite/bin/verilator
T=../../../tb/common/stream_checker_test
mkdir -p build/stream_checker/vl && cd build/stream_checker/vl
$VL --lint-only -Wall --top-module stream_checker ../../../tb/common/stream_checker.sv
$VL --binary --timing --assert -GSENDER=1 --top-module tb_stream_checker --Mdir obj_sc_1 \
   ../../../tb/common/stream_checker.sv $T/stream_send_ok.sv $T/stream_send_drop_valid.sv \
   $T/stream_send_change_data.sv $T/stream_send_change_last.sv $T/stream_send_valid_at_release.sv \
   $T/stream_send_valid_from_ready.sv $T/stream_send_select.sv $T/stream_checker_test_bind.sv $T/tb_stream_checker.sv
./obj_sc_1/Vtb_stream_checker +verilator+error+limit+1000
```

- Verilator 실행 파일은 기본 설정에서 첫 `$error`에서 멈추고 종료 코드 1로 끝난다. 끝까지 돌려 TB의 끝 줄(규칙별 FAIL 수)을 보려면 `+verilator+error+limit+1000`을 붙인다. 이때는 FAIL이 있어도 종료 코드가 0이므로 끝 줄로 판정한다.
- 검사기 린트는 `-DFORMAL`, `-GCHECK_MODE=1`을 붙여서도 돌린다. TB 린트(`--lint-only -Wall --timing --top-module tb_stream_checker` + 위 파일 목록)는 기존 TB와 같은 `PROCASSINIT`(클럭 선언) 경고 하나를 내고, 경고를 오류로 다루므로 종료 코드 1로 끝난다. 이 경고 하나만 있으면 받아들인다.

### 3.3 형식 검증

```
export PATH=$HOME/tools/oss-cad-suite-20261211/oss-cad-suite/bin:$PATH
cd tb/common/stream_checker_test
sby -f --prefix ../../../build/stream_checker/sby stream_checker_test.sby
```

- 작업 10개(`stream_checker_test.sby` 머리말)를 모두 돌린다. 작업마다 `build/stream_checker/sby_<작업>/`이 생긴다. 하나만 돌리려면 끝에 작업 이름을 붙인다(예 : `… stream_checker_test.sby send_ok`).
- FAIL이 기대인 작업이 있으므로 sby 종료 코드는 0이 아니다. 작업마다 `DONE` 줄로 판정한다.
- 송신 모듈 레지스터는 시작값이 없어 증명기가 고르고, `rst`와 `out_ready`는 단계마다 자유 입력이다. 그래서 `send_ok`의 PASS는 리셋에서 시작한 경우만이 아니라 모든 상태에서 규칙을 지킨다는 뜻이다.

### 3.4 S3 구조 검사 (Yosys)

송신 모듈 하나를 읽어 플립플롭을 지나지 않는 경로로 `out_ready`에서 `out_valid`에 닿는지 본다(`docs/interface_protocol.md` 3.2절). `stream_checker_test/`에서 :

```
export PATH=$HOME/tools/oss-cad-suite-20261211/oss-cad-suite/bin:$PATH
M=stream_send_valid_from_ready
yosys -q -p "plugin -i slang; read_slang $M.sv --top $M; prep -top $M; flatten; memory_map; dffunmap; select -assert-none o:out_valid %ci*:-\$dff i:out_ready %i"
```

- 경로가 있으면 `ERROR: Assertion failed: selection is not empty`와 경로에 든 이름을 찍고 종료 코드 1로 끝난다. 없으면 아무것도 찍지 않고 종료 코드 0이다.
- `M`을 송신 모듈 6개로 바꿔 돌린다.

### 3.5 판정

| 도구 | PASS | FAIL |
|---|---|---|
| xsim | `TEST PASS tb_stream_checker SENDER n …` 한 줄, `Error:` 줄 없음 | `Error: Sn FAIL : …` 줄과 `TEST FAIL tb_stream_checker SENDER n errors N : assert S2 … assume …` |
| Verilator (`+verilator+error+limit+1000`) | `TEST PASS …` 한 줄, `%Error` 줄 없음 | `%Error: … Assertion failed in … : Sn FAIL : …` 줄과 `TEST FAIL …` |
| Verilator (기본) | 종료 코드 0, `TEST PASS …` | 첫 `Sn FAIL`에서 멈춤, 종료 코드 1 |
| sby prove | `DONE (PASS, rc=0)` | `DONE (FAIL, rc=2)`, `failed assertion … at stream_checker.sv:<행>`. 행이 `g_assert` 갈래의 어느 단언인지로 규칙을 본다 |
| sby cover | 검사기 cover마다 `reached cover statement`, `DONE (PASS, rc=0)` | `unreached cover statements` |
| Yosys S3 | 종료 코드 0 | `selection is not empty`, 종료 코드 1 |

- FAIL이 기대인 모듈은 기대한 규칙 번호로 FAIL해야 맞다. 다른 규칙으로 FAIL하면 검사기나 시험 모듈을 다시 본다.

## 4. 결과

`docs/evidence/stream_checker_2026-12-20/README.md` : 자체 시험 표와 0-2 async_fifo 맞물림 확인.

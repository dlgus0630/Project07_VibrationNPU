# SystemVerilog 이전 회귀 (2026-12-07)

모듈을 하나씩 SystemVerilog로 옮기고, 옮길 때마다 Verilog 참조(`reference/verilog_2026-09/rtl/`)와 VHDL 설계에 같은 입력을 넣어 비교했다. 모두 gate 밖에서 `python3 tools/run_sv_regression.py`로 실행한 XSim 시뮬레이션이며, 합성·구현·보드 측정은 하지 않았다. SystemVerilog 코드는 `--relax` 없이 elaboration했다(컴파일·elaboration 경고 0건).

| 모듈 | 단위 시험 | Verilog 참조·VHDL 동등성 | 오류 주입 확인 | 출처 |
|---|---|---|---|---|
| `reset_sync` | PASS (TC1~TC4, SVA 해제 검사 3회) | PASS (1 ns마다 200,030회 : 전원 투입 구간 30회와 무작위 구간 200,000회, 인가·해제 12,537번, 1 ps 펄스 2,983번) | 동기화 단수 3, 전원 투입 값 0 모두 두 시험에서 실패 | XSim, SystemVerilog (2026-12-07) |
| `mac_pe` | PASS (TC1~TC7, 65,536쌍 전수, SVA 검사 rst 2·clear 65,538·누산 65,538·유지 4회) | PASS (리셋 전 1회와 매 클럭 200,000회, rst+clear 383번, clear+enable 18,387번, bias 끝값 적재 3,102번, INT32 wrap 1,494번) | 곱 0 확장, clear를 rst보다 우선 모두 두 시험에서 실패 | XSim, SystemVerilog (2026-12-07) |
| `npu_2pe` | PASS (Golden 20개, 18클럭, 처리 중 start·연속 처리·처리 중 리셋, TB 모델 비교 2,005개, SVA done 2,027·busy 2,029회) | PASS (리셋 전 1회와 매 클럭 200,000회, 처리 9,748번, 연속 처리 5,152번, 처리 중 리셋 336번, 은닉 127·0과 logit 127·-128 모두 발생) | class 부호 없는 비교, 은닉층 ReLU 제거, start 때 cycles 유지 모두 두 시험에서 실패 | XSim, SystemVerilog (2026-12-07) |
| `fft64_features` | PASS (Golden 20개 프레임의 bin 64개 전체와 특징, BRAM 읽기 순서, 800클럭, 처리 중 start·연속 처리·처리 중 리셋, TB 모델 비교 409개 프레임, 포화 함수 경계값 18개) | PASS (리셋 전 1회와 매 클럭 400,000회, done 455번마다 내부 bin 64개, 함수 100,000개 입력, 처리 551번, 처리 중 리셋 95번) | 회전값 허수부 부호, 대역 경계 12 → 13, 포화 하한 모두 두 시험에서 실패 | XSim, SystemVerilog (2026-12-08) |
| `vibration_core` | PASS (Golden 20개 창의 BRAM 결과 11 word·출력 포트·입력 보존, 833클럭, BRAM 읽기·쓰기 순서와 범위, 처리 중 start·연속 처리, 리셋 4곳(FFT 입력·FFT 계산·NPU·결과 기록), SVA done 26·busy 31회) | PASS (리셋 전 1회와 매 클럭 400,000회, 처리 510번·done 255번, 결과 쓰기 3,145번, 처리 중 리셋 254번 : FFT 48·NPU 148·결과 기록 58) | logit 0 확장, 결과 기록 끝 하나 앞당김, start 때 cycles 유지 모두 두 시험에서 실패 | XSim, SystemVerilog (2026-12-08) |
| `mpu_reg_spi` | PASS (WHO_AM_I 읽기·레지스터 쓰기·2바이트 읽기, 전송 길이 320·480클럭, 처리 중 start·연속 전송, 전송 중 리셋 4곳, 무작위 300번, 분주 함수 10,009개 값, SVA done 309·SCLK 상승 6,361회) | PASS (리셋 전 1회와 매 클럭 400,000회, 분주 설정 5가지(반주기 10·17·63·2·1클럭), 설정마다 전송 중 리셋 181번 이상) | MISO 하강 에지 표본, 첫 MOSI 비트 0, 1바이트 전송에 rdata16 갱신, 분주 내림 모두 두 시험에서 실패 | XSim, SystemVerilog (2026-12-08) |

## reset_sync

- 파일 : `reset_sync/validation.json`(소스 SHA-256 포함), `reset_sync/*_console.txt`
- 전원 투입 구간 : 세 판 모두 전원 투입 값이 1이다(Verilog `initial reset_pipe = 2'b11`, VHDL `:= "11"`, SystemVerilog 선언 초기값 `'1`). 처음 시험은 0.25 ns부터 비교했지만 같은 시드에서 첫 자극이 9.5 ns(1 ps 펄스)라, 인가 없이 15 ns에 저절로 풀리는 구간을 지나지 않았다. 그래서 무작위 구간 앞에 자극 없는 30 ns를 두고, 세 판이 같은지와 함께 기대값(두 번째 상승 에지 전 1, 뒤 0)도 확인한다. 결과는 1이 15회, 해제 뒤 0이 15회다.
- 오류 주입 (동등성 시험은 전원 투입 구간을 넣은 뒤 다시 돌린 결과) :

  | 바꾼 곳 | 단위 시험 | 동등성 시험 |
  |---|---|---|
  | `STAGES` 2 → 3 | "TC2 not released on second clock" (25 ns) | 15.25 ns에서 sv=1, ref=0, vhd=0 |
  | 전원 투입 값 `'1` → `'0` | "TC1 power-on reset missing" (1 ps 비교) | 0.25 ns에서 sv=0, ref=1, vhd=1 |

  확인한 뒤 원래대로 되돌리고(파일 비교로 확인) 다시 돌린 결과가 위 PASS다.
- 시험을 만들면서 고친 점
  - 1 ns보다 짧은 지연은 `realtime`으로 둔다. `time`은 정수형이라 1 ns 단위에서 1 ps가 0으로 잘려, 에지와 같은 시각에 확인하는 경합이 생겼다.
  - XSim은 클럭 사이의 짧은 펄스로 `disable iff`가 진행 중인 검사를 끝내지 않았다. 그래서 해제 검사(A2)는 TB 기준 카운터와 매 에지를 비교하는 방식으로 썼다.
  - XSim은 `$urandom(seed)`로 시드를 주는 방식을 지원하지 않아, 시드 변수를 쓰는 `$random(seed)`로 난수를 만든다.

## mac_pe

- 파일 : `mac_pe/validation.json`(이 실행은 reset_sync 시험 2개도 함께 돌렸다), `mac_pe/*_console.txt`
- 공통 정수 형은 `fourier/rtl/pkg/vibration_types_pkg.sv`(INT8·INT16·INT32)에 두었다.
- 리셋 전 구간 : 세 판 모두 acc에 초기값이 없다(Verilog `reg`, VHDL 기본값 `U`, SystemVerilog `logic`). 첫 상승 에지(5 ns) 전 1 ns에 비교해 셋 다 `xxxxxxxx`로 같았고, 리셋 두 클럭 뒤 셋 다 0이었다.
- 무작위 구간 : rst·clear·enable을 서로 독립으로 뽑아 우선순위 조합을 모두 만들었다. wrap 횟수는 TB가 64비트로 계산한 합이 INT32 범위를 넘은 누산 횟수다.
- 단위 시험에 더한 것 : 원래 TB(VHDL TC1~TC5, 옛 `tb_mac.sv` 전수)에는 rst와 clear가 함께 1인 경우가 없어 TC7(rst 우선)을 넣었다. SVA 기대값은 DUT와 다른 방식(32비트 int 연산)으로 계산한다.
- 오류 주입 :

  | 바꾼 곳 | 단위 시험 | 동등성 시험 |
  |---|---|---|
  | 곱을 부호 확장 대신 0 확장 (`int32_t'(unsigned'(product))`) | "TC3 signed product" (30 ns) | cycle 2에서 sv=8000e989, ref=vhd=7fffe989 |
  | clear를 rst보다 먼저 검사 | "TC7 rst priority over clear and enable" (70 ns) | cycle 71에서 sv=595d6fb2, ref=vhd=00000000 |

  두 번째 오류는 TC7이 없으면 단위 시험에서 드러나지 않는다. 확인한 뒤 원래대로 되돌리고(파일 비교로 확인) 다시 돌린 결과가 위 PASS다.

## npu_2pe

- 파일 : `npu_2pe/validation.json`(이 실행은 앞 모듈 시험 4개도 함께 돌렸다), `npu_2pe/*_console.txt`
- 구조 상수(4→4→2, PE 2개, 처리 18클럭)와 상태 형은 `fourier/rtl/pkg/npu_pkg.sv`에, INT8 범위 상수는 `vibration_types_pkg.sv`에 두었다. 가중치는 기존과 같이 `data/w0.mem`, `w1.mem`, `bias.mem`, `shift.mem`을 `$readmemh`로 읽는다.
- 세 판의 npu_2pe는 각자의 mac_pe를 쓴다(빌드 사본에서 참조는 `mac_pe_ref`, VHDL은 `work.mac_pe_vhd`로 이름이 바뀐 것을 확인).
- 리셋 전 구간 : 첫 상승 에지 전 1 ns에 6개 출력(83비트)이 세 판 모두 X로 같았다. VHDL의 내부 상태는 integer라 리셋 전에도 IDLE이지만, 출력은 리셋 뒤에만 정해지므로 포트에서는 차이가 없다. SystemVerilog판은 Verilog 참조처럼 4값 enum이라 리셋 전에는 X다.
- 단위 시험 : 기존 NPU 검사는 FFT와 묶인 TB 안에만 있어, NPU만 따로 보는 시험을 새로 만들었다. Golden 20개 입력의 은닉층·logit·class와 18클럭은 묶음 TB와 같은 검사다. TB 정수 모델은 뉴런마다 따로 반복하는 구조로 DUT와 다르게 짰고, Golden 20개에서 모델이 Golden과 같은 것을 먼저 확인한 뒤 무작위 2,000개와 극단 입력 4개(모든 입력 -128, 127, 0, 섞음)에 썼다. 양자화 분기는 은닉층 포화 3,232·ReLU 3,849·통과 1,019번, 출력층 127 포화 1,001·-128 포화 1,000·통과 2,049번 실행됐다.
- 오류 주입 :

  | 바꾼 곳 | 단위 시험 | 동등성 시험 |
  |---|---|---|
  | class를 부호 없는 비교로 (`$unsigned(q1) > $unsigned(q0)`) | "TC2 case 0 class" (230 ns) | cycle 19 |
  | 은닉층 ReLU 제거 | "TC2 case 1 hidden 0" (420 ns) | cycle 7 |
  | start 수락 때 cycles를 0으로 되돌리지 않음 | "TC2 case 1 start not accepted" (240 ns, cycles가 0이 아님) | cycle 20 |

  확인한 뒤 원래대로 되돌리고(파일 비교로 확인) 다시 돌린 결과가 위 PASS다.

## fft64_features

- 실행일 : 2026-12-08 KST (`validation.json`의 UTC 시각은 2026-12-07T20:35). 이전 모듈 회귀와 이어지는 작업이라 같은 폴더에 둔다.
- 파일 : `fft64_features/validation.json`(이 실행은 앞 모듈 시험 6개도 함께 돌렸다), `fft64_features/*_console.txt`
- 구조 상수(64점, 6단, 대역 경계 6·12·20, 특징 >> 5, 처리 800클럭)와 상태 형은 `fourier/rtl/pkg/fft_pkg.sv`에, INT16 범위 상수는 `vibration_types_pkg.sv`에 두었다. twiddle은 기존과 같이 `data/tw_re.mem`, `tw_im.mem`을 `$readmemh`로 읽는다.
- 폭과 부호가 결과에 영향을 주는 식(연결 연산 부호 확장, `>>>`, 6비트에서 wrap하는 주소, 32비트로 비교하는 `half - 1`)은 Verilog 참조와 같은 모양으로 썼다.
- 리셋 전 구간 : SystemVerilog와 Verilog 참조는 모든 출력이 X로 같았다. VHDL은 상태가 integer라 리셋 전에도 IDLE이어서 조합 출력 `sample_en`이 0이다(나머지 출력은 X로 같음). 그래서 리셋 전에는 VHDL의 `sample_en`만 빼고 비교하고 그 값을 기록했다. 리셋 뒤에는 세 판의 모든 출력을 매 클럭 비교한다.
- 내부 bin : done마다 SystemVerilog와 Verilog 참조의 64개 bin(실수·허수)을 계층 이름으로 비교했다(29,120회). VHDL 내부는 언어가 달라 계층 접근을 하지 않았다.
- butterfly 포화는 정상 입력으로 닿지 않는다. 각 단이 /2이고 |twiddle| < 1이라 중간값 크기가 입력 최대값을 넘지 않는다. TB 모델에서도 극단·무작위 409개 프레임 동안 포화가 0번이었다(통과 329,472번). 그래서 이 방어 분기는 함수를 직접 불러 확인한다. 단위 시험 TC7은 경계값 18개를 기대값과 비교하고, 동등성 시험은 SystemVerilog와 Verilog 참조의 포화·특징 양자화 함수를 입력 100,000개로 비교한다(그중 72,006개가 포화). bit-reverse 함수는 64개 주소 전부를 비교한다.
- 단위 시험 : 기존 FFT 검사는 NPU와 묶인 TB 안에만 있어 FFT만 따로 보는 시험을 새로 만들었다. bin 64개 전체 비교는 Verilog 참조 TB(`tb_fft_npu.v`)에 있던 검사다. TB 정수 모델은 단·group·쌍을 정수 반복문으로 계산하며, Golden 20개에서 모델이 Golden과 같은 것을 먼저 확인한 뒤 극단 프레임 8종(상수 최대·최소, ±교대 두 가지, 주기 4 사각파, 임펄스, 홀수 자리 최소, 무작위 ±최대), 무작위 200개, 무작위 ±최대 200개에 썼다.
- 오류 주입 :

  | 바꾼 곳 | 단위 시험 | 동등성 시험 |
  |---|---|---|
  | 회전값 허수부의 더하기를 빼기로 | "TC2 case 0 bin 1" (8.05 µs) | done 때 내부 bin 비교, cycle 801 |
  | 대역 경계 `BAND1_LAST_BIN` 12 → 13 (package) | "TC2 case 0 features" | cycle 5,607 출력 |
  | 포화 하한 -32768 → -32767 | "TC7 saturate_half(-65537) = -32767 expected -32768" | 함수 비교 (sv -32767, ref -32768) |

  세 번째 오류는 프레임 기반 검사(단위 시험 TC1~TC6, 동등성 시험 400,000클럭)를 모두 통과했고, 함수를 직접 부른 검사에서만 드러났다. 확인한 뒤 원래대로 되돌리고(파일 비교로 확인) 다시 돌린 결과가 위 PASS다.

## vibration_core

- 실행일 : 2026-12-08 KST (`validation.json`의 UTC 시각은 2026-12-07T20:49). 앞 모듈과 이어지는 작업이라 같은 폴더에 둔다.
- 파일 : `vibration_core/validation.json`(이 실행은 앞 모듈 시험 8개도 함께 돌렸다), `vibration_core/*_console.txt`
- BRAM 배치(입력 word 0 .. 63, 결과 256 .. 266 : 특징 4·은닉 4·logit 2·class 1), 주소·데이터 폭, 처리 시간 833클럭(1 + FFT 800 + 1 + 1 + NPU 18 + 1 + 결과 11)과 상태 형은 `fourier/rtl/pkg/core_pkg.sv`에 두었다. 근거는 DESIGN.md의 BRAM 절이며, 펌웨어와 같은 계약이라 W1-7 상수 생성에서 `config/constants.json`으로 옮길 대상이다.
- FFT와 NPU는 이름 연결로 붙였다. NPU 입력은 Verilog 참조와 같이 FFT가 끝날 때 저장한 `features` 레지스터다. 결과 word는 특징·은닉층 0 확장, logit 부호 확장, class bit 0으로, if 연쇄 순서도 Verilog 참조와 같다.
- 리셋 전 구간 : 두 가지 차이를 기록하고 비교에서 뺐다. 리셋 뒤에는 세 판의 모든 출력을 매 클럭 비교한다.
  - Verilog 참조의 `bram_wdata`는 `always @(*)`라 입력이 바뀌기 전까지 계산되지 않아 32비트 모두 X다. SystemVerilog `always_comb`는 시각 0에 한 번 계산되므로(IEEE 1800-2017 9.2.2.2.2) else 갈래 값 `0000000X`가 된다. 그래서 SystemVerilog와 Verilog 참조는 `bram_wdata`만 빼고 비교했다. 첫 리셋 뒤 비교(cycle 0)부터는 같다.
  - VHDL은 상태가 integer라 리셋 전에도 IDLE이어서 BRAM 포트 출력의 일부 비트(`bram_en` 0, `bram_we` 0, `bram_addr` 상위 4비트 0, `bram_wdata` 상위 24비트 0)가 X가 아니다. 그래서 VHDL은 BRAM 포트 출력 네 개를 빼고 비교했다. 나머지 출력은 세 판 모두 X로 같았다.
- 단위 시험 : 원래 `tb_core.sv`·`tb_core.v`의 검사(쓰기 범위, byte enable, busy 끊김, Golden 자료 누락, 완료 계약, BRAM 결과, 입력 보존, 리셋 중단)를 모두 옮겼다. 결과 영역은 매번 `DEADBEEF`로 채워 쓰지 않은 word를 잡는다. 더한 검사는 정확히 833클럭째 done, 읽기 주소 0 .. 63 순서, 쓰기 주소 256 .. 266 순서, 처리 중 start 무시, start를 계속 1로 둔 연속 처리, 리셋 4곳(start 뒤 40·500·808·830클럭) 뒤 900클럭 동안 멈춤과 재시작이다.
- 동등성 시험 : 원래 `tb_core_equivalence.sv`(VHDL과 Verilog만, 20개 입력과 리셋 한 번)를 세 판 비교로 바꿨다. `bram_rdata`는 처리마다 고른 방식(무작위, 하위 16비트 ±최대, 작은 진폭, 상수)으로 매 클럭 바꾸고, 상위 16비트도 무작위로 넣었다. 리셋은 NPU·결과 기록 구간에서 자주 넣어 단계마다 처리 중 리셋이 생기게 했다(FFT 48번, NPU 148번, 결과 기록 58번). 처리 510번 중 done 255번, 연속 처리 240번, 처리 중 start 376,358번, class 1은 done 255번 중 183번이다.
- 오류 주입 :

  | 바꾼 곳 | 단위 시험 | 동등성 시험 |
  |---|---|---|
  | logit 결과 word를 부호 확장 대신 0 확장 | "TC2 case 0 BRAM logit 0" (8.39 µs) | cycle 2,482 출력 |
  | 결과 기록 끝 조건 `RESULT_LAST` → `RESULT_LAST - 1` (class를 쓰지 않고 한 클럭 일찍 done) | "TC2 case 0 done too early at clock 832" | cycle 2,484 출력 |
  | start 수락 때 `cycles <= '0` 제거 | "TC2 case 1 completion contract (cycles 1666, npu_cycles 18)" | cycle 2,506 출력 |

  확인한 뒤 원래대로 되돌리고(파일 비교로 확인) 다시 돌린 결과가 위 PASS다.

## mpu_reg_spi

- 실행일 : 2026-12-08 KST (`validation.json`의 UTC 시각은 2026-12-07T21:17). 이 실행은 공통 상수 생성(`docs/evidence/constants_2026-12-08/`) 뒤라 `constants_pkg`를 쓰는 상태다.
- 파일 : `mpu_reg_spi/validation.json`(앞 모듈 시험 10개도 함께), `mpu_reg_spi/*_console.txt`
- 위치는 입출력 영역 `fourier/rtl/io/`다. frame 폭과 분주 함수는 `fourier/rtl/pkg/spi_pkg.sv`에 두었고, 주소 7비트·데이터 8비트·응답 16비트는 AXI 레지스터 필드(`constants_pkg`의 `SPI_COMMAND_ADDR_W`, `SPI_COMMAND_DATA_W`, `SPI_STATUS_DATA_W`)에서 가져온다.
- parameter 기본값(125 MHz, 1 MHz)은 Verilog 참조와 같게 두었다. 최상위가 실제 클럭을 넘기므로 보드 동작에는 영향이 없지만, 기본값을 바꾸면 단독 동작이 달라지므로 언어 이전에는 넣지 않았다. 분주 카운터도 Verilog 참조와 같은 32비트다.
- Verilog 참조의 if 연쇄(리셋 → start 수락 → 전송 중)를 그대로 두고, VHDL판처럼 시작 조건과 반주기 끝을 이름 있는 신호(`start_accepted`, `half_period_end`)로 나눴다.
- 리셋 전 구간 : 세 판 모두 모든 출력이 X로 같았다(VHDL판도 integer 상태가 없음).
- 단위 시험 : 원래 `tb_spi.sv`·`tb_spi.v`의 검사(frame 비트 수와 전송 끝 상태, 1바이트 frame과 읽은 값, 2바이트 순서, 전송 중 리셋, 시간 제한)를 모두 옮겼다. 센서 모델은 원래 TB와 같은 mode 0 slave다. 더한 검사는 정확한 전송 길이(start 수락부터 2 × frame 비트 × 반주기 클럭째 done), SCLK 반주기 길이와 mode 0 MOSI 유지(SVA), 1바이트 전송의 rdata16 유지, 처리 중 start와 입력 변경 무시, 연속 전송, 리셋 4곳, 무작위 300번, 분주 함수다.
- 동등성 시험 : 분주 설정 5가지를 한 시험에서 함께 돌렸다. 반주기 10클럭(나누어떨어짐), 17클럭(100 MHz / 3 MHz, 올림 필요), 63클럭(parameter 기본값), 2클럭, 1클럭(매 클럭 SCLK 반전)이다. `rd`, `read_two`, `addr`, `wdata`, `miso`는 매 클럭 무작위로 바꿨다. 설정별 done은 908·506·78·4,703·9,084번, 전송 중 리셋은 181 ~ 190번이다.
- 오류 주입 :

  | 바꾼 곳 | 단위 시험 | 동등성 시험 |
  |---|---|---|
  | MISO를 SCLK 상승 대신 하강에서 받음 | "TC2 WHO_AM_I read read byte 7f expected fe" (3.26 µs) | 반주기 1클럭 설정, cycle 54 |
  | 첫 MOSI 비트를 `rd` 대신 0 | "TC2 WHO_AM_I read frame bits 007500 expected 00f500" | 반주기 1클럭 설정, cycle 61 |
  | 1바이트 전송에도 rdata16 갱신 | "TC2 WHO_AM_I read one-byte transfer changed rdata16" | 반주기 1클럭 설정, cycle 93 |
  | 분주 계산 올림을 내림으로 (`spi_half_div`) | "TC7 spi_half_div(100000000, 3000000) = 16 expected 17" | 리셋 전 반주기 비교 "half period sv 16 ref 17" (반주기 17클럭 설정) |

  네 번째 오류는 처음에 단위 시험을 통과했다. 단위 시험의 설정(100 MHz / 5 MHz)이 나누어떨어져 올림과 내림이 같았기 때문이다. 그래서 분주 함수를 나누어떨어지지 않는 값과 무작위 10,000개로 직접 비교하는 TC7을 더했고, 그 뒤 단위 시험도 실패했다. 확인한 뒤 원래대로 되돌리고(파일 비교로 확인) 다시 돌린 결과가 위 PASS다.

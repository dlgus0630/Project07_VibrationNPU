# SystemVerilog 이전 회귀 (2026-12-07)

모듈을 하나씩 SystemVerilog로 옮기고, 옮길 때마다 Verilog 참조(`reference/verilog_2026-09/rtl/`)와 VHDL 설계에 같은 입력을 넣어 비교했다. 모두 gate 밖에서 `python3 tools/run_sv_regression.py`로 실행한 XSim 시뮬레이션이며, 합성·구현·보드 측정은 하지 않았다. SystemVerilog 코드는 `--relax` 없이 elaboration했다(컴파일·elaboration 경고 0건).

| 모듈 | 단위 시험 | Verilog 참조·VHDL 동등성 | 오류 주입 확인 |
|---|---|---|---|
| `reset_sync` | PASS (TC1~TC4, SVA 해제 검사 3회) | PASS (1 ns마다 200,030회 : 전원 투입 구간 30회와 무작위 구간 200,000회, 인가·해제 12,537번, 1 ps 펄스 2,983번) | 동기화 단수 3, 전원 투입 값 0 모두 두 시험에서 실패 |
| `mac_pe` | PASS (TC1~TC7, 65,536쌍 전수, SVA 검사 rst 2·clear 65,538·누산 65,538·유지 4회) | PASS (리셋 전 1회와 매 클럭 200,000회, rst+clear 383번, clear+enable 18,387번, bias 끝값 적재 3,102번, INT32 wrap 1,494번) | 곱 0 확장, clear를 rst보다 우선 모두 두 시험에서 실패 |
| `npu_2pe` | PASS (Golden 20개, 18클럭, 처리 중 start·연속 처리·처리 중 리셋, TB 모델 비교 2,005개, SVA done 2,027·busy 2,029회) | PASS (리셋 전 1회와 매 클럭 200,000회, 처리 9,748번, 연속 처리 5,152번, 처리 중 리셋 336번, 은닉 127·0과 logit 127·-128 모두 발생) | class 부호 없는 비교, 은닉층 ReLU 제거, start 때 cycles 유지 모두 두 시험에서 실패 |
| `fft64_features` | PASS (Golden 20개 프레임의 bin 64개 전체와 특징, BRAM 읽기 순서, 800클럭, 처리 중 start·연속 처리·처리 중 리셋, TB 모델 비교 409개 프레임, 포화 함수 경계값 18개) | PASS (리셋 전 1회와 매 클럭 400,000회, done 455번마다 내부 bin 64개, 함수 100,000개 입력, 처리 551번, 처리 중 리셋 95번) | 회전값 허수부 부호, 대역 경계 12 → 13, 포화 하한 모두 두 시험에서 실패 |
| `vibration_core` | PASS (Golden 20개 창의 BRAM 결과 11 word·출력 포트·입력 보존, 833클럭, BRAM 읽기·쓰기 순서와 범위, 처리 중 start·연속 처리, 리셋 4곳(FFT 입력·FFT 계산·NPU·결과 기록), SVA done 26·busy 31회) | PASS (리셋 전 1회와 매 클럭 400,000회, 처리 510번·done 255번, 결과 쓰기 3,145번, 처리 중 리셋 254번 : FFT 48·NPU 148·결과 기록 58) | logit 0 확장, 결과 기록 끝 하나 앞당김, start 때 cycles 유지 모두 두 시험에서 실패 |
| `mpu_reg_spi` | PASS (WHO_AM_I 읽기·레지스터 쓰기·2바이트 읽기, 전송 길이 320·480클럭, 처리 중 start·연속 전송, 전송 중 리셋 4곳, 무작위 300번, 분주 함수 10,009개 값, SVA done 309·SCLK 상승 6,361회) | PASS (리셋 전 1회와 매 클럭 400,000회, 분주 설정 5가지(반주기 10·17·63·2·1클럭), 설정마다 전송 중 리셋 181번 이상) | MISO 하강 에지 표본, 첫 MOSI 비트 0, 1바이트 전송에 rdata16 갱신, 분주 내림 모두 두 시험에서 실패 |
| `axi_vibration_top` | PASS (원래 tb_axi 검사 전부, 리셋, Golden 결과 레지스터, 읽기 표, strobe 규칙과 SLVERR 주소, 핸드셰이크, SPI frame, 코어 제어, 동작 중 리셋, 같은 클럭 사건(TC1~TC10), SVA A1~A11(assert 13개) : B 대기 271·R 대기 5,564클럭, 쓰기 90·읽기 1,852번) | PASS (설정 2가지(SPI 반주기 50·1클럭), 리셋 전 1회와 매 클럭 400,000회, 쓰기 13,112 OKAY·37,912 SLVERR, 읽기 54,352 OKAY·11,359 SLVERR, 처리 443번, SPI 전송 217·1,591번, 리셋 18번, 같은 클럭 사건 101번) | 이득 읽기 0 확장, duty byte 1 무시, B 대기 중 AW 받음, done을 쓰기 뒤에 적용, SPI busy에서 start 펄스 뺌, STATUS busy에서 start 펄스 뺌, SPI done을 쓰기 뒤에 적용 모두 두 시험에서 실패 |
| `encoder_quadrature` | PASS (리셋, 동기화 지연 3클럭, 정방향·역방향 최고 속도, 네 위상에서 방향 바꾸기, 잘못된 전이 네 가지, clear 우선순위, 100번째 클럭의 시간 초과(duty 0, enabled 0, 구동 끊김, 이동, 멈춘 채 clear), 양방향 넘침, 위치 쓰기 우선, 전이 수 포화 65,535, 동작 중 리셋과 리셋 뒤 입력 위상, 무작위 2,000단계(TC1~TC13), SVA A1~A7) | PASS (설정 3가지(시간 초과 100·246·20,000,000클럭), 리셋 전 1회와 매 클럭 400,000회, 정방향 33,720·역방향 26,169·잘못된 전이 80,879번(65,535에서 4,500번), 위치 쓰기 2,604번, 시간 초과 140·29번, 넘침 596번, 같은 클럭 사건 927번) | 정방향 넘침 판정에서 부호 조건 뺌, 멈춘 채 clear가 시간 초과를 이김, 전이 수 포화 뺌, 이동 클럭의 위치 쓰기 무시, 시간 초과 한 클럭 늦음, 동기화 1단, duty 0도 구동으로 봄 모두 두 시험에서 실패 |
| `unsigned_divider` | PASS (리셋, 32비트 타이밍(받은 뒤 32클럭째 done), 0으로 나누기, 경계값, 엔코더 속도 분자 나눗셈, 처리 중 start 무시, start를 1로 둔 연속 나눗셈, 처리 중 리셋, 8비트 65,536쌍·2비트 16쌍 전수, 64비트 508개, 32비트 무작위 3,000개(TC1~TC12), SVA A1~A6) | PASS (폭 4가지(8·2·64·기본값 32), 리셋 전 1회와 매 클럭 400,000회, 나눗셈 시작 8비트 46,851·2비트 141,729·64비트 7,175·32비트 13,730번, 처리 중 리셋 302·175·368번) | 0으로 나누기 몫 0, 빼기 조건 `>`, 마지막 비트 한 클럭 앞당김, 처리 중 start 받음, 마지막 몫 비트 빠뜨림, 리셋에서 몫 유지 모두 두 시험에서 실패 |
| `encoder_speed_hybrid` | PASS (리셋과 상수, 펄스 시점, 저속 값 없음, 첫 나눗셈 반영 경계(둘째 펄스 + 34·35 에지), 저속 안정, 1/4 필터 오르내림, 역수 4096 제한, 고속 경로(창 펄스 18개 이상 4096), 선택 유지, 시간 초과 경계(마지막 펄스 + 9,999·10,000 에지)와 재시작, 연속 tick, tick 에지의 펄스, 나눗셈 중 리셋, 나눗셈 끝과 시간 초과가 같은 클럭(TC1~TC14), SVA A1~A7 : speed 확인 102번, pulse 575개. 2026-12-09 순차 형식으로 다시 씀) | PASS (설정 4가지(시간 초과 10,000·34·1,073,766클럭(분자 넘침)·기본값), 리셋 전 1회와 매 클럭 400,000회, 펄스 16,305·나눗셈 3,514번(나눗셈 중 펄스 12,766번), 시간 초과 5·38번, 선택 유지 고속 7·11·16번·저속 19·53·42번, 같은 클럭 사건 : 연속 tick 17,323·tick 클럭의 펄스 1,928·나눗셈 중 리셋 9·나눗셈 끝과 시간 초과 705번) | tick 클럭의 펄스 뺌, 필터 반올림 뺌, 첫 값도 필터, 시간 초과 한 클럭 늦음, 연속 tick의 둘째도 2단계, 문턱 사이 선택 유지 뺌, 첫 펄스에서 나눗셈, 나눗셈 끝이 시간 초과를 이김 모두 두 시험에서 실패 |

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

## axi_vibration_top

- 실행일 : 2026-12-08 KST. 이 모듈은 §13에 따라 IP로 나누지 않고 `fourier/rtl/io/`에 두며, 모듈 명세는 `docs/modules/axi_vibration_top.md`다.
- 파일 : `axi_vibration_top/validation.json`(앞 모듈 시험 12개도 함께), `axi_vibration_top/*_console.txt`
- 포트 폭과 바이트 lane 함수는 `fourier/rtl/pkg/axi_regs_pkg.sv`에, 레지스터 주소·비트·필드·리셋 값은 생성 상수 `constants_pkg`에서 가져온다. 포트 이름·순서와 `X_INTERFACE_INFO` 속성은 Verilog 참조와 같다. `CLK_HZ` 기본값은 `constants_pkg::CLK_HZ`(100 MHz)로, Verilog 참조·VHDL 기본값과 같다.
- Verilog 참조는 한 always 블록에 AXI 채널, 레지스터, 쓰기 해석, 읽기 해석을 모두 두었다. SystemVerilog판은 쓰기 해석(`write_decode_proc`)과 읽기 해석(`read_decode_proc`)을 `always_comb`로 빼고(표에 없는 주소는 default에서 SLVERR), 순차 부분을 AW·W·B(`write_channel_proc`), 레지스터와 펄스(`control_proc`), R(`read_channel_proc`), MISO 동기화로 나눴다. `control_proc`는 Verilog 참조처럼 코어 done·SPI done을 먼저 반영하고 AXI 쓰기를 나중에 반영한다.
- 리셋 전 구간 : SystemVerilog와 Verilog 참조는 `m_bram_wdata`만 다르다(sv `0000000X`, ref `xxxxxxxx`). vibration_core와 같은 원인(`always_comb`는 0 시각에 한 번 계산되고 `always @(*)`는 그렇지 않음)이다. VHDL은 integer 상태라 BRAM 포트 출력 넷(`en`, `we`, `addr`, `wdata`)이 리셋 전에 정해져 있다. 나머지 출력은 세 판, 두 설정 모두 같았다.
- 동등성 시험의 비교 시각 : 처음에는 하강 에지와 같은 시각에 비교해 cycle 0에서 VHDL의 `m_bram_clk`만 1로 달랐다. VHDL의 `m_bram_clk <= aclk`는 한 delta 늦게 바뀌기 때문이다. 그래서 하강 에지 1 ns 뒤에 비교하고, `m_bram_clk`는 두 에지 1 ns 뒤마다 여섯 인스턴스 모두 `aclk`와 같은지 따로 확인한다.
- 단위 시험 : 원래 `tb_axi.sv`·`tb_axi.v`의 검사를 TC2에 같은 순서·같은 문구로 옮겼다. 더한 검사는 리셋 값(TC1), Golden 창 0의 결과 레지스터(TC3), 모든 읽기 레지스터의 비트 배치와 SLVERR 주소(TC4), 레지스터마다 strobe 규칙과 이득 필드 폭·부호, 읽기 전용·없는 주소 쓰기의 부작용 없음(TC5), 핸드셰이크(TC6), SPI frame과 상태(TC7), 코어 제어(TC8), 동작 중 리셋(TC9), 같은 클럭 사건(TC10), SVA A1~A11(assert 13개)이다. 처음 실행에서 TC7의 "시작 비트 없는 SPI 명령"을 OKAY로 기대했는데, Verilog 참조는 strobe가 0이 아닌 명령 아닌 쓰기를 SLVERR로 돌려준다. 시험 기대값을 참조에 맞게 고쳤다(설계는 바꾸지 않음).
- 동등성 시험 : 같은 입력으로 설정 2가지를 함께 돌린다. `CLK_HZ` 기본값(SPI 반주기 50클럭)과 2 MHz(반주기 1클럭)다. 설정 하나는 보조 모듈 `axi_vibration_top_three_way` 하나로, 그 안에 세 판 인스턴스(`u_sv`, `u_ref`, `u_vhd`)를 포트 이름으로 연결하고 출력 28개를 신호마다 한 줄씩 `check_signal`로 비교한다. 실패 메시지는 설정, 신호 이름, cycle, 세 값을 보여 준다. 같은 클럭 사건 횟수 : start 펄스 클럭의 STATUS 읽기 17번, SPI start 펄스 클럭의 SPI_STATUS 읽기 9번(빠른 설정 50번), 코어 done 클럭의 CONTROL clear·start 15번, SPI done 클럭의 SPI 명령 10번(빠른 설정). AXI 규칙 위반(valid를 ready 전에 내림)도 5,101번 넣었다.
- 오류 주입 (최종 시험으로 돌린 결과) :

  | 바꾼 곳 | 단위 시험 | 동등성 시험 |
  |---|---|---|
  | KP_GAIN 읽기를 부호 확장 대신 0 확장 | "TC5 kp sign extension (read 00020000 expected fffe0000)" | "default s_axi_rdata cycle 871" (sv `0003fe0c`, ref·vhd `fffffe0c`) |
  | OPEN_LOOP_DUTY 쓰기 조건에서 byte 1 뺌 | "TC5 duty byte 1 writes all 13 bits (read 000009c4 expected 00001abc)" | "default open_loop_duty cycle 7129" (sv `0f5`, ref·vhd `9c4`) |
  | B 대기 중에도 `awready` 1 | "A3 AW or W ready while B pending" (125 ns) | "default s_axi_awready cycle 3" (sv 1, ref·vhd 0) |
  | 코어 done을 AXI 쓰기 뒤에 반영 | "TC10 clear in done clock lost to done" | "default irq cycle 68055" (sv 1, ref·vhd 0) |
  | SPI_STATUS busy에서 start 펄스 뺌 | "TC10 SPI status in start pulse clock 00000000" | "fast SPI s_axi_rdata cycle 826" (sv `000000d8`, ref·vhd `000100d8`) |
  | STATUS busy에서 start 펄스 뺌 | "TC10 status in start pulse clock 000" | "default s_axi_rdata cycle 27604" (sv `58`, ref·vhd `59`) |
  | SPI done을 AXI 쓰기 뒤에 반영 | "TC10 SPI command in SPI done clock lost to done (status 000300c3)" | "fast SPI s_axi_rdata cycle 45944" (sv `00030055`, ref·vhd `00010055`) |

  처음 돌렸을 때(오류 5개, TC10·빠른 설정 전)는 넷째 오류가 단위 시험을 통과했고, 다섯째 오류는 두 시험을 모두 통과했다. 둘 다 한 클럭에만 드러나는 오류인데, 단위 시험에는 그 클럭에 맞춘 사건이 없었고, 동등성 시험은 SPI 전송이 2,400클럭까지 걸려 SPI start 펄스 클럭에 상태를 읽는 일이 없었다. 그래서 단위 시험에 TC10(사건을 정확한 클럭에 넣고, DUT 내부 신호로 그 클럭이 맞는지 먼저 확인)을, 동등성 시험에 빠른 SPI 설정과 상태 레지스터 쪽으로 기운 읽기 주소, 같은 클럭 사건 횟수 확인을 더했다. 같은 종류의 오류 둘(여섯째·일곱째)을 더해 모두 일곱 개를 최종 시험으로 다시 돌렸고, 모두 두 시험에서 실패했다. 동등성 시험을 신호별 비교 형태로 다시 쓴 뒤 일곱 개를 그 시험으로 한 번 더 돌렸고, 모두 앞과 같은 cycle에서 실패했다(위 표의 메시지). 확인한 뒤 원래대로 되돌리고(파일 비교로 확인) 다시 돌린 결과가 위 PASS다.

## encoder_quadrature

- 실행일 : 2026-12-08 KST. 파일 : `encoder_quadrature/validation.json`(앞 모듈 시험 14개도 함께), `encoder_quadrature/*_console.txt`
- 위치는 모터 영역 `fourier/rtl/motor/`다. 동기화 단수, 위치 폭, 위상 이름(enum), 시간 초과 클럭 수 함수는 `fourier/rtl/pkg/encoder_pkg.sv`에 두었다. 전이 수 16비트와 duty 13비트는 AXI 레지스터 필드(`constants_pkg`의 `QUAD_ILLEGAL_COUNT_W`, `DUTY_VALUE_W`)에서 가져온다.
- Verilog 참조는 한 always 블록에 동기화, 위상 추적, 시간 초과, 방향, 위치, 오류를 모두 두었다. SystemVerilog판은 VHDL판처럼 이번 클럭의 판정(`phase_decode_proc`)을 `always_comb`로 빼고, 레지스터를 동기화, 위상, 시간 초과 카운터, 방향, 위치, 오류 프로세스로 나눴다. 오류 프로세스는 Verilog 참조처럼 clear를 먼저, 새 오류를 나중에 적용한다.
- 리셋 전 구간 : 세 판, 세 설정 모두 출력이 X로 같았다.
- 원래 시험 : 엔코더 단독 시험은 없어서 단위 시험과 동등성 시험을 새로 썼다. 최상위 시험의 직교 위치 쓰기 검사는 최상위를 옮길 때 대응한다.
- 단위 시험 : 기대값을 TB가 따로 계산한다(`expect_move`). 시간 초과는 TB용 설정(100클럭)으로 정확한 클럭을 보고, parameter 기본값의 시간 초과 클럭 수(20,000,000)는 값으로 확인한다. 리셋을 푼 뒤 엔코더 입력이 00이 아니면 동기화 레지스터가 00에서 시작하므로 첫 위상이 이동(10이면 +1)이나 잘못된 전이(11)로 잡힌다. Verilog 참조와 같은 동작이며 TC12에서 확인했다.
- 동등성 시험 : 설정 세 가지(시간 초과 100클럭, 246클럭(CLK_HZ 123,456 Hz의 나눗셈 버림), parameter 기본값)를 함께 돌린다. 앞의 둘은 보조 모듈 `encoder_quadrature_three_way` 하나씩이고, 기본값 설정은 parameter를 넘기지 않은 세 인스턴스를 TB에 직접 두었다. 같은 클럭 사건 횟수 : 이동 클럭의 위치 쓰기 550번, 잘못된 전이 클럭의 clear 172번, 넘침 클럭의 clear 18번, 멈춘 채 구동 중 clear 183번, 이동 클럭의 리셋 4번. 리셋·clear 없이 매 클럭 잘못된 전이를 넣는 70,000클럭 구간에서 전이 수가 65,535에 닿은 뒤 4,500번 더 들어갔다.
- 오류 주입 :

  | 바꾼 곳 | 단위 시험 | 동등성 시험 |
  |---|---|---|
  | 정방향 넘침을 +1 뒤 부호만으로 판정 | "TC5 forward at phase 0 overflow_fault 1 expected 0" | "timeout 100 overflow_fault cycle 147" |
  | 시간 초과 조건에 `!clear` 추가(clear가 이김) | "TC8 clear while still stalled timeout_fault 0 expected 1" | "timeout 100 timeout_fault cycle 3755" |
  | 전이 수 포화 조건 제거 | "TC11 count stays at 65535 illegal_transition_count 0 expected ffff" | "timeout 100 illegal_transition_count cycle 165536" |
  | 이동 클럭에는 위치 쓰기를 무시 | "TC10 preset wins over forward step position 80000000 expected 5" | "timeout 100 position cycle 494" |
  | 시간 초과 비교값 +1 | "TC8 timeout clock timeout_fault 0 expected 1" | "timeout 100 timeout_fault cycle 1978" |
  | 동기화 1단(`a_sync[0]`, `b_sync[0]`) | "TC2 two clocks after input change position 1 expected 0" | "timeout 100 position cycle 2" |
  | duty와 관계없이 enabled면 구동으로 봄 | "TC8 enabled with duty 0 timeout_fault 1 expected 0" | "timeout 100 timeout_fault cycle 2006" |

  확인한 뒤 원래대로 되돌리고(파일 비교로 확인) 다시 돌린 결과가 위 PASS다.

## unsigned_divider

- 실행일 : 2026-12-08 KST. 파일 : `unsigned_divider/validation.json`(앞 모듈 시험 16개도 함께), `unsigned_divider/*_console.txt`
- 위치는 모터 영역 `fourier/rtl/motor/`다(`encoder_speed_hybrid`가 주기 역수 계산에 쓴다). 기본 폭 32와 몫 비트 번호 폭 6은 `fourier/rtl/pkg/divider_pkg.sv`에 두었다.
- Verilog 참조는 한 always 블록에서 나머지를 한 비트 밀고 빼는 계산과 레지스터 갱신을 함께 했다. SystemVerilog판은 이번 클럭의 나머지·몫 비트 계산(`step_proc`)을 `always_comb`로 빼고, 레지스터는 `divide_proc` 하나에 두었다.
- 리셋 전 구간 : 세 판, 네 폭 모두 출력이 X로 같았다.
- 원래 시험 : 나눗셈기 단독 시험은 없어서(속도 엔코더 안에서만 쓰였다) 단위 시험과 동등성 시험을 새로 썼다.
- 단위 시험 : 폭마다 시험대 모듈(`unsigned_divider_bench`) 하나를 두고, 기대 몫은 TB가 나눗셈 연산자로 계산한다. 처리 중 start(TC6)는 몫 비트 1번째·가운데·마지막 클럭에 넣고, 마지막(32번째) 클럭은 done 클럭이라 busy 확인을 그 앞 클럭까지만 한다. 처리 중 리셋(TC8)은 몫 비트 0·15·31번째 클럭에 넣고, DUT 내부 비트 번호로 그 클럭이 맞는지 먼저 확인한다. 폭별 나눗셈 수 : 32비트 3,067·8비트 65,536·2비트 19·64비트 508번, 0으로 나누기 108·256·4·9번.
- 동등성 시험 : 폭 8·2·64는 보조 모듈 `unsigned_divider_three_way` 하나씩이고, 기본값(32)은 parameter를 넘기지 않은 세 인스턴스를 TB에 직접 두었다. 피제수·제수는 64비트 값 하나를 폭마다 아래 비트만 잘라 쓴다. 400,000클럭 동안 리셋 376번.

  | 폭 | 시작 | 0으로 나누기 | done | 처리 중 무시된 start | done 다음 클럭에 받은 start | 처리 중 리셋 |
  |---|---|---|---|---|---|---|
  | 8 | 46,851 | 6,031 | 46,549 | 279,527 | 39,566 | 302 |
  | 2 | 141,729 | 39,753 | 141,554 | 184,649 | 127,772 | 175 |
  | 64 | 7,175 | 933 | 6,806 | 319,203 | 5,577 | 368 |
  | 32 (기본값) | 13,730 | 1,786 | 13,370 | 세지 않음 | 세지 않음 | 세지 않음 |

- 오류 주입 :

  | 바꾼 곳 | 단위 시험 | 동등성 시험 |
  |---|---|---|
  | 0으로 나누기 몫을 0으로 | "width 32 TC3 5 / 0 quotient 00000000 expected ffffffff" | "width 8 quotient cycle 21" |
  | 빼기 조건 `>=`를 `>`로 | "width 32 TC2 1000000 / 3 quotient 0003ffff expected 00051615" | "width 2 quotient cycle 16" |
  | 마지막 비트 판정을 WIDTH - 2로(한 클럭 앞당김) | "width 32 TC2 100 / 7 clock 32 busy 0 done 1" | "width 2 busy cycle 10" |
  | busy와 관계없이 start를 받음 | "width 32 TC6 start in first busy clock start during busy was taken" | "width 2 busy cycle 11" |
  | 마지막 클럭에 이번 몫 비트를 넣지 않은 값으로 몫 갱신 | "width 32 TC2 100 / 7 quotient 00000007 expected 0000000e" | "width 2 quotient cycle 16" |
  | 리셋에서 몫을 지우지 않음 | "width 32 TC1 reset outputs quotient xxxxxxxx" | "width 8 quotient cycle 0" |

  확인한 뒤 원래대로 되돌리고(파일 비교로 확인) 다시 돌린 결과가 위 PASS다.

## encoder_speed_hybrid

- 실행일 :
  - 이전은 2026-12-08 KST다.
  - 2026-12-09 KST에 단위 시험을 다시 쓰고 작성 형식을 정리했다. 그때마다 회귀 20개를 다시 돌렸다(아래 "단위 시험 다시 쓰기", "단위 시험 작성 형식 정리").
- 파일 :
  - `encoder_speed_hybrid/validation.json` : 2026-12-09 회귀 20개
  - `encoder_speed_hybrid/*_console.txt`
  - `encoder_speed_hybrid/unit_tb_boundary_waveforms.md`
- 위치는 모터 영역 `fourier/rtl/motor/`다. 속도 폭(13비트, `REG_SPEED_MEASURED` 필드인 `DUTY_VALUE_W`), 최대 속도 4096, 카운터·곱 폭, parameter 기본값, 역수·분자 계산 함수는 `fourier/rtl/pkg/encoder_pkg.sv`에 두었다. 시간 초과 클럭 수 함수는 직교 엔코더와 함께 쓰도록 `quad_timeout_clocks`에서 `encoder_timeout_clocks`로 이름만 바꿨다(`encoder_quadrature.sv` 한 줄, 동작 변화 없음).
- Verilog 참조는 한 always 블록에 동기화, 펄스 주기, 창 펄스 수, 나눗셈 요청, 저속 값 필터, 두 단계 속도 계산을 모두 두었다. SystemVerilog판은 펄스·시간 초과 판정, 창 계산, 역수 제한·필터 증분을 `always_comb` 셋으로 빼고, 레지스터를 동기화, 펄스 주기, 창 펄스 수, 나눗셈 요청, 저속 값, 1단계 저장, 2단계 출력 프로세스로 나눴다. 같은 클럭에 겹치는 갱신은 Verilog 참조의 순서대로 적었다(새 펄스가 주기 증가보다, tick이 창 증가보다, 시간 초과가 나눗셈 결과보다, 2단계의 pending 지움이 1단계보다 우선).
- 리셋 전 구간 : speed, speed_valid는 세 판, 네 설정 모두 X로 같았다. pulse는 SystemVerilog·VHDL이 X이고 Verilog 참조가 0이었다. Verilog 참조의 pulse는 연속 할당인데, 회귀가 쓰는 XSim 기본 elaboration에서는 0으로 보이고 `-debug all`로 elaboration하면 X였다(참조만 따로 돌려 확인). 그래서 리셋 전에는 Verilog 참조와 pulse만 빼고 비교하고 세 값을 기록한다(`fft64_features`의 리셋 전 예외와 같은 방식).
- 원래 시험 : 속도 엔코더 단독 시험은 없어서 단위 시험과 동등성 시험을 새로 썼다. 최상위 시험의 속도 경로 검사는 최상위를 옮길 때 대응한다.
- 단위 시험 : TC마다 펄스·tick을 넣고 클럭을 기다린 뒤 기대값을 확인하는 순서로 위에서 아래로 적었다.
  - 기대값은 명세 식으로 구한 숫자를 TC 본문에 적었다(창 값 = 펄스 수 × 932,068 >> 12, 저속 값 = min(227,555 / 주기, 4096)과 1/4 필터, 선택 규칙).
  - 저속 값은 나눗셈을 시작한 펄스 에지 + 34에 바뀌어 + 35 에지의 tick부터 보인다.
  - 시험하지 않은 것 : 2^32클럭이 걸리는 카운터 포화와 측정 주기 넘침. Verilog 참조와 같은 동작이며 RTL 머리말에 적었다.
- 동등성 시험 : 설정 fast·timeout 34·numerator wrap은 보조 모듈 `encoder_speed_hybrid_three_way` 하나씩이고, 기본값 설정은 parameter를 넘기지 않은 세 인스턴스를 TB에 직접 두었다. 설정마다 SystemVerilog판과 Verilog 참조의 분자·역수·시간 초과 클럭 수를 TB 계산값과 비교한다(numerator wrap은 64비트 분자 2^32 + 100,000의 아래 32비트 100,000). 엔코더 A는 고정·흔들리는·천천히 바뀌는 주기(2 .. 3,000클럭), 무작위 값, 멈춤(16,000클럭까지)으로, tick은 일정 간격(1 .. 2,000클럭)·무작위·매 클럭·없음으로 바꾼다. 400,000클럭 동안 리셋 25번.

  | 설정 | 나눗셈 끝 | 필터 오름·내림 | 4096 제한 | 시간 초과 | 선택 0·고속·저속 | 선택 유지 고속·저속 | 창 full scale | 나눗셈 끝과 시간 초과 |
  |---|---|---|---|---|---|---|---|---|
  | fast | 3,504 | 2,501 · 315 | 3,069 | 5 | 5,981 · 65 · 29,526 | 7 · 19 | 60 | 0 |
  | timeout 34 | 3,504 | 1,875 · 593 | 1,028 | 38 | 26,719 · 282 · 8,533 | 11 · 53 | 242 | 705 |
  | numerator wrap | 3,504 | 2,456 · 476 | 2,603 | 0 | 1,231 · 78 · 34,231 | 16 · 42 | 61 | 0 |

- 오류 주입 :

  | 바꾼 곳 | 단위 시험 (2026-12-09 다시 쓴 TB, 첫 실패와 FAIL 수) | 동등성 시험 (2026-12-08) |
  |---|---|---|
  | 창 펄스 수에서 tick 클럭의 펄스를 뺌 | "TC8 FAIL : speed 3640 after tick 1010 (period 50), expected 3868" (6) | "timeout 34 speed cycle 2888" |
  | 필터 증분(올라갈 때)의 반올림 +2를 뺌 | "TC6 FAIL : speed 1356 after tick 900, expected 1357" (11) | "numerator wrap speed cycle 7949" |
  | 첫 나눗셈 값도 필터를 거침 | "TC4 FAIL : speed 284 at second pulse + 35, expected 1137" (87) | "fast speed cycle 99" |
  | 시간 초과 비교 `>=`를 `>`로(한 클럭 늦음) | "TC10 FAIL : speed 1137 at last pulse + 10000, expected 0" (10) | "fast speed cycle 51514" |
  | 연속 tick의 둘째도 2단계를 함(pending 지움보다 tick 우선) | "TC11 FAIL : speed_valid after tick 610 (second of two ticks)" (11) | "fast speed_valid cycle 3" |
  | 문턱 사이에서 고속 선택을 유지하지 않음 | "TC9 FAIL : speed 3792 after tick 1850 (12 pulses, hold high), expected 2730" (2) | "numerator wrap speed cycle 33773" |
  | 리셋 뒤 첫 펄스에서도 나눗셈 요청 | "TC3 FAIL : speed 4096 after tick 160, expected 0" (55) | "timeout 34 speed cycle 99" |
  | 나눗셈 끝과 시간 초과가 같은 클럭이면 나눗셈 결과가 이김 | "TC14 FAIL : timeout 34 speed 2275 after tick 88 (period 34), expected 0" (9) | "timeout 34 speed cycle 371698" |

  처음 돌렸을 때(단위 시험 TC13까지)는 여덟째 오류가 단위 시험을 통과했다. TB 설정의 시간 초과(10,000클럭)가 나눗셈 시간(34클럭)보다 길어 두 사건이 같은 클럭에 올 수 없었기 때문이다. 동등성 시험도 timeout 34 설정에서 371,698번째 클럭에야 드러났다(주기가 정확히 34클럭일 때만 출력에 보인다). 그래서 단위 시험에 시간 초과 34클럭 설정(dut_tight)과 TC14(주기 34는 0, 주기 33은 2,344)를 더하고 여덟 개를 단위 시험으로 다시 돌렸다. 확인한 뒤 원래대로 되돌리고(파일 비교로 확인) 다시 돌린 결과가 위 PASS다.

### 단위 시험 다시 쓰기 (2026-12-09)

- 이유 : 처음 단위 시험은 클럭 번호를 키로 한 연관 배열 일정표를 범용 task(`run_schedule`)가 돌리는 구조였다. 그래서 TC 본문에서 언제 무엇을 넣고 언제 확인하는지 보이지 않았다.
- 형식 : 사용자가 정한 TB 형식을 따랐다.
  - 구분선으로 나눈 영역에 시간·시험 상수, 넣는 선·읽는 선, 인스턴스, 클럭, 공통 task, 연속 감시, 자극과 판정을 둔다.
  - TC마다 자극 → 클럭 대기 → 기대값 판정을 위에서 아래로 적는다.
  - 남은 task는 `reset_dut`, `send_pulse`(A 한 클럭 + 두 클럭 뒤 pulse 확인), `send_pulses`, `send_tick` 넷이다.
  - 펄스 열과 tick이 겹치는 TC는 `fork … join`의 두 흐름을 같은 하강 에지에서 시작한다.
  - 판정은 `assert … else $error`다. 모든 TC를 끝까지 돌리고 FAIL 수(TC와 SVA)를 센다. 하나라도 있으면 TB가 TEST PASS 대신 `TEST FAIL … errors N`을 찍는다.
- 자극 보존 : 옛 TB와 새 TB의 작업 사본에 매 상승 에지의 rst·encoder_a·sample_tick을 기록하는 줄을 넣어 비교했다. 리셋 21번을 포함한 58,915클럭 전체가 같았다.
- 기대값 : TC 본문의 숫자는 명세 식으로 구했다. 옛 TB의 모델 함수가 계산한 102개 값과 모두 같다.
- 검사 대응 :

  | 옛 TB (`run_schedule`과 모델) | 새 TB |
  |---|---|
  | 매 클럭 pulse가 정한 펄스 에지와 같은지 | 시점 : `send_pulse`가 펄스마다 A 상승 + 2 하강 에지에서 확인. 개수 : TC 끝 `pulse_count`(575개). 폭 : A4와 TC2 |
  | 2단계가 있는 tick 두 클럭 뒤 speed_valid '1'과 speed | TC 본문 assert (speed 확인 102번, 옛 TB와 같음) |
  | 그 밖의 클럭은 speed_valid '0' | TC 끝 `valid_count`, A1·A6, TC11의 둘째 tick 뒤 '0' 확인 |
  | speed_valid 없는 클럭에 speed 유지 | A2 |
  | TC14 dut_tight의 speed | TC 본문 assert |
  | 모델의 선택 횟수 확인(창 4096 두 번 이상, 선택 유지 고속·저속 두 번 이상, 필터 오름·내림) | TC 주석의 창 펄스 수와 본문 기대값으로 바뀜 : TC8 4096 두 번, TC9 유지 네 번, TC6 오름·내림 여섯 번씩 |

- 경계 확인 : 작업 사본에서 TB 쪽을 한 클럭씩 바꾸면 모두 TEST FAIL이었다.

  | 바꾼 곳 | 첫 실패 |
  |---|---|
  | TC4-1 tick 한 클럭 늦게(펄스 + 35) | "TC4 FAIL : speed 1137 at second pulse + 34, expected 0" |
  | TC4-2 tick 한 클럭 일찍(펄스 + 34) | "TC4 FAIL : speed 0 at second pulse + 35, expected 1137" |
  | TC10-1 tick 한 클럭 늦게(마지막 펄스 + 10,000) | "TC10 FAIL : speed 0 at last pulse + 9999, expected 1137" |
  | TC10-2 tick 한 클럭 일찍(마지막 펄스 + 9,999) | "TC10 FAIL : speed 1137 at last pulse + 10000, expected 0" |
  | TC4-2 확인을 한 클럭 일찍 | "TC4 FAIL : no speed_valid after tick at second pulse + 35" |
  | TC4-2 확인을 한 클럭 늦게 | "TC4 FAIL : no speed_valid after tick at second pulse + 35" |
  | TC4-2 첫 펄스 한 클럭 일찍(주기 201) | "TC4 FAIL : speed 1132 at second pulse + 35, expected 1137" |

- 경합 : 입력은 하강 에지에서 바꾸고, 개수 감시와 SVA는 상승 에지에서 그 에지 직전 값을 읽는다. TC의 판정은 하강 에지에서 한다.
- 경계 파형 : TC4, TC10, TC11, TC12, TC14의 클럭별 값을 `encoder_speed_hybrid/unit_tb_boundary_waveforms.md`에 두었다. 값은 모두 TC 주석의 타이밍과 같다.
- 오류 주입 : 위 표의 여덟 개를 다시 쓴 단위 시험에 넣었다. 모두 TEST FAIL이었고, 첫 실패 TC와 값은 옛 단위 시험과 같았다. 확인한 뒤 원래대로 되돌렸다(파일 비교로 확인). 동등성 시험은 바꾸지 않았다.

### 단위 시험 작성 형식 정리 (2026-12-09)

- 바꾼 것 : 작성 형식만 바꿨다. 이 TB가 Project07 SystemVerilog 작성 표준의 기준 TB다.
  - assert마다 `assert (조건)` / `else begin` / `$error` / `error_count++` / `end`로 나눴다.
  - TC1 ~ TC14마다 구분선과 제목을 달았다.
  - 클럭 대기 수를 목표 에지 식으로 적었다. 예 : `repeat (9957)` → `repeat (10409 - 450 - 2)`. 식의 근거(대기 공식 다섯 가지)는 시험 상수 아래에 두었다.
  - `fork` 안의 두 흐름에 이름(`tc5_pulse_proc`, `tc5_tick_proc` 등)과 역할 주석을 달았다.
  - SVA A1 ~ A7을 여러 줄 형식으로 바꿨다.
- 바꾸지 않은 것 :
  - DUT 연결, TC1 ~ TC14의 자극과 시점, 기대값
  - task 넷, SVA A1 ~ A7, 판정 방식과 오류 문자열 213개
- 확인 :
  - 자극 : 매 상승 에지 기록 58,915클럭이 형식 정리 전과 같았다.
  - 출력 : PASS 줄(speed checks 102, pulses 575)이 같았다.
  - 경계 확인 일곱 개 : 첫 실패가 위 표와 같았다.
  - 오류 주입 여덟 개 : 첫 실패와 FAIL 수가 위 표와 같았다. 확인한 뒤 RTL은 원래대로 되돌렸다(파일 비교로 확인).
  - 회귀 20개 모두 PASS다. `encoder_speed_hybrid/validation.json`은 이 실행으로 바꿨으며, 앞 실행과는 TB 해시만 다르다.

## 동등성 시험을 신호별 비교로 정리

- 실행일 : 2026-12-08 KST (`validation.json`의 UTC 시각은 2026-12-08T11:19). 파일 : `equivalence_by_signal/validation.json`, `equivalence_by_signal/*_console.txt`
- npu_2pe, fft64_features, vibration_core, mpu_reg_spi의 동등성 시험은 출력을 판마다 한 벡터로 이어 붙여 한 번에 비교했다. axi_vibration_top과 같은 형태로 바꿨다. 출력은 판마다 한 줄에 하나씩 선언하고, 인스턴스는 포트마다 한 줄로 연결하고, `check_signal` 한 줄에 신호 하나씩 이름을 붙여 비교한다. 리셋 전 예외(VHDL integer 상태, `always_comb`의 시각 0 계산)도 비트 마스크 대신 비교에서 빼는 신호를 줄마다 적었다.
- mpu_reg_spi는 generate 반복 대신 분주 설정 넷을 보조 모듈 `mpu_reg_spi_three_way`의 인스턴스 넷(`u_half_10`, `u_half_17`, `u_half_2`, `u_half_1`)으로 두고, parameter 기본값 설정은 parameter를 넘기지 않은 세 인스턴스로 TB에 직접 적었다.
- 입력 순서, 난수 seed, 비교 시각은 그대로라 네 시험의 결과 수치(비교 횟수, 처리·리셋 횟수 등)는 바꾸기 전과 같다.
- 오류 주입 : 모듈마다 앞에서 넣었던 오류를 바꾼 시험에 다시 넣었다. 모두 앞과 같은 cycle에서 실패했고, 실패 메시지에 신호 이름이 나온다. 확인한 뒤 원래대로 되돌렸다(파일 비교로 확인).

  | 모듈 | 바꾼 곳 | 동등성 시험 실패 메시지 |
  |---|---|---|
  | npu_2pe | class를 부호 없는 비교로 | "class_id cycle 19" (sv 0, ref·vhd 1) |
  | npu_2pe | 은닉층 ReLU 제거 | "hidden cycle 7" (sv `00008080`, ref·vhd `00000000`) |
  | npu_2pe | start 수락 때 cycles를 0으로 되돌리지 않음 | "cycles cycle 20" (sv 18, ref·vhd 0) |
  | fft64_features | 회전값 허수부의 더하기를 빼기로 | "internal bin 1 cycle 801" (sv 1290 -2230, ref 1370 -2735) |
  | fft64_features | 대역 경계 `BAND1_LAST_BIN` + 1 (RTL의 비교식에서) | "features cycle 5607" (sv `04020101`, ref·vhd `04030101`) |
  | fft64_features | 포화 하한 -32768 → -32767 | "saturate_half(-4789478972) sv -32767 ref -32768" |
  | vibration_core | logit 결과 word를 0 확장 | "bram_wdata cycle 2482" (sv `000000c3`, ref·vhd `ffffffc3`) |
  | vibration_core | 결과 기록 끝 `RESULT_LAST - 1` | "busy cycle 2484" (sv 0, ref·vhd 1) |
  | vibration_core | start 수락 때 cycles를 0으로 되돌리지 않음 | "cycles cycle 2506" (sv `341`, ref·vhd 0) |
  | mpu_reg_spi | MISO를 SCLK 하강에서 받음 | "half period 1 rdata cycle 54" |
  | mpu_reg_spi | 첫 MOSI 비트를 0으로 | "half period 1 mosi cycle 61" |
  | mpu_reg_spi | 1바이트 전송에도 rdata16 갱신 | "half period 1 rdata16 cycle 93" |
  | mpu_reg_spi | 분주 계산 올림을 내림으로 | "half period 17 half period sv 16 ref 17 expected 17" (리셋 전) |

  대역 경계 오류는 처음에는 package 값을 바꿔 넣었는데, 지금은 그 값이 생성 상수라 회귀 실행기가 생성 파일 불일치로 실행을 멈춘다. 그래서 RTL의 대역 비교식에서 같은 경계를 하나 늘렸다.

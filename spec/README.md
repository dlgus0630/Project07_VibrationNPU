# 단일 사양 파일 (1-2)

가속기의 범위, 하드웨어 parameter, 버퍼 깊이, 산술 규칙, 번호, 디스크립터와 재양자화 표 항목의 워드 배치,
레지스터 맵을 사양 파일 하나에 적고, 생성기로 SV 패키지, Python 모듈, C 헤더를 만든다.
RTL, 시험 벤치, 기준 모델(model/ref), 성능 모델(model/perf), PS 소프트웨어는 이 생성물만 읽고 같은 값을 손으로 다시 적지 않는다.

결정 번호(CA, EX, REQ)는 docs/architecture.md와 docs/requirements.md의 번호다.

| 파일 | 내용 |
|---|---|
| `accel_spec.toml` | 실제 사양. 1-1 계산값은 아직 비어 있다(`"[미정] …"`) |
| `gen_spec.py` | 검사기와 생성기. Python 3.12 표준 라이브러리만 쓴다(`tomllib`) |
| `test_specs/small.toml` | 시험용 사양. 시험용 값이며 설계값이 아니다 |
| `test_spec_rules.py` | 값 없음, 폭 경계, 워드 경계, 주소 배치, 값 규칙 시험 |
| `test_descriptor.py` | 인코딩·디코딩 왕복, 기준 모델 층의 손 계산 인코딩, 기준 모델과의 상수 일치 시험 |
| `test_outputs.py` | 결정성, 머리말, `--check`, 명령줄, 도구(Verilator, xvlog, 이식성 검사, C 컴파일러) 시험 |
| `spec_test_helpers.py` | 시험 도우미 (시험 아님) |

## 1. 사양 형식

TOML 파일이다. 맨 위에 `format_version = 1`을 둔다. 생성기는 이 판만 읽는다.

### 1.1 값 없음 표시

아직 정하지 않은 값은 `"[미정] <정할 단계>"` 문자열로 둔다. 예 : `"[미정] 1-1"`, `"[미정] 1-1·2단계"`, `"[미정] 3단계"`.

- 키는 지우지 않는다. 키가 없으면 형식 오류(종료 코드 1)다. 빠뜨린 것과 아직 정하지 않은 것을 구별하기 위해서다.
- 표시가 하나라도 있으면 생성기는 빠진 항목을 모두 적고 종료 코드 3으로 멈춘다. 아무것도 쓰지 않는다.
- `[미정]`으로 시작하지 않는 문자열(오타 포함)은 "정수여야 한다" 오류(종료 코드 1)다.
- 형식 오류와 값 없음이 함께 있으면 둘 다 적고 종료 코드 1이다.

### 1.2 `[range]` : REQ-05 프로그래머블 범위의 최댓값

단위가 없는 값은 개수다. 모두 1 이상의 정수다.

| 키 | 뜻 | 단위 | 근거 |
|---|---|---|---|
| `layers_max` | 층 수 최댓값. 디스크립터 표 깊이 | 개 | REQ-05 |
| `input_channels_max` | 모델 입력 채널 최댓값 | 개 | REQ-05 |
| `layer_channels_max` | 층 채널(in_ch, out_ch) 최댓값. 클래스 수 포함 | 개 | REQ-05, CA16 |
| `input_length_max` | 입력 길이 최댓값(창의 샘플 수). 모든 층의 입력·출력 길이도 이 값 이하 | 샘플 | REQ-05 |
| `kernel_max` | CONV1D 커널 최댓값 | 개 | REQ-05, CA13 |
| `stride_set` | 받는 stride 집합. 오름차순, 겹치지 않는 1 이상의 정수 목록 | — | REQ-05, CA13 |
| `k_max` | 누산 항 수 최댓값 K_max | 항 | CA9, EX2 |
| `output_tensor_max` | 층 출력 텐서 out_ch × out_len 최댓값 | 바이트(INT8) | CA3 |
| `weights_max` | 모델 가중치 합 최댓값 | 바이트(INT8) | CA3, CA6 |
| `macs_max` | 추론당 MAC 최댓값 | MAC | REQ-05 |

### 1.3 `[hardware]` : 하드웨어 parameter

| 키 | 뜻 | 단위 | 근거 |
|---|---|---|---|
| `pe_count` | PE 수 N | 개 | CA1, CA2 |
| `acc_width` | 누산기 폭 A, 부호 포함 | 비트 | CA9 |
| `bias_width` | bias 표 폭, 부호 포함 | 비트 | CA9, CA17 |
| `mult_width` | 재양자화 배율 M의 폭 W_M, 부호 없음 | 비트 | CA8, CA17 |
| `shift_max` | 오른쪽 시프트 s의 최댓값 | 비트 수 | CA10, CA17 |
| `mul_stages` | 곱셈 파이프라인 단수 | 단 | 0-2 M2 |
| `requant_units` | 재양자화기 수 R (1 또는 N) | 개 | CA8, CA18 |
| `clk_sys_hz` | clk_sys 주파수 | Hz | REQ-07 |
| `clk_c_hz` | clk_c 주파수 | Hz | 구조 1.3절 |

### 1.4 `[buffer]` : 온칩 버퍼 깊이 (CA3)

| 키 | 뜻 | 단위 |
|---|---|---|
| `input_ring_depth` | 입력 링, 채널마다 | 샘플 |
| `activation_depth` | 활성화 A, B 각각 (핑퐁 두 벌) | 바이트 |
| `weight_depth` | 가중치 버퍼 (한 벌, CA6) | 바이트 |
| `requant_depth` | 재양자화 표 (출력 채널 하나에 항목 하나, CA8) | 항목 |
| `result_depth` | 결과 버퍼 (클래스 점수 INT8) | 바이트 |

디스크립터 표 깊이는 `range.layers_max`다(따로 두지 않는다).

### 1.5 `[heartbeat]` : PS heartbeat (CA11, EX14)

| 키 | 뜻 | 단위 |
|---|---|---|
| `period_us` | PS가 HEARTBEAT.KICK을 쓰는 주기 | µs |
| `timeout_us` | 이 시간 동안 KICK이 없으면 HB_LOST | µs |
| `timeout_min_periods` | 검사 규칙의 배수 : `timeout_us ≥ timeout_min_periods × period_us` | 배 |

### 1.6 `[rules]` : 산술과 층 규칙

숫자가 아니라 규칙 이름과 결정 번호로 적는다(`{ rule = "...", decision = "CA.." }`).
생성기는 아래 표의 이름과 결정 번호만 받는다. 정의는 model/ref/README.md 1·2절이다.

| 키 | 규칙 | 결정 | 뜻 |
|---|---|---|---|
| `rounding` | `add_half_shift` | CA10 | s ≥ 1이면 (v + 2^(s−1))을 산술 오른쪽 시프트, s = 0이면 v |
| `saturation` | `int8` | CA9 | 재양자화 출력을 −128 ~ 127로 포화 |
| `relu_position` | `before_saturation` | CA8 | ReLU는 반올림한 넓은 값에, 그 뒤에 포화 |
| `accumulator` | `wrap` | CA9 | 누산기는 A비트 2의 보수로 되돌아감 |
| `requant_scope` | `per_output_channel` | CA8 | 출력 채널마다 bias, M, s |
| `multiplier_sign` | `unsigned` | CA17 | M은 W_M비트 부호 없는 정수 |
| `padding` | `symmetric_zero` | CA13 | 양쪽에 0을 pad개, 0 ≤ pad ≤ kernel − 1 |
| `fc_weight_order` | `out_in_position` | CA15 | FC 가중치 [out][c][t] |
| `gap_mode` | `single_pe` | CA19 | GAP은 채널씩 PE 하나 |
| `argmax_tie` | `lowest_index` | CA16 | 같은 최댓값이면 가장 작은 번호 |

### 1.7 `[codes.*]` : 번호 표

표마다 정해진 이름이 모두 있어야 하고 번호가 겹치면 안 된다. 각 이름은 `{ code = <정수>, doc = "<뜻>" }`이다.

| 표 | 이름 | 생성물 머리 | 형식 이름(SV) |
|---|---|---|---|
| `layer_kind` | CONV1D, FC, GAP (model/ref 벡터 형식의 종류 번호와 같다) | `KIND_` | `layer_kind_t` |
| `buffer` | INPUT_RING, ACT_A, ACT_B, RESULT | `BUF_` | `buf_code_t` |
| `activation` | NONE, RELU | `ACT_` | `act_code_t` |
| `err_cause` | SIZE_ZERO, OVER_MAX, UNSUPPORTED_KIND, BUFFER_RANGE, NO_LAST (구조 3.1절 ERR_INFO) | `CAUSE_` | `err_cause_t` |

### 1.8 `[[descriptor.fields]]`, `[[requant.fields]]` : 워드 배치

필드마다 `name`, `word`, `width_rule`, `width_of`(flag는 없음), `doc`, `basis`를 적는다. 재양자화 표 필드는 `signed = true`를 더할 수 있다.
배치 규칙은 3절에 있다. 폭은 숫자로 적지 않고 2절의 규칙으로 계산한다.

### 1.9 `[[perf.per_layer]]` : 층별 성능 카운터 (REQ-12)

층마다 둘 32비트 카운터 이름과 뜻. 적은 순서대로 PERF 창에 놓인다.

### 1.10 `[regmap]` : 레지스터 맵 (CA4, 구조 3.1절)

`data_width`(32만 받는다), `register_block_bytes`(2의 거듭제곱), `[[regmap.registers]]`, `[[regmap.windows]]`. 4절에 있다.

## 2. 폭 계산 규칙

| width_rule | 폭 | 쓰는 곳 |
|---|---|---|
| `count` | ⌈log2(최댓값 + 1)⌉ (0 ~ 최댓값을 담는다) | 개수, 길이, 커널, stride, pad |
| `index` | ⌈log2(깊이)⌉ (0 ~ 깊이 − 1을 담는다) | 버퍼 안 주소, 표 번호, 층 번호, argmax |
| `code` | ⌈log2(가장 큰 번호 + 1)⌉ | 번호 표의 값 |
| `flag` | 1 | 표시 비트 |
| `param` | hardware 폭 parameter 그대로 | bias, M |

- 모든 폭은 1 이상이다(최댓값 1, 깊이 1, 가장 큰 번호 0이어도 1비트).
- `width_of`에 여럿을 적으면 그 가운데 가장 큰 값으로 계산한다.
- 계산으로 나오는 값 : `derived.pad_max = kernel_max − 1`(CA13), `derived.stride_max = max(stride_set)`.
- 값 검사 (어기면 종료 코드 1, 이유를 적는다) :
  - CA9 : `bias_width ≤ acc_width`
  - CA9 : `acc_width ≥ A_min = ⌊log2 K_max⌋ + 16`
  - CA10 : `shift_max ≤ acc_width + 1`
  - CA8, CA18 : `requant_units`는 1 또는 `pe_count`
  - 버퍼 하한 : `input_ring_depth ≥ input_length_max`, `activation_depth ≥ output_tensor_max`, `weight_depth ≥ weights_max`
  - heartbeat : `timeout_us ≥ timeout_min_periods × period_us`, `timeout_us × clk_sys_hz ÷ 10^6`이 정수이고 32비트 안
  - 폭과 값은 모두 32비트 안

## 3. 디스크립터와 재양자화 표 항목의 워드 배치

- 32비트 워드에 놓는다. 필드마다 `word`를 적고, 같은 워드의 필드는 적은 순서대로 LSB부터 붙는다.
- 필드가 워드의 비트 31을 넘으면 거부한다(다음 워드로 옮기지 않는다). 사양을 고쳐 다른 워드로 보낸다.
- `word`는 0부터 시작하고, 적은 순서대로 줄지 않으며, 빈 번호가 없다.
- 남은 위 비트는 예약이다. 인코더는 0을 쓰고, 디코더는 예약 비트가 0이 아니면 거부한다.
- 항목 사이 간격(STRIDE_WORDS)은 워드 수를 2의 거듭제곱으로 올린 것이다. 표 안 주소를 시프트로 계산하게 한다.
- SV 패키지의 packed struct는 마지막 워드의 위 비트부터 적는다(첫 멤버가 MSB). 워드들을 `{워드 n−1, …, 워드 0}`으로 이어 붙여 형 변환한다.

### 3.1 디스크립터 (층 하나, 구조 1.2절)

| 워드 | 필드 (LSB부터) | 폭 규칙 |
|---|---|---|
| 0 | `kind` | code(layer_kind) |
|   | `act` | code(activation) |
|   | `last` | flag |
|   | `src`, `dst` | code(buffer) |
|   | `kernel` | count(kernel_max) |
|   | `stride` | count(stride_max) |
|   | `pad` | count(pad_max) |
| 1 | `in_ch` | count(max(input_channels_max, layer_channels_max)) |
|   | `out_ch` | count(layer_channels_max) |
| 2 | `in_len`, `out_len` | count(input_length_max) |
| 3 | `src_off` | index(activation_depth) |
| 4 | `dst_off` | index(max(activation_depth, result_depth)) |
| 5 | `w_off` | index(weight_depth) |
| 6 | `q_off` | index(requant_depth) |

- FC와 GAP은 `kernel`, `stride`, `pad`에 0을 넣는다(창은 in_len 전체다. CA14, CA15). GAP은 `w_off`도 0이다.
- `src`가 입력 링이면 `src_off`는 0이다(링 버퍼가 래치한 창 시작부터 읽는다).
- `out_len`은 컴파일러가 계산해 넣는다(CONV1D는 CA13 식, FC·GAP은 1). 하드웨어에 나눗셈기를 두지 않는다.
- 워드는 7개, 항목 간격은 8워드다.

### 3.2 재양자화 표 항목 (출력 채널 하나, CA8, CA17)

| 워드 | 필드 (LSB부터) | 폭 규칙 |
|---|---|---|
| 0 | `bias` (부호 있음, 2의 보수) | param(bias_width) |
| 1 | `mult` (부호 없음) | param(mult_width) |
|   | `shift` | count(shift_max) |

워드는 2개, 항목 간격은 2워드다. `mult_width + shift 폭 > 32`이면 거부한다.

## 4. 레지스터 맵

주소는 바이트 주소다. 레지스터는 `register_block_bytes` 안의 적은 offset에 둔다. offset은 4의 배수이고 겹치면 안 된다.
맵 밖 주소와 비운 주소는 SLVERR이다(EX6). 잠긴 영역 쓰기도 SLVERR다(EX4). 카운터는 모두 32비트 한 워드다. 넘치면 사건 수와 사이클 수는 2^32 − 1에서 멈추고, 번호(RESULT_SEQ, RESULT_SAMPLE)는 되돌아간다. 사이클 수는 추론마다 0에서 다시 센다(CA25).

| access | 뜻 |
|---|---|
| 레지스터 `ro` | 읽기 전용 |
| 레지스터 `rw` | 읽기·쓰기 |
| 레지스터 `w1c` | 1을 쓴 비트를 지움 |
| 레지스터 `wo` | 쓰기 전용 (읽으면 0) |
| 필드 `pulse` | 1을 쓰면 한 번 동작, 읽으면 0 (`rw`, `wo` 레지스터 안) |
| 창 `ro` / `wo` | 읽기 전용 / 쓰기 전용 |

### 4.1 레지스터

| offset | 이름 | access | 필드 (비트) |
|---|---|---|---|
| 0x000 | HW_ID | ro | 사양 파일 SHA-256의 앞 32비트. 생성기가 값을 넣는다 |
| 0x004 | CTRL | rw | RUN 0 (rw), START 1, ABORT 2, SOFT_RESET 3 (pulse), SENSOR_EN 4, CAPTURE_EN 5 (rw), CNT_CLR 6 (pulse) |
| 0x008 | STATUS | ro | BUSY 0, RUNNING 1, LOCKED 2, ERR 3, SENSOR_OK 4, HB_OK 5 |
| 0x00C | IRQ_STATUS | w1c | DONE 0, ERR 1 |
| 0x010 | IRQ_EN | rw | DONE 0, ERR 1 |
| 0x014 | ERR_STATUS | w1c | CFG_RANGE 0, WR_LOCKED 1, START_REJ 2, BUS_ADDR 3, ABORTED 4, DEADLINE 5, WIN_OVERWRITE 6, OVERRUN 7, STREAM_DROP 8, RATE 9, SENSOR_TIMEOUT 10, CAPTURE_OVF 11, HB_LOST 12, STALE 13 |
| 0x018 | ERR_INFO | ro | CAUSE (비트 0부터, code(err_cause)), LAYER (비트 16부터, index(layers_max)) |
| 0x01C | HEARTBEAT | wo | KICK 0 (pulse) |
| 0x020 | RESULT_INFO | ro | ARGMAX (비트 0부터, index(layer_channels_max)), SAMPLE_DROP 16, INVALID 17 |
| 0x024 | RESULT_SEQ | ro | 추론 번호 |
| 0x028 | RESULT_SAMPLE | ro | 창 끝 샘플 번호 |
| 0x02C | LATENCY_CYCLES | ro | 창 끝 → 결과 사이클 (clk_c) |
| 0x040 | DEADLINE_CNT | ro | 마감 초과 횟수 (EX11) |
| 0x044 | OVERRUN_CNT | ro | 오버런 횟수 (EX12) |
| 0x048 | DROP_CNT | ro | async_fifo 앞에서 버린 샘플 수 (EX12) |
| 0x04C | CAPTURE_DROP_CNT | ro | 수집 FIFO에서 버린 샘플 수 (EX14) |
| 0x050 | CLIP_CNT | ro | 입력 양자화 포화 샘플 수 (REQ-13) |
| 0x054 | DR_RATE | ro | 1초 창의 data-ready 수 (REQ-14) |
| 0x058 | RD_RATE | ro | 1초 창의 읽기 완료 수 (REQ-14) |
| 0x080 ~ 0x0FF | (비움) | — | 센서 스트림 엔진, 링 버퍼, 수집 FIFO 설정을 정할 때 더한다 |

### 4.2 창 (window)

| 이름 | access | 크기 규칙 (`size_rule`) | 사용 바이트 |
|---|---|---|---|
| DESC | wo | `descriptor_table` | layers_max × DESC_STRIDE_WORDS × 4. 층 i는 i × DESC_STRIDE_WORDS × 4부터 |
| PERF | ro | `perf_counters` | layers_max × PERF_STRIDE_WORDS × 4 |
| RESULT | ro | `result_bytes` | result_depth를 4의 배수로 올린 값 (INT8, 워드마다 4개, 낮은 바이트가 앞 번호) |
| REQUANT | wo | `requant_table` | requant_depth × RQ_STRIDE_WORDS × 4 |
| WEIGHT | wo | `weight_bytes` | weight_depth를 4의 배수로 올린 값 (INT8, 워드마다 4개, 낮은 바이트가 앞 주소) |

- 창 크기 = 사용 바이트를 2의 거듭제곱으로 올린 값(최소 4).
- `base = "auto"` : 적은 순서대로, 앞 창 끝(처음은 `register_block_bytes`) 다음의 자기 크기로 정렬된 첫 주소.
- `base = <정수>` : 그 주소. 자기 크기로 정렬돼 있어야 하고 레지스터 구역 밖이어야 한다.
- 창끼리 겹치면 거부한다. 쓰지 않는 사이 주소는 SLVERR이다.
- AXI 주소 폭 `AXI_ADDR_W` = 맵 끝 주소 − 1을 담는 비트 수 (32 이하).

예 : 시험용 사양 `test_specs/small.toml`로 계산한 배치다. 시험용 값이며 설계값이 아니다.

| 창 | base | 크기 | 사용 바이트 | 계산 |
|---|---|---|---|---|
| DESC | 0x100 | 0x80 | 128 | 층 4 × 8워드 × 4 |
| PERF | 0x180 | 0x20 | 32 | 층 4 × 2워드 × 4 |
| RESULT | 0x1A0 | 0x10 | 16 | 결과 16 바이트 |
| REQUANT | 0x200 | 0x200 | 384 | 항목 48 × 2워드 × 4, 512로 올림 |
| WEIGHT | 0x800 | 0x800 | 2048 | 0x400에서 0x800 정렬로 올림 |

맵 끝 0x1000 → `AXI_ADDR_W` = 12.

## 5. 생성기

```sh
python3 -B spec/gen_spec.py --spec <사양 파일> --out <폴더>      # 생성물 세 개를 쓴다
python3 -B spec/gen_spec.py --spec <사양 파일> --check <폴더>    # 생성물이 사양에서 다시 만든 것과 같은지 본다
```

| 종료 코드 | 뜻 |
|---|---|
| 0 | 생성했다. `--check`는 생성물이 같다 |
| 1 | 사양 오류 (TOML 문법, 형식, 규칙 위반). 이유를 모두 적고 아무것도 쓰지 않는다 |
| 2 | 사용법 오류 (인자, 사양 파일 없음, 대상이 폴더가 아님, 대상 폴더에서 생성물 이름이 파일이 아닌 것에 쓰임) |
| 3 | 값 없음. `[미정]` 항목을 모두 적고 아무것도 쓰지 않는다 |
| 4 | `--check` : 생성물이 없거나 다르다. 파일 이름과 처음 다른 줄을 적는다. 고치지 않는다 |

- `--out`은 폴더가 없으면 만들고 세 파일만 덮어쓴다. 종료 코드 1 ~ 3이면 폴더를 만들지도, 있던 파일을 바꾸지도 않는다. 사양과 대상을 모두 검사한 뒤 쓰기 시작하므로, 쓰는 도중 멈추는 것은 디스크 가득 참 같은 입출력 오류뿐이다. 그때는 traceback과 함께 일부 파일만 바뀌었을 수 있으니 다시 만든다.
- 같은 사양 파일이면 생성물은 바이트까지 같다(시각, 경로를 적지 않는다. 사양 파일 이름만 적는다).

### 5.1 생성물

| 파일 | 내용 |
|---|---|
| `accel_spec_pkg.sv` | 패키지 `accel_spec_pkg` : localparam, 번호 typedef, `desc_t`·`rq_entry_t` packed struct, `axi_addr_t`, 레지스터 주소와 비트 |
| `accel_spec.py` | 같은 상수, `Descriptor`·`RequantEntry`와 `encode_descriptor`·`decode_descriptor`·`encode_requant_entry`·`decode_requant_entry` (폭 밖 값과 예약 비트는 ValueError), `STRIDE_SET`, `RULE_<키>` 규칙 이름 |
| `accel_spec.h` | `ACCEL_` 머리 상수, `accel_desc_t`·`accel_rq_entry_t`와 inline 인코딩·디코딩 (폭 밖이면 -1) |

세 파일 모두 머리에 "생성 파일 : 직접 고치지 말 것 (do not edit)", 사양 파일 이름과 SHA-256, 형식 판을 적는다.
하드웨어 ID `HW_ID_VALUE`는 사양 파일 바이트의 SHA-256 앞 32비트다. 주석 한 줄을 고쳐도 바뀐다.
PS는 모델 바이너리에 넣은 사양 해시와 HW_ID 레지스터를 비교한다.

이름 규칙 : 값 항목은 키를 대문자로(heartbeat는 `HB_` 머리), 디스크립터 필드는 `DESC_<필드>_WORD/_LSB/_W/_MASK`,
재양자화 표 필드는 `RQ_<필드>_…`, 예약 비트는 `DESC_W<n>_RSVD_MASK`, 레지스터는 `REG_<이름>`,
1비트 필드는 `<레지스터>_<필드>_BIT/_MASK`, 여러 비트 필드는 `_LSB/_W/_MASK`, 창은 `WIN_<이름>_BASE/_SIZE/_USED`, 규칙은 `RULE_<키>_<규칙>`.
생성물은 docs/sv_subset.md 3절을 지킨다.

### 5.2 Verilator 린트

패키지는 상수를 모아 둔 것이라 한 모듈이 모든 상수를 쓰지 않는다. `verilator --lint-only -Wall`은 패키지의 쓰이지 않은 상수마다
UNUSEDPARAM 경고를 낸다(다른 경고는 없다). 사양 하위 집합은 패키지 안에 린트 주석을 두지 않으므로, 린트를 돌리는 쪽에서
패키지 파일에만 그 규칙을 끄는 제어 파일을 함께 넘긴다.

```
`verilator_config
lint_off -rule UNUSEDPARAM -file "*/accel_spec_pkg.sv"
```

## 6. 시험

```sh
python3 -B -m unittest discover -s spec -p 'test_*.py' -v
```

임시 파일은 build/spec_test/ 아래에 만들고 끝나면 지운다. Verilator, Vivado xvlog, cc가 없으면 그 시험은 건너뛴다(통과가 아니다).
시험의 수치는 모두 시험용 사양의 값이다.

## 7. 1-1 값이 정해진 뒤 할 일

1. `accel_spec.toml`의 `"[미정] 1-1"` 항목을 채운다. 2단계, 3단계 표시 항목은 임시값을 넣고 주석에 정할 단계를 남긴다.
2. `python3 -B spec/gen_spec.py --spec spec/accel_spec.toml --out spec/generated`로 만든다. 종료 코드 1이면 적힌 규칙을 보고 값을 고친다.
3. 생성물을 커밋한다. 자리는 `spec/generated/`를 제안한다(사양 옆에 두어 사양과 생성물을 한 커밋에서 바꾼다).
   RTL 파일 목록과 C 빌드는 이 폴더를 읽는다.
4. 시험 실행기(시뮬레이션·린트 실행기)에 `python3 -B spec/gen_spec.py --spec spec/accel_spec.toml --check spec/generated`를 넣어,
   사양만 고치고 다시 만들지 않은 상태를 실패로 잡는다. 린트 실행기에는 5.2절의 제어 파일을 넣는다.
5. model/ref와 model/perf가 생성된 Python 모듈 `accel_spec.py`를 읽게 바꾼다 : `HwParams`(A, bias 폭, W_M, s 최댓값, K_max),
   종류 번호, 범위 최댓값, 성능 모델의 하드웨어 설정(PE 수, 곱셈 단수, 재양자화기 수, 클럭, GAP 방식).
6. 시험용 사양으로 쓴 손 계산 시험은 그대로 둔다. 실제 사양으로는 `--check`와 도구 시험(린트, 컴파일)을 더한다.

## 8. [미확인]

- 원인별 stall 카운터 : 원인 이름을 RTL 카운터 정의 때 정한다. 그때 `[[perf.per_layer]]`에 더한다.
- 0x080 ~ 0x0FF : 센서 스트림 엔진(SCLK 분주, 센서 프로파일, 입력 shift), 링 버퍼(N_s, 홉), 수집 FIFO 읽기 레지스터와
  결과 신선도 시간(T_fresh), data-ready 시간 초과(T_dr) 설정 자리. 해당 블록을 정할 때 더한다.
  SCLK 분주는 설정 쓰기용(1 MHz 이하)과 센서 레지스터 읽기용(20 MHz 이하) 두 값이다(구조 1.2절 센서 스트림 엔진, 요구사항 4.4절).
- 모델 메모리 창(DESC, REQUANT, WEIGHT)을 다시 읽어 확인할지 : 지금은 쓰기 전용(`wo`)이다.

# 비트 정확 기준 모델 (1-3)

가속기의 정수 계산(누산, 재양자화, 층)을 Python으로 정의한다. RTL TB의 기대값은 RTL과 따로 이 모델에서 나온다. 같은 층 설명을 실수로 계산하는 모델과의 오차도 함께 보고한다.

- 하드웨어 parameter(누산기 폭 A, bias 폭, 배율 폭 W_M, 시프트 최댓값, K_max)는 인자로 받는다. 기본값이 없다. 값은 1-1 계산과 2단계 비트 폭 스윕에서 정한다.
- 층 설명은 Python 객체다. 디스크립터 인코딩(필드, 폭, 층 종류 번호)은 1-2의 단일 사양 파일이 정한다(9절).
- Python 3.12와 numpy를 쓴다. PyTorch가 있으면 출력 길이·패딩 규칙을 PyTorch `conv1d`와 비교하는 시험 4개가 더 돈다.

| 파일 | 내용 |
|---|---|
| `arith.py` | 정수 산술 정의 : 되돌아감, 반올림, ReLU, 포화, 재양자화. `HwParams` |
| `layers.py` | 층 설명(`Conv1dLayer`, `GapLayer`, `FcLayer`), 출력 길이, 범위 검사, 정수 계산, argmax |
| `float_model.py` | 실수 모델과 오차 보고 |
| `gen_vectors.py` | 결정적 벡터 생성 (명령줄) |
| `test_*.py` | 시험 (8절) |

## 1. 산술 정의

결정 번호는 [구조 문서 2절](../../docs/architecture.md#2-결정-표)의 번호다.

```
y = sat8( relu( round( (acc + bias) × M ÷ 2^s ) ) )        relu는 층의 활성 함수가 ReLU일 때만
```

| 단계 | 정의 | 결정 |
|---|---|---|
| 누산 | 곱(INT8 × INT8)을 더하고 A비트 2의 보수로 되돌아간다. 항마다 되돌리든 다 더한 뒤 한 번 되돌리든 값이 같다(2^A로 나눈 나머지 계산). 모델은 뒤의 방법으로 계산한다 | CA9, 0-2 M4 |
| bias 더하기 | acc + bias. bias는 출력 채널마다 하나이고 bias 폭 ≤ A라 합은 A + 1비트 안이다. 되돌아가지 않는다 | CA8, CA9, CA17 |
| 배율 | × M. M은 출력 채널마다 하나, W_M비트 부호 없는 정수(0 ~ 2^W_M − 1) | CA8, CA17 |
| 반올림 | s ≥ 1이면 (v + 2^(s−1)) >> s (산술 오른쪽 시프트). 딱 반인 값은 +∞ 쪽(2.5 → 3, −2.5 → −2). s = 0이면 더할 값이 0이고 v 그대로다. s는 0 ~ 시프트 최댓값 | CA10, CA17 |
| ReLU | 반올림한 넓은 폭의 값에 적용하고, 그 뒤에 포화한다. 아래 8비트만 남긴 값의 부호로 ReLU를 하면 다르다(200 → 127이어야 하는데 0xC8의 부호로는 0) | CA8 |
| 포화 | INT8(−128 ~ 127)로 자른다 | CA9 |

- × M과 반올림 덧셈은 정확한 정수 계산이다. CA10의 덧셈기 폭 A + 1 + W_M은 s ≤ A + 1이면 넘치지 않는다 [계산 : (acc + bias) × M의 최댓값은 (2^A − 2)(2^W_M − 1) = 2^(A+W_M) − 2^A − 2^(W_M+1) + 2이고, 여기에 2^(s−1) ≤ 2^A를 더해도 2^(A+W_M) − 1 이하]. 시프트 최댓값이 A + 1보다 크면 RTL의 폭을 따로 정해야 한다(9절).
- `min_acc_width(K_max)`는 CA9의 A_min = ⌊log2 K_max⌋ + 16이다.
- 다른 양자화 구현과 반 경계가 다르다. 각 구현의 소스를 읽은 결과다(구현을 돌린 값이 아니다).
  - TFLite 2.18의 단일 반올림과 CMSIS-NN v7.0.0의 단일 반올림 설정은 이 정의와 같이 +∞ 쪽이다.
  - gemmlowp와 CMSIS-NN 기본 경로는 두 단계로 나누고, 두 번째 단계(2의 거듭제곱 나눗셈)에서 생긴 반은 0에서 먼 쪽이다(−2.5 → −3).
  - PyTorch FBGEMM·QNNPACK의 실수 경로와 ONNX `QLinearMatMul`은 짝수 쪽이다(2.5 → 2, −2.5 → −2).
  - 그래서 이 기준 모델과 다른 구현의 정수 출력은 반 경계에서 1칸 다를 수 있다. 비트 단위 비교는 이 기준 모델과 RTL 사이에서만 한다. 학습 쪽 양자화와의 정확도 차이로 CA10을 다시 열지는 2단계에서 본다.

## 2. 층 규칙

텐서는 `tensor[c][t]`(c 채널, t 길이 축 위치)이고 값은 Python 정수다. 층 계산은 누산 → 재양자화(1절) 두 단계다.

"결정" 칸은 구조 문서 2절의 번호다. CA13 ~ CA17은 이 모델에서 정해 2026-12-21에 승인했다.

| 층·항목 | 규칙 | 결정 |
|---|---|---|
| CONV1D 출력 길이 | out_len = ⌊(in_len + 2 × pad − kernel) ÷ stride⌋ + 1. 나눗셈의 나머지만큼 패딩을 붙인 열의 끝자리는 쓰지 않는다(패딩이 있으면 그 자리가 오른쪽 패딩일 수 있다). 출력 위치 t의 창은 입력 위치 t × stride − pad부터 kernel개다. PyTorch `Conv1d(padding = pad)`와 같다 | CA13 |
| CONV1D 패딩 | 입력 양쪽에 0을 pad개씩 붙인다. 0 ≤ pad ≤ kernel − 1이고 in_len + 2 × pad ≥ kernel이어야 한다. INT8 대칭 양자화라 0은 실수 0과 같다 | CA13 |
| CONV1D stride | 1 이상의 정수면 계산한다. 하드웨어가 받는 stride 집합(시험은 1, 2, 4)은 REQ-05 범위라 1-2 사양 파일이 정한다 | CA13 |
| CONV1D 가중치 | `weights[out_c][in_c][tap]`, 누산 항 수 = in_ch × kernel | — |
| GAP | 채널마다 길이 축 전체를 누산기에 더하고, 다른 층과 같은 재양자화(채널마다 bias, M, s)를 한다. 1 ÷ in_len은 컴파일러가 M ÷ 2^s에 넣는다. 나눗셈기가 없고 길이가 2의 거듭제곱이 아니어도 된다. 누산 항 수 = in_len(K_max 검사에 쓴다). 출력 길이 1 | CA14 |
| FC | 입력 [in_ch][in_len] 전체가 출력 하나의 창이다. `weights[out_c][in_c][t]`(PyTorch에서 [C][L]을 펼친 순서 c × L + t와 같다). GAP 뒤면 in_len = 1. 누산 항 수 = in_ch × in_len. 출력 길이 1 | CA15 |
| 결과 | 마지막 층 출력 길이가 1일 때 채널 값이 클래스 점수다. argmax는 같은 최댓값이 여럿이면 가장 작은 번호다 | CA16 |
| 재양자화 표 | 층마다 출력 채널 수만큼 (bias, M, s). GAP은 채널 수만큼 | CA8 |

## 3. 범위 검사

`check_model(layers, in_ch, in_len, hw)`가 앞 층부터 검사하고 층마다 `LayerShape`(입출력 크기, 누산 항 수)를 돌려준다. `run_model_int`는 계산 전에 이 검사를 먼저 한다.

| 경우 | 예외 | 구조 문서 |
|---|---|---|
| 층 수, 채널, 길이, 커널, stride 가운데 0, 출력 길이 0 | `ModelRejected`, 원인 0 | EX1 |
| 누산 항 수 > K_max, pad > kernel − 1 | `ModelRejected`, 원인 1 | EX2, CA13 |
| 지원하지 않는 층 종류 | `ModelRejected`, 원인 2 | EX3 |
| bias·M·s·가중치가 표 폭 밖 | `ParameterRangeError` (컴파일러가 거부) | CA8, CA9 |
| 앞 층 출력과 다음 층 입력의 크기가 다름 | `ValueError` | — |

- `ModelRejected`의 `layer_index`와 `cause`는 ERR_INFO(구조 문서 3.1절)의 층 번호·원인과 같은 뜻이다. 원인 3(버퍼 범위)과 4(마지막 층 표시)는 디스크립터와 버퍼 배치가 있어야 하므로 1-2 뒤에 더한다.
- 누산 넘침은 거부하지 않고 되돌아간다(EX9). A가 A_min(K_max)보다 작은 parameter도 그대로 계산하므로 비트 폭 스윕에 쓸 수 있다.

## 4. Python에서 쓰기

`model/ref`를 모듈 경로에 넣고 쓴다. 아래 대문자 이름은 호출하는 쪽이 정하는 값이다.

```python
from arith import HwParams
from layers import Conv1dLayer, GapLayer, FcLayer, run_model_int, class_scores, argmax_first
from float_model import error_report, format_error_report

hw = HwParams(acc_width=A, bias_width=BIAS_W, mult_width=W_M, shift_max=S_MAX, k_max=K_MAX)
layers = [Conv1dLayer(...), GapLayer(...), FcLayer(...)]
outputs = run_model_int(layers, tensor, hw)        # 층마다의 INT8 출력 텐서
scores = class_scores(outputs[-1])
print(argmax_first(scores))
print(format_error_report(error_report(layers, tensor, hw)))
```

## 5. 벡터 생성

저장소 루트에서 부른다. 모든 인수가 필수다.

```bash
python3 -B model/ref/gen_vectors.py --out build/ref_vectors/<이름> --seed <시드> \
    --acc-width <A> --bias-width <bias 폭> --mult-width <W_M> --shift-max <s 최댓값> --k-max <K_max> \
    --pe-count <N> --in-ch <입력 채널> --in-len <입력 길이> \
    --conv-layers-min <합성곱 층 수 최소> --conv-layers-max <최대> \
    --ch-max <채널 최댓값> --kernel-max <커널 최댓값> --strides 1,2,4 \
    --classes <클래스 수> --random-models <무작위 모델 수>
```

- 같은 인수와 시드면 같은 파일이 나온다. 사례마다 `random.Random("<시드>:<사례 이름>")`을 쓰고 정수는 `random()`에서만 뽑는다. Python은 `random()`의 값만 판이 바뀌어도 같다고 보장한다.
- `--out` 폴더가 있고 비어 있지 않으면 쓰지 않고 종료 코드 2로 멈춘다. 인수가 아래 조건을 어기거나, 생성 도중 값을 담지 못하면(예 : W_M이 작아 s = 0에서도 배율을 담지 못함) 까닭 한 줄과 종료 코드 2로 멈춘다. 생성 도중 멈추면 그때까지 쓴 사례가 폴더에 남으므로 지운 뒤 다시 부른다. 생성물은 `build/` 아래에 두고 커밋하지 않는다.
- 조건 : in_ch, ch_max, in_len ≤ K_max, classes ≤ ch_max.

만드는 사례 :

| 사례 이름 | 내용 |
|---|---|
| `edge_input_min`, `edge_input_max`, `edge_input_alternating` | 무작위 모델 하나에 입력 모두 −128, 모두 127, 교대((위치 + 채널)이 짝수면 −128, 홀수면 127) |
| `edge_bias_saturation` | 커널 1 합성곱의 짝수 채널 bias를 bias 최댓값, 홀수 채널을 최솟값으로, 배율 1. 출력이 127과 −128로 포화한다(bias 폭이 \|acc\| + 128보다 넉넉할 때. `case.txt`에 개수를 적는다) |
| `edge_acc_extreme` | 누산 항 수 경계(TC-E9 꼴). 층 0이 모든 값을 −128로 만들고, 층 1(ch_max → 2, 커널 min(kernel_max, ⌊K_max ÷ ch_max⌋))이 가중치 −128과 127로 누산의 양·음 끝을 만든다(ch_max가 1이면 출력 채널이 하나라 양의 끝만 만든다). 되돌아감이 있었는지 `case.txt`에 적는다 |
| `edge_len_s<stride>_min` | 입력 길이 1, pad = kernel − 1. 모든 창이 입력 하나와 패딩 kernel − 1개를 덮는다 |
| `edge_len_s<stride>_exact` | pad = ⌊(kernel − 1) ÷ 2⌋, (in_len + 2 × pad − kernel)이 stride로 나누어떨어지는 길이 |
| `edge_len_s<stride>_drop` | exact의 길이 + stride − 1. 출력 길이는 같고 패딩을 붙인 열의 끝 stride − 1자리를 쓰지 않는다. 패딩이 있으면 그 자리가 오른쪽 패딩일 수 있다 (stride > 1만) |
| `edge_pe_remainder` | 출력 채널 수가 N − 1, N + 1, 2N − 1, 2N + 1 가운데 N이 나누지 못하고 ch_max 이하인 값(최대 세 층). 그런 값이 없으면(N = 1 등) 건너뛰고 `skipped.txt`에 적는다 |
| `random_<번호>` | 합성곱 conv-layers-min ~ max층(out_ch 1 ~ ch_max, kernel 1 ~ kernel_max, stride는 `--strides`에서, pad는 출력 길이가 1 이상인 값 ~ kernel − 1, ReLU는 네 번에 세 번) → 네 번에 세 번은 GAP → FC, 한 번은 FC 바로 |

- 경계 사례에서 합성곱의 커널은 min(kernel_max, ⌊K_max ÷ 입력 채널⌋)이다.
- 무작위 가중치와 입력은 INT8 전체 범위에서 고르게 뽑는다. bias, M, s는 그 사례의 입력으로 나온 누산기 값을 보고 정한다 : 채널마다 bias는 ±(|acc| 최댓값 ÷ 4) 안에서 뽑고, M ÷ 2^s는 |acc + bias| 최댓값이 48 ~ 160(뽑은 값)에 닿게 한다. 160까지 뽑으므로 일부 채널은 포화한다. M은 W_M비트에 들어가는 가장 큰 s로 정한다. 이 방법은 벡터용이고, 컴파일러의 양자화 규칙은 1-2 뒤에 정한다.

## 6. 벡터 형식

SV TB는 아래 파일만 읽는다.

```
<--out 폴더>/
    cases.txt          사례 폴더 이름, 한 줄에 하나 ($fscanf "%s")
    skipped.txt        건너뛴 사례와 까닭 (없으면 빈 파일)
    generator.txt      다시 만드는 명령
    <사례 이름>/
        hw_params.hex  layers.hex  weights.hex  bias.hex  mult.hex  shift.hex
        input.hex  layer<i>_out.hex  scores.hex  argmax.hex
        case.txt  float_error.txt
```

- `.hex` 파일은 `$readmemh`로 읽는다. 한 줄에 단어 하나이고, `//` 주석(ASCII)이 첫 줄과 일부 줄 끝에 있다. XSim 2024.2와 Verilator 5.055에서 주석이 든 파일(사례 5개, 32·18·8·5비트 배열)을 읽은 값이 주석을 뺀 Python 해석과 모두 같고 경고가 없음을 2026-12-21 확인했다.
- 부호 있는 값은 그 폭의 2의 보수다. 자리 수는 ⌈폭 ÷ 4⌉이고 폭 밖 비트는 0이다(예 : 폭 10비트의 −1은 `3ff`). TB는 같은 폭의 배열로 읽고 부호 있는 값으로 본다.

| 파일 | 폭 | 순서 |
|---|---|---|
| `hw_params.hex` | 32비트 | A, bias 폭, W_M, s 최댓값, K_max |
| `layers.hex` | 32비트 | 층 수, 그다음 층마다 아래 11개 |
| `weights.hex` | 8비트 | 층 → out_c → in_c → tap (FC는 tap 자리가 위치 t). GAP은 없음 |
| `bias.hex` | bias 폭 | 층 → 출력 채널 |
| `mult.hex` | W_M (부호 없음) | 층 → 출력 채널 |
| `shift.hex` | s 최댓값을 담는 최소 폭 (부호 없음) | 층 → 출력 채널 |
| `input.hex` | 8비트 | 위치 우선 : t 바깥, c 안쪽 (줄 번호 = t × in_ch + c). 스트림 한 항목이 샘플 하나의 모든 축인 것과 같은 순서다 |
| `layer<i>_out.hex` | 8비트 | 층 i의 기대 출력. 위치 우선 (줄 번호 = t × out_ch + c) |
| `scores.hex` | 8비트 | 클래스 점수, 클래스 순서 |
| `argmax.hex` | 32비트 | argmax 하나 (같은 값이면 작은 번호) |

`layers.hex`의 층 필드 (이 벡터 형식의 임시 인코딩이다. 디스크립터 인코딩은 [spec 3.1절](../../spec/README.md#31-디스크립터-층-하나-구조-12절)(CA22)이다. 디스크립터는 FC·GAP의 kernel·stride·pad를 0으로, GAP의 가중치 시작을 0으로 두므로, 이 표의 값과 다르다. 디스크립터로 옮길 때 그 자리를 바꾼다) :

| 번호 | 필드 | CONV1D | FC | GAP |
|---|---|---|---|---|
| 0 | 종류 | 0 | 1 | 2 |
| 1 | in_ch | | | |
| 2 | out_ch | | | = in_ch |
| 3 | in_len | | | |
| 4 | out_len | 2절 식 | 1 | 1 |
| 5 | kernel | kernel | in_len | in_len |
| 6 | stride | stride | 1 | 1 |
| 7 | pad | pad | 0 | 0 |
| 8 | ReLU | 0 / 1 | 0 / 1 | 0 / 1 |
| 9 | 가중치 시작 | `weights.hex`의 줄 번호(주석 제외) | 같음 | 앞 층 끝 (가중치 없음) |
| 10 | 재양자화 시작 | `bias.hex`·`mult.hex`·`shift.hex`의 줄 번호(주석 제외) | 같음 | 같음 |

`case.txt`는 사람이 읽는 요약(층 크기, 누산 항 수, 점수, 사례 설명)이고 `float_error.txt`는 7절의 오차 표다. TB는 읽지 않는다.

## 7. 실수 모델 대비 오차

`float_model.py`는 같은 층 설명을 실수로 계산한다. 가중치, bias, M, s는 같고, 재양자화를 (acc + bias) × M ÷ 2^s의 실수 값으로 한다(ReLU만 적용, 반올림·포화·되돌아감 없음). 다음 층에는 실수 값을 넘긴다. 정수 모델과 계산 방법을 일부러 다르게 썼다(0을 실제로 붙인 배열에서 창을 잘라 numpy로 곱해 더한다).

- 두 모델의 차이는 정수 경로의 반올림(CA10), 포화·되돌아감(CA9)이 만든 오차다. 단위는 각 층 출력의 INT8 한 칸이다. 가중치를 INT8로 바꿀 때의 오차는 들어 있지 않다(9절).
- `error_report`는 층마다 개수, 최대 |오차|, 평균(치우침), RMS, |오차| 구간별 개수(≤ 0.5, ≤ 1, ≤ 2, ≤ 4, > 4), 포화 크기(실수 값 ≥ 127.5 또는 < −128.5)의 개수, 두 모델의 argmax를 낸다. `format_error_report`가 표로 만든다.
- 층 하나만 보면 포화와 누산 되돌아감이 없을 때 |오차| ≤ 0.5다(반올림 하나). 되돌아감이 있으면 오차는 2^A × M ÷ 2^s 단위로 커진다. 층을 지나면 앞 층의 오차가 배율만큼 커져 쌓인다.

## 8. 시험

저장소 루트에서 :

```bash
python3 -B -m unittest discover -s model/ref -p 'test_*.py' -v
```

| 파일 | 보는 것 |
|---|---|
| `test_arith.py` | 반올림(양·음·0·반 경계, s = 0), 포화 양끝, ReLU 순서(넓은 값에 적용), 되돌아감(8비트, 0-2의 26비트 경계), A_min 식, 재양자화 손 계산, bias·M·s 범위, 하드웨어 parameter 하한(A 1, bias 폭 0, W_M 0, s 최댓값 −1, K_max 0, A_min의 K_max 0) 거부 |
| `test_layers.py` | 출력 길이(stride 1·2·4, 나누어떨어짐과 남음, 가장 짧은 입력), CONV1D·GAP·FC 손 계산, 층 안의 A비트 되돌아감, 모델 연결, argmax 같은 값, 범위 검사(원인 0·1·2와 층 번호), 크기 0(GAP 채널 0, FC 출력 0, 입력 길이 0)과 크기 불일치(GAP 채널, FC 입력 길이, bias 개수, 가중치 모양 세 가지, 입력 모양 두 가지), 층이 아닌 객체의 누산 |
| `test_float_model.py` | 실수 모델 손 계산, 오차 보고(반올림 오차, 포화 오차, 다음 층으로 전해짐, 정확한 모델은 0), PyTorch `conv1d`와 출력 비교(PyTorch가 없으면 건너뜀), 층이 아닌 객체의 실수 계산 |
| `test_vectors.py` | 같은 시드 → 같은 파일, 다른 시드 → 다른 파일, 손으로 만든 모델의 파일 내용, 배율 고르기, 경계 사례 고르기, 생성 범위 검사(값 하나씩 어긋나게), bias 폭 3비트 자르기(−4 ~ 3), 16진 문자열 범위, PE 1에서 `edge_pe_remainder`를 건너뛰고 `skipped.txt`와 stdout에 사유, 누산 경계 사례의 되돌아감, 명령줄(잘못된 인수 bias 폭 > A와 W_M 1에서 역추적 없이 종료 코드 2, W_M 1은 일부 사례를 쓴 뒤 멈추고 "일부 사례만 남았다" 안내) |

- 시험의 하드웨어 parameter와 모델 크기는 시험 안에서만 쓰는 작은 값이다.
- `-B`는 `__pycache__`를 남기지 않는다.

## 9. 남은 점 (1-2 단일 사양 파일과의 관계)

1-2의 사양 파일이 생기면 이 모델은 그 파일에서 아래를 읽어야 한다.

- 디스크립터 필드, 폭, 층 종류 번호. 벡터 생성기는 지금의 `layers.hex` 대신(또는 함께) 디스크립터 표의 hex를 쓴다.
- `HwParams`의 값(A, bias 폭, W_M, s 최댓값, K_max). 지금은 인자로만 받는다.
- REQ-05 최댓값(층 수, 채널, 길이, 커널, stride 집합) 검사. 지금 모델은 K_max와 크기 0만 본다.
- ERR_INFO 원인 3(버퍼 범위)과 4(마지막 층 표시) 검사.
- 시프트 최댓값이 A + 1보다 클 때 재양자화 덧셈기의 폭(1절).
- 실수 배율 → (M, s) 규칙과 bias 양자화(컴파일러). `gen_vectors.choose_multiplier_shift`는 벡터를 만드는 데만 쓴다. 규칙을 정할 때 쓸 계산 :
  - 배율 r을 r = u × 2^e(1/2 ≤ u < 1)로 나누고 s = W_M − e, M = ⌊r × 2^s + 1/2⌋로 두면 M은 W_M비트에 든다. M = 2^W_M이 되면 M을 반으로, s를 1 줄인다. 이 가장 가까운 표현의 상대 오차는 최대 1 ÷ (2^W_M + 1)이다(W_M = 8이면 0.39 %, 12면 0.024 %) [계산]. 2단계 W_M 스윕이 이 값을 출발점으로 쓴다.
  - s 최댓값 S가 있으면 r < 2^(−S−1)에서 M = 0이 된다. 그런 층은 컴파일러가 거부하거나 M = 1로 올려야 하고, 올리면 상대 오차의 상한이 없다 [계산].
  - PyTorch 정적 양자화 모델에서 가져올 때 채널 i의 배율은 r_i = (입력 스케일 × 가중치 스케일_i) ÷ 출력 스케일이고, bias 정수는 bias_i ÷ (입력 스케일 × 가중치 스케일_i)를 반올림한 값이다. 이 모델의 식은 영점 0(대칭 양자화)을 전제하므로, 입력이나 가중치의 영점이 0이 아니면 보정항이 따로 든다.
- 학습한 실수 가중치 대비 오차(가중치 양자화 몫)는 학습 쪽에서 실수 가중치와 스케일이 넘어올 때 더한다.

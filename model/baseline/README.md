# 단순 기준선 : 특징 하나와 임계값 하나 (2026-12-19)

INT8 MLP와 같은 run 분할에서, 특징값 하나에 임계값 하나만 쓰는 분류기가 얼마나 맞히는지 계산했다.

## 데이터

- `model/baseline/v1_dataset/`의 `train_samples.csv`·`train_labels.csv`(240창)와 `val_samples.csv`·`val_labels.csv`(120창)
- README와 [실측 데이터 문서](https://github.com/dlgus0630/Project07_VibrationNPU/blob/v1.0/docs/REAL_DATASET.md)가 쓰는 분할과 같다. 각 조건의 run 1·2가 학습, run 3이 검증이다.
- 입력 파일의 SHA-256은 [result.txt](result.txt) 첫 부분에 있다.

## 방법

- 특징마다 학습 데이터 240창만 보고 임계값과 방향을 정한다. 맞힌 수가 가장 많은 값을 고른다.
- 그 임계값과 방향을 검증 데이터 120창에 그대로 쓴다.
- 특징은 다섯 개다.
  - `rms` : 창마다 평균을 뺀 RMS
  - `band1` ~ `band4` : 64점 DFT의 bin 1 ~ 6, 7 ~ 12, 13 ~ 20, 21 ~ 31에서 `|Re| + |Im|`의 합. bin 범위는 RTL과 같다.
- 실수로 계산했다. RTL의 정수 FFT 스케일, 5-bit shift, 포화는 하지 않았다.

## 결과

| 특징 | 학습 | 검증 | 검증 혼동행렬 |
|---|---|---|---|
| `rms` | 240/240 | 120/120 | `[[60,0],[0,60]]` |
| `band1` (bin 1 ~ 6) | 240/240 | 120/120 | `[[60,0],[0,60]]` |
| `band2` (bin 7 ~ 12) | 187/240 | 104/120 | `[[51,9],[7,53]]` |
| `band3` (bin 13 ~ 20) | 240/240 | 120/120 | `[[60,0],[0,60]]` |
| `band4` (bin 21 ~ 31) | 217/240 | 108/120 | `[[57,3],[9,51]]` |
| (비교) INT8 MLP | — | 118/120 | `[[58,2],[0,60]]` |

- 혼동행렬의 행은 실제 라벨(정상, 이상), 열은 예측이다.
- INT8 MLP 값은 [실측 데이터 문서](https://github.com/dlgus0630/Project07_VibrationNPU/blob/v1.0/docs/REAL_DATASET.md)의 2026-09-14 결과다.
- 다섯 특징 모두 "값이 크면 이상"으로 정해졌다. 임계값은 [result.txt](result.txt)에 있다.

보조 출력은 bin마다 이상 class 평균 크기가 정상 class의 몇 배인지 보여 준다.

- 가장 크게 늘어난 bin은 bin 4(학습 6.97배, 검증 9.53배)와 bin 20(7.33배, 7.76배)이다.
- bin 3 ~ 5와 bin 20을 뺀 나머지 bin은 0.71 ~ 2.64배다.
- bin 4는 대역 1, bin 20은 대역 3에 들어 있다. 두 대역이 검증 120/120인 대역이다.

## 해석

- 같은 run 분할에서 RMS 임계값 하나가 검증 120/120으로 INT8 MLP(118/120)보다 높다.
- 이 과제는 신경망 없이도 풀린다. v1 분류기는 FPGA 추론 경로를 끝까지 보이기 위한 시연이다.
- 두 class의 차이는 몇몇 bin에 몰려 있다(bin 4와 bin 20). 대역 2가 가장 약하게 나뉜다.
- 검증 run은 class마다 하나다. 이 결과도 같은 장치·같은 조건 안의 결과다.

## 표본화 주파수 (확인하지 않음)

bin을 Hz로 바꾸려면 표본화 주파수가 필요한데, 기록이 서로 다르다.

- `model/baseline/v1_dataset/dataset.json`과 수집 JSON은 `sample_rate_hz` 1000을 적는다.
- 2026-09-16 조사는 타이머 환산 오류를 고친 뒤 센서 간격이 약 4 ms(약 250 Hz)로 보고됐고, 그 전의 약 1 ms 값은 이 오류 때문이었다고 적는다([HANDOFF.md](https://github.com/dlgus0630/Project07_VibrationNPU/blob/v1.0/HANDOFF.md)의 "2026-09-16 분류 패턴 재현 시도" 절).
- 이 데이터셋(2026-09-14 수집)의 실제 표본화 주파수는 이번에 확인하지 않았다.

그래서 주입한 32 Hz 리플이 어느 bin에 해당하는지 이 문서에서는 정하지 않는다. 보조 출력의 `hz@250` 칸은 250 Hz로 환산한 참고값이다. 250 Hz라면 32 Hz는 bin 8(대역 2)이고, 이 bin의 비율은 1.63배(학습)와 1.84배(검증)다.

## 실행

저장소 루트에서 실행한다. 출력은 [result.txt](result.txt)와 같아야 한다.

```bash
python3 model/baseline/baseline_threshold.py model/baseline/v1_dataset
```

- Python 3 표준 라이브러리만 쓴다.

## run 하나씩 빼기 (run 간 편차)

[docs/requirements.md](../../docs/requirements.md) 3.3절 "run 간 편차"의 계산이다. `leave_one_run_out.py`가 위 특징 함수(`feature_columns`)와 `fit_threshold`, `confusion_matrix`를 그대로 쓴다.

- run 나누기 : samples·labels 파일에는 run 번호 열이 없다. 두 파일은 `dataset.json`의 `train_run_ids`(학습 파일)와 `validation_run_ids`(검증 파일) 순서대로 run마다 60창(`source_runs`의 `windows`)을 이어 붙인 것이라, 그 순서와 개수로 나눈다. 이렇게 나눈 여섯 run의 창 값은 v1.0 태그의 `measurements/final_50pct/<run>.csv`와 같음을 한 번 확인했다.
- (1) 여섯 run에서 하나를 빼고 나머지 300창으로 임계값과 방향을 다시 맞춘 뒤 뺀 run 60창을 평가한다. 특징마다 run별 정확도, 평균·최소·최대·모표준편차·표본 표준편차, 여섯 fold의 예측을 모은 balanced accuracy를 낸다. run 하나는 한 클래스만 담아 run 하나의 balanced accuracy는 정의되지 않는다.
- (2) 끝번호가 같은 정상·이상 run 두 개(01, 02, 03)를 함께 빼고 나머지 240창으로 맞춘 뒤 뺀 120창을 평가한다. 끝번호 03을 빼면 위 학습·검증 분할과 같다.
- 특징은 위 특징 함수의 다섯 개(`rms`, `band1` ~ `band4`)다.

| 특징 | (1) run별 정확도 (%) | (1) 표본 표준편차 (%p) | (1) 모은 balanced accuracy (%) | (2) 01, 02, 03 (%) |
|---|---|---|---|---|
| `rms`, `band1`, `band3` | 모두 100 | 0 | 100 | 모두 100 |
| `band2` | 70.000, 76.667, 85.000, 68.333, 81.667, 68.333 (normal 01 ~ 03, fault 01 ~ 03 순서) | 7.226 (모표준편차 6.597, 평균 75.000) | 75.000 | 72.500, 81.667, 86.667 |
| `band4` | 83.333, 78.333, 90.000, 81.667, 86.667, 85.000 (같은 순서) | 4.048 (모표준편차 3.696, 평균 84.167) | 84.167 | 84.167, 92.500, 90.000 |

```bash
python3 -B model/baseline/leave_one_run_out.py
python3 -B -m unittest discover -s model/baseline -p 'test_*.py' -v
```

- 표는 stdout에 쓴다. fold마다 맞춘 임계값과 뺀 창의 혼동행렬도 함께 쓴다.
- 다른 데이터셋 폴더는 첫 인수로 준다. 나눈 창 수의 합이 파일과 다르거나 run 구간의 라벨이 condition과 다르면 "멈춤 : …"과 종료 코드 2로 끝낸다.
- 시험 `test_leave_one_run_out.py`는 위 값을 손으로 적어 확인한다.

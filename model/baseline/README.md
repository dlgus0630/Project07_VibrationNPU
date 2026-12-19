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

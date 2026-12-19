#!/usr/bin/env python3
"""특징값 하나와 임계값 하나로 만든 단순 기준선 분류기.

실행 (저장소 루트에서) :
    python3 model/baseline/baseline_threshold.py model/baseline/v1_dataset

읽는 파일 : train_samples.csv, train_labels.csv, val_samples.csv, val_labels.csv
    - samples 파일은 한 줄에 창 하나(샘플 64개)다.
    - labels 파일은 한 줄에 라벨 하나다. 0은 정상, 1은 주입 이상이다.

방법 :
    - 특징마다 학습 데이터만 보고 임계값과 방향을 정한다.
    - 정한 임계값과 방향을 검증 데이터에 그대로 쓴다.

특징 (실수 계산이다. RTL의 정수 스케일·포화는 하지 않는다) :
    - rms   : 창마다 평균을 뺀 RMS
    - band1 : 64점 DFT bin 1 ~ 6의 |Re| + |Im| 합
    - band2 : bin 7 ~ 12의 합
    - band3 : bin 13 ~ 20의 합
    - band4 : bin 21 ~ 31의 합
    - 대역의 bin 범위는 RTL(https://github.com/dlgus0630/Project07_VibrationNPU/blob/v1.0/fourier/vhdl/fft64_features_fsm.vhd)과 같다.

보조 출력 : bin마다 이상 class 평균 크기가 정상 class의 몇 배인지 학습·검증 따로 적는다.

표준 라이브러리만 쓴다.
"""
import csv
import hashlib
import math
import sys
from pathlib import Path


# ---------------------------------------------------------------------------
# 파일 읽기
# ---------------------------------------------------------------------------

def read_windows(path):
    """samples 파일을 읽어 창 목록을 돌려준다. 창 하나는 정수 64개다."""
    windows = []
    with open(path, newline='') as handle:
        for row in csv.reader(handle):
            if not row:
                continue
            window = []
            for text in row:
                window.append(int(text))
            windows.append(window)
    return windows


def read_labels(path):
    """labels 파일을 읽어 라벨 목록을 돌려준다."""
    labels = []
    with open(path, newline='') as handle:
        for row in csv.reader(handle):
            if not row:
                continue
            labels.append(int(row[0]))
    return labels


def file_sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


# ---------------------------------------------------------------------------
# 특징 계산
# ---------------------------------------------------------------------------

def window_rms(window):
    """창의 평균을 뺀 뒤 RMS를 구한다."""
    count = len(window)
    mean = sum(window) / count
    square_sum = 0.0
    for value in window:
        square_sum += (value - mean) ** 2
    return math.sqrt(square_sum / count)


def dft_magnitudes(window):
    """bin 0 ~ 31의 |Re| + |Im|을 구한다. 정의대로 계산하는 DFT다."""
    count = len(window)
    magnitudes = []
    for k in range(count // 2):
        real_part = 0.0
        imag_part = 0.0
        for t in range(count):
            angle = 2.0 * math.pi * k * t / count
            real_part += window[t] * math.cos(angle)
            imag_part -= window[t] * math.sin(angle)
        magnitudes.append(abs(real_part) + abs(imag_part))
    return magnitudes


def band_sum(magnitudes, first_bin, last_bin):
    """first_bin부터 last_bin까지(양 끝 포함) 크기를 더한다."""
    total = 0.0
    for k in range(first_bin, last_bin + 1):
        total += magnitudes[k]
    return total


def feature_columns(windows):
    """창 목록에서 특징 다섯 개를 열로 모아 돌려준다."""
    rms_values = []
    band1_values = []
    band2_values = []
    band3_values = []
    band4_values = []
    for window in windows:
        magnitudes = dft_magnitudes(window)
        rms_values.append(window_rms(window))
        band1_values.append(band_sum(magnitudes, 1, 6))
        band2_values.append(band_sum(magnitudes, 7, 12))
        band3_values.append(band_sum(magnitudes, 13, 20))
        band4_values.append(band_sum(magnitudes, 21, 31))
    return rms_values, band1_values, band2_values, band3_values, band4_values


# ---------------------------------------------------------------------------
# 임계값 분류
# ---------------------------------------------------------------------------

# 방향
#   HIGH_IS_ABNORMAL : 값이 임계값보다 크면 이상(1)으로 본다.
#   LOW_IS_ABNORMAL  : 값이 임계값보다 작으면 이상(1)으로 본다.
HIGH_IS_ABNORMAL = 'high'
LOW_IS_ABNORMAL = 'low'


def predict(value, threshold, direction):
    if direction == HIGH_IS_ABNORMAL:
        if value > threshold:
            return 1
        return 0
    if value < threshold:
        return 1
    return 0


def count_correct(values, labels, threshold, direction):
    correct = 0
    for value, label in zip(values, labels):
        if predict(value, threshold, direction) == label:
            correct += 1
    return correct


def fit_threshold(values, labels):
    """학습 데이터에서 맞힌 수가 가장 많은 임계값과 방향을 고른다.

    - 후보 임계값은 정렬한 서로 다른 값 사이의 가운데 점이다.
    - 맞힌 수가 같으면 먼저 찾은 것(작은 임계값, 같은 임계값에서는 high 방향)을 남긴다.
    """
    sorted_values = sorted(set(values))
    best_correct = -1
    best_threshold = None
    best_direction = None
    for index in range(len(sorted_values) - 1):
        threshold = (sorted_values[index] + sorted_values[index + 1]) / 2.0

        correct_high = count_correct(values, labels, threshold, HIGH_IS_ABNORMAL)
        if correct_high > best_correct:
            best_correct = correct_high
            best_threshold = threshold
            best_direction = HIGH_IS_ABNORMAL

        correct_low = count_correct(values, labels, threshold, LOW_IS_ABNORMAL)
        if correct_low > best_correct:
            best_correct = correct_low
            best_threshold = threshold
            best_direction = LOW_IS_ABNORMAL
    return best_correct, best_threshold, best_direction


def confusion_matrix(values, labels, threshold, direction):
    """[[정상→정상, 정상→이상], [이상→정상, 이상→이상]] 순서로 센다. 행이 실제 라벨이다."""
    normal_as_normal = 0
    normal_as_abnormal = 0
    abnormal_as_normal = 0
    abnormal_as_abnormal = 0
    for value, label in zip(values, labels):
        predicted = predict(value, threshold, direction)
        if label == 0 and predicted == 0:
            normal_as_normal += 1
        elif label == 0 and predicted == 1:
            normal_as_abnormal += 1
        elif label == 1 and predicted == 0:
            abnormal_as_normal += 1
        else:
            abnormal_as_abnormal += 1
    return normal_as_normal, normal_as_abnormal, abnormal_as_normal, abnormal_as_abnormal


def report_feature(name, train_values, train_labels, val_values, val_labels):
    """특징 하나의 학습·검증 결과를 한 줄로 출력한다."""
    train_correct, threshold, direction = fit_threshold(train_values, train_labels)
    tn, fp, fn, tp = confusion_matrix(val_values, val_labels, threshold, direction)
    val_correct = tn + tp
    print(f'{name:6s} train {train_correct}/{len(train_labels)}  '
          f'val {val_correct}/{len(val_labels)}  '
          f'confusion [[{tn},{fp}],[{fn},{tp}]]  '
          f'threshold {threshold:.1f} abnormal_if {direction}')


# ---------------------------------------------------------------------------
# 보조 출력 : bin마다 이상 class가 정상보다 몇 배 큰가
# ---------------------------------------------------------------------------

def band_name(k):
    """bin이 속한 대역 이름. 경계는 RTL과 같다."""
    if k == 0:
        return '-'
    if k <= 6:
        return 'band1'
    if k <= 12:
        return 'band2'
    if k <= 20:
        return 'band3'
    return 'band4'


def class_mean_magnitudes(windows, labels):
    """class마다 bin 0 ~ 31의 |Re| + |Im| 평균을 구한다."""
    normal_sum = [0.0] * 32
    abnormal_sum = [0.0] * 32
    normal_count = 0
    abnormal_count = 0
    for window, label in zip(windows, labels):
        magnitudes = dft_magnitudes(window)
        if label == 0:
            normal_count += 1
            for k in range(32):
                normal_sum[k] += magnitudes[k]
        else:
            abnormal_count += 1
            for k in range(32):
                abnormal_sum[k] += magnitudes[k]
    normal_mean = []
    abnormal_mean = []
    for k in range(32):
        normal_mean.append(normal_sum[k] / normal_count)
        abnormal_mean.append(abnormal_sum[k] / abnormal_count)
    return normal_mean, abnormal_mean


def report_spectrum_ratio(train_windows, train_labels, val_windows, val_labels):
    """bin마다 (이상 평균) / (정상 평균)을 학습·검증 따로 출력한다.

    주파수 칸은 표본화 250 Hz로 환산한 값이다(bin k → k × 250 / 64 Hz).
    """
    train_normal, train_abnormal = class_mean_magnitudes(train_windows, train_labels)
    val_normal, val_abnormal = class_mean_magnitudes(val_windows, val_labels)
    print('class mean spectrum ratio (abnormal mean / normal mean of |Re| + |Im|)')
    print('bin  hz@250  band   train   val')
    for k in range(1, 32):
        frequency = k * 250.0 / 64.0
        train_ratio = train_abnormal[k] / train_normal[k]
        val_ratio = val_abnormal[k] / val_normal[k]
        print(f'{k:3d}  {frequency:6.1f}  {band_name(k):5s}  {train_ratio:5.2f}  {val_ratio:5.2f}')


# ---------------------------------------------------------------------------
# 실행
# ---------------------------------------------------------------------------

def main():
    if len(sys.argv) != 2:
        raise SystemExit('usage: baseline_threshold.py <dataset folder>')
    folder = Path(sys.argv[1])
    train_samples_path = folder / 'train_samples.csv'
    train_labels_path = folder / 'train_labels.csv'
    val_samples_path = folder / 'val_samples.csv'
    val_labels_path = folder / 'val_labels.csv'

    train_windows = read_windows(train_samples_path)
    train_labels = read_labels(train_labels_path)
    val_windows = read_windows(val_samples_path)
    val_labels = read_labels(val_labels_path)

    if len(train_windows) != len(train_labels):
        raise SystemExit('train samples and labels differ in count')
    if len(val_windows) != len(val_labels):
        raise SystemExit('validation samples and labels differ in count')

    print('input sha256')
    print(f'  train_samples.csv {file_sha256(train_samples_path)}')
    print(f'  train_labels.csv  {file_sha256(train_labels_path)}')
    print(f'  val_samples.csv   {file_sha256(val_samples_path)}')
    print(f'  val_labels.csv    {file_sha256(val_labels_path)}')
    print(f'train {len(train_windows)} windows (normal {train_labels.count(0)}, abnormal {train_labels.count(1)}), '
          f'val {len(val_windows)} windows (normal {val_labels.count(0)}, abnormal {val_labels.count(1)}), '
          f'{len(train_windows[0])} samples per window')

    train_rms, train_band1, train_band2, train_band3, train_band4 = feature_columns(train_windows)
    val_rms, val_band1, val_band2, val_band3, val_band4 = feature_columns(val_windows)

    report_feature('rms', train_rms, train_labels, val_rms, val_labels)
    report_feature('band1', train_band1, train_labels, val_band1, val_labels)
    report_feature('band2', train_band2, train_labels, val_band2, val_labels)
    report_feature('band3', train_band3, train_labels, val_band3, val_labels)
    report_feature('band4', train_band4, train_labels, val_band4, val_labels)

    print()
    report_spectrum_ratio(train_windows, train_labels, val_windows, val_labels)


if __name__ == '__main__':
    main()

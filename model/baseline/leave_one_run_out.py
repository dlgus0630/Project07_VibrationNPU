#!/usr/bin/env python3
"""run 하나씩 빼기 : 단일 임계값 기준선의 run 간 편차 (docs/requirements.md 3.3절 "run 간 편차").

실행 (저장소 루트에서) :
    python3 -B model/baseline/leave_one_run_out.py [데이터셋 폴더]
    데이터셋 폴더를 주지 않으면 model/baseline/v1_dataset을 읽는다.

읽는 파일 : dataset.json, train_samples.csv, train_labels.csv, val_samples.csv, val_labels.csv
    - samples·labels 파일에는 run 번호 열이 없다. 파일은 dataset.json의 train_run_ids(학습 파일)와
      validation_run_ids(검증 파일) 순서대로 run마다 창 windows개(source_runs)를 이어 붙인 것이라,
      그 순서와 개수로 run마다 나눈다. 나눈 창 수의 합이 파일의 창 수와 다르거나,
      run 하나 안의 라벨이 그 run의 condition과 다르면 멈춘다.

방법 : baseline_threshold.py의 feature_columns, fit_threshold, confusion_matrix를 그대로 쓴다.
    (1) run 하나를 빼고 나머지 run의 창으로 임계값과 방향을 다시 맞춘 뒤, 뺀 run의 창을 평가한다 (run 수만큼).
        특징마다 run별 정확도, 평균·최소·최대·모표준편차·표본 표준편차, 모든 fold의 예측을 모은 balanced accuracy.
        run 하나는 한 클래스만 담아 run 하나의 balanced accuracy는 정의되지 않는다. 그래서 모아서 한 번 계산한다.
    (2) 끝번호(run 번호의 마지막 '_' 뒤)가 같은 정상 run과 이상 run 두 개를 함께 빼고 같은 방법으로 평가한다.
        끝번호 03을 빼면 baseline_threshold.py의 학습·검증 분할과 같다.

특징 : baseline_threshold.py의 다섯 특징 rms, band1(bin 1 ~ 6), band2(bin 7 ~ 12), band3(bin 13 ~ 20), band4(bin 21 ~ 31).
표준 라이브러리만 쓴다.
"""
from dataclasses import dataclass
from pathlib import Path
import json
import statistics
import sys
import unicodedata

from baseline_threshold import (
    confusion_matrix,
    feature_columns,
    file_sha256,
    fit_threshold,
    read_labels,
    read_windows,
)


FEATURE_NAMES = ('rms', 'band1', 'band2', 'band3', 'band4')

DEFAULT_DATASET = Path(__file__).resolve().parent / 'v1_dataset'


# ---------------------------------------------------------------------------
# run 나누기
# ---------------------------------------------------------------------------

@dataclass
class Run:
    """run 하나 : 번호, 라벨(0 정상, 1 이상), 창 목록, 특징 이름마다의 값 목록."""
    run_id: str
    label: int
    windows: list
    features: dict


def split_by_runs(windows, labels, run_ids, windows_per_run, label_per_run, file_name):
    """이어 붙인 창과 라벨을 run_ids 순서대로 run마다 나눠 {run 번호: 창 목록}을 돌려준다."""
    expected_total = 0
    for run_id in run_ids:
        expected_total += windows_per_run[run_id]
    if expected_total != len(windows) or expected_total != len(labels):
        raise ValueError(f'{file_name} : 창 {len(windows)}개, 라벨 {len(labels)}개인데 '
                         f'dataset.json의 run 창 수 합은 {expected_total}이다')
    result = {}
    start = 0
    for run_id in run_ids:
        end = start + windows_per_run[run_id]
        for label in labels[start:end]:
            if label != label_per_run[run_id]:
                raise ValueError(f'{file_name} : {run_id} 구간에 라벨 {label}이 있다 '
                                 f'(condition의 라벨은 {label_per_run[run_id]})')
        result[run_id] = windows[start:end]
        start = end
    return result


def load_runs(folder):
    """데이터셋 폴더를 읽어 source_runs 순서의 Run 목록을 돌려준다. 특징도 여기서 계산한다."""
    folder = Path(folder)
    with open(folder / 'dataset.json', encoding='utf-8') as handle:
        description = json.load(handle)
    windows_per_run = {}
    label_per_run = {}
    for source in description['source_runs']:
        windows_per_run[source['run_id']] = source['windows']
        label_per_run[source['run_id']] = description['label_map'][source['condition']]

    train_windows = read_windows(folder / 'train_samples.csv')
    train_labels = read_labels(folder / 'train_labels.csv')
    val_windows = read_windows(folder / 'val_samples.csv')
    val_labels = read_labels(folder / 'val_labels.csv')

    windows_by_run = split_by_runs(train_windows, train_labels, description['train_run_ids'],
                                   windows_per_run, label_per_run, 'train')
    val_by_run = split_by_runs(val_windows, val_labels, description['validation_run_ids'],
                               windows_per_run, label_per_run, 'val')
    for run_id in val_by_run:
        if run_id in windows_by_run:
            raise ValueError(f'{run_id}가 학습 파일과 검증 파일에 모두 있다')
        windows_by_run[run_id] = val_by_run[run_id]

    runs = []
    for source in description['source_runs']:
        run_id = source['run_id']
        if run_id not in windows_by_run:
            raise ValueError(f'{run_id}가 학습 파일에도 검증 파일에도 없다')
        run_windows = windows_by_run[run_id]
        rms, band1, band2, band3, band4 = feature_columns(run_windows)
        features = {'rms': rms, 'band1': band1, 'band2': band2, 'band3': band3, 'band4': band4}
        runs.append(Run(run_id=run_id, label=label_per_run[run_id], windows=run_windows, features=features))
    return runs


def run_suffix(run_id):
    """run 번호의 끝번호 : 마지막 '_' 뒤 (normal_50_01 → 01)."""
    return run_id.rsplit('_', 1)[1]


def suffix_pairs(runs):
    """끝번호가 같은 정상 run과 이상 run의 짝 [(끝번호, 정상 run 번호, 이상 run 번호)]. 끝번호 순서."""
    normal_by_suffix = {}
    abnormal_by_suffix = {}
    for run in runs:
        if run.label == 0:
            normal_by_suffix[run_suffix(run.run_id)] = run.run_id
        else:
            abnormal_by_suffix[run_suffix(run.run_id)] = run.run_id
    if sorted(normal_by_suffix) != sorted(abnormal_by_suffix):
        raise ValueError(f'정상 run 끝번호 {sorted(normal_by_suffix)}와 이상 run 끝번호 '
                         f'{sorted(abnormal_by_suffix)}가 짝지어지지 않는다')
    pairs = []
    for suffix in sorted(normal_by_suffix):
        pairs.append((suffix, normal_by_suffix[suffix], abnormal_by_suffix[suffix]))
    return pairs


# ---------------------------------------------------------------------------
# fold 평가
# ---------------------------------------------------------------------------

@dataclass
class FoldResult:
    """fold 하나 : 뺀 run, 남은 창 수, 맞춘 임계값과 방향, 뺀 창의 혼동행렬."""
    held_out: tuple
    train_count: int
    threshold: float
    direction: str
    normal_as_normal: int
    normal_as_abnormal: int
    abnormal_as_normal: int
    abnormal_as_abnormal: int

    def correct(self):
        return self.normal_as_normal + self.abnormal_as_abnormal

    def count(self):
        return (self.normal_as_normal + self.normal_as_abnormal
                + self.abnormal_as_normal + self.abnormal_as_abnormal)

    def accuracy_percent(self):
        return 100.0 * self.correct() / self.count()


def evaluate_fold(runs, feature_name, held_out_ids):
    """held_out_ids의 run을 빼고 나머지로 임계값을 맞춘 뒤 뺀 run의 창을 평가한다."""
    train_values = []
    train_labels = []
    test_values = []
    test_labels = []
    for run in runs:
        values = run.features[feature_name]
        if run.run_id in held_out_ids:
            test_values.extend(values)
            test_labels.extend([run.label] * len(values))
        else:
            train_values.extend(values)
            train_labels.extend([run.label] * len(values))
    train_correct, threshold, direction = fit_threshold(train_values, train_labels)
    tn, fp, fn, tp = confusion_matrix(test_values, test_labels, threshold, direction)
    return FoldResult(
        held_out=tuple(held_out_ids),
        train_count=len(train_values),
        threshold=threshold,
        direction=direction,
        normal_as_normal=tn,
        normal_as_abnormal=fp,
        abnormal_as_normal=fn,
        abnormal_as_abnormal=tp,
    )


@dataclass
class SingleRunSummary:
    """(1)의 요약 : run별 정확도의 평균·최소·최대·모표준편차·표본 표준편차, 모은 balanced accuracy (모두 %)."""
    mean: float
    minimum: float
    maximum: float
    population_stdev: float
    sample_stdev: float
    pooled_balanced_accuracy: float


def summarize_single_runs(folds):
    """run 하나씩 뺀 fold 목록을 요약한다. balanced accuracy는 모든 fold의 혼동행렬을 더해 한 번 계산한다."""
    accuracies = []
    normal_as_normal = 0
    normal_as_abnormal = 0
    abnormal_as_normal = 0
    abnormal_as_abnormal = 0
    for fold in folds:
        accuracies.append(fold.accuracy_percent())
        normal_as_normal += fold.normal_as_normal
        normal_as_abnormal += fold.normal_as_abnormal
        abnormal_as_normal += fold.abnormal_as_normal
        abnormal_as_abnormal += fold.abnormal_as_abnormal
    normal_recall = normal_as_normal / (normal_as_normal + normal_as_abnormal)
    abnormal_recall = abnormal_as_abnormal / (abnormal_as_normal + abnormal_as_abnormal)
    return SingleRunSummary(
        mean=statistics.fmean(accuracies),
        minimum=min(accuracies),
        maximum=max(accuracies),
        population_stdev=statistics.pstdev(accuracies),
        sample_stdev=statistics.stdev(accuracies),
        pooled_balanced_accuracy=100.0 * (normal_recall + abnormal_recall) / 2.0,
    )


@dataclass
class FeatureResult:
    """특징 하나의 결과 : (1) run 순서의 fold 목록과 요약, (2) 끝번호 순서의 (끝번호, fold) 목록."""
    name: str
    single_folds: list
    single_summary: SingleRunSummary
    pair_folds: list


def evaluate_feature(runs, feature_name):
    """특징 하나로 (1)과 (2)를 모두 계산한다."""
    single_folds = []
    for run in runs:
        single_folds.append(evaluate_fold(runs, feature_name, [run.run_id]))
    pair_folds = []
    for suffix, normal_id, abnormal_id in suffix_pairs(runs):
        pair_folds.append((suffix, evaluate_fold(runs, feature_name, [normal_id, abnormal_id])))
    return FeatureResult(
        name=feature_name,
        single_folds=single_folds,
        single_summary=summarize_single_runs(single_folds),
        pair_folds=pair_folds,
    )


def evaluate_dataset(folder):
    """데이터셋 폴더를 읽어 (Run 목록, {특징 이름: FeatureResult})를 돌려준다."""
    runs = load_runs(folder)
    results = {}
    for feature_name in FEATURE_NAMES:
        results[feature_name] = evaluate_feature(runs, feature_name)
    return runs, results


# ---------------------------------------------------------------------------
# 출력
# ---------------------------------------------------------------------------

def pad_right(text, width):
    """화면 폭 width칸이 되게 오른쪽에 빈칸을 붙인다. 한글처럼 넓은 글자는 두 칸으로 센다."""
    shown = 0
    for character in text:
        if unicodedata.east_asian_width(character) in ('W', 'F'):
            shown += 2
        else:
            shown += 1
    return text + ' ' * max(0, width - shown)


def table_row(label, values):
    """첫 칸 label과 특징마다의 값(소수 셋째 자리)을 한 줄로."""
    line = pad_right(label, 24)
    for value in values:
        line += f' {value:9.3f}'
    return line


def table_header(first):
    line = pad_right(first, 24)
    for feature_name in FEATURE_NAMES:
        line += f' {feature_name:>9s}'
    return line


def print_report(folder, runs, results):
    print('입력 sha256')
    for file_name in ('dataset.json', 'train_samples.csv', 'train_labels.csv', 'val_samples.csv', 'val_labels.csv'):
        print(f'  {file_name:18s} {file_sha256(Path(folder) / file_name)}')
    print('run (라벨 0 정상, 1 이상)')
    for run in runs:
        print(f'  {run.run_id:18s} 라벨 {run.label}  창 {len(run.windows)}  창마다 {len(run.windows[0])}점')
    print()

    first_feature = results[FEATURE_NAMES[0]]
    single_train = first_feature.single_folds[0].train_count
    single_test = first_feature.single_folds[0].count()
    print(f'(1) run 하나를 빼고 나머지 {single_train}창으로 임계값을 맞춘 뒤 뺀 run {single_test}창의 정확도 (%)')
    print(table_header('뺀 run'))
    for index in range(len(runs)):
        values = []
        for feature_name in FEATURE_NAMES:
            values.append(results[feature_name].single_folds[index].accuracy_percent())
        print(table_row(runs[index].run_id, values))
    summary_rows = (
        ('평균', 'mean'),
        ('최소', 'minimum'),
        ('최대', 'maximum'),
        ('모표준편차', 'population_stdev'),
        ('표본 표준편차', 'sample_stdev'),
        ('모은 balanced accuracy', 'pooled_balanced_accuracy'),
    )
    for label, field in summary_rows:
        values = []
        for feature_name in FEATURE_NAMES:
            values.append(getattr(results[feature_name].single_summary, field))
        print(table_row(label, values))
    print()

    pair_train = first_feature.pair_folds[0][1].train_count
    pair_test = first_feature.pair_folds[0][1].count()
    print(f'(2) 끝번호가 같은 정상·이상 run 두 개를 빼고 나머지 {pair_train}창으로 맞춘 뒤 뺀 {pair_test}창의 정확도 (%)')
    print(table_header('뺀 run 끝번호'))
    for index in range(len(first_feature.pair_folds)):
        suffix = first_feature.pair_folds[index][0]
        values = []
        for feature_name in FEATURE_NAMES:
            values.append(results[feature_name].pair_folds[index][1].accuracy_percent())
        print(table_row(suffix, values))
    print()

    print('fold마다 맞춘 임계값과 뺀 창의 혼동행렬 [[정상→정상, 정상→이상], [이상→정상, 이상→이상]]')
    print(pad_right('특징', 6) + ' ' + pad_right('뺀 run', 32) + '     맞힘     임계값 방향  혼동행렬')
    for feature_name in FEATURE_NAMES:
        folds = list(results[feature_name].single_folds)
        for suffix, fold in results[feature_name].pair_folds:
            folds.append(fold)
        for fold in folds:
            held_out = ', '.join(fold.held_out)
            matrix = (f'[[{fold.normal_as_normal},{fold.normal_as_abnormal}],'
                      f'[{fold.abnormal_as_normal},{fold.abnormal_as_abnormal}]]')
            correct = f'{fold.correct()}/{fold.count()}'
            print(f'{feature_name:6s} {held_out:32s} {correct:>8s} {fold.threshold:10.1f} {fold.direction:4s}  {matrix}')


def main():
    if len(sys.argv) > 2:
        print('usage: leave_one_run_out.py [데이터셋 폴더]', file=sys.stderr)
        return 2
    folder = DEFAULT_DATASET
    if len(sys.argv) == 2:
        folder = Path(sys.argv[1])
    try:
        runs, results = evaluate_dataset(folder)
    except ValueError as error:
        print(f'멈춤 : {error}', file=sys.stderr)
        return 2
    print_report(folder, runs, results)
    return 0


if __name__ == '__main__':
    sys.exit(main())

#!/usr/bin/env python3
"""성능 모델 예측 명령줄 : 모델 JSON과 하드웨어 JSON, PE 수 목록으로 예측 표를 쓴다.

실행 (저장소 루트에서. 모든 인수가 필수이고 기본값이 없다) :
    python3 -B model/perf/predict.py --model <모델 JSON> [--model <모델 JSON> ...] --hardware <하드웨어 JSON>
        --pe-counts <쉼표로 나눈 PE 수 목록> --access-diff-percent <데이터 흐름 판정 기준 %> --out build/perf/<이름>

--out 폴더가 이미 있고 비어 있지 않으면 쓰지 않고 종료 코드 2로 멈춘다. 생성물은 build/ 아래에 두고 커밋하지 않는다.
같은 입력이면 같은 파일이 나온다(시각, 임의 값을 쓰지 않는다). 파일 형식은 README.md 4절이다.
"""
from dataclasses import replace
from pathlib import Path
import argparse
import hashlib
import shlex
import sys

from cycle_model import MODEL_VERSION, predict_inference, predict_layer
from dataflow import compare_dataflows
from hardware import GAP_MODES_IN_ORDER, hardware_for_pe_count, load_hardware_file
from latency import latency_for
from model_json import load_model_file
from report import (
    LAYER_CSV_HEADERS,
    ROOFLINE_HEADERS,
    SUMMARY_HEADERS,
    DATAFLOW_CSV_HEADERS,
    GAP_HEADERS,
    RunResult,
    csv_text,
    dataflow_csv_rows,
    dataflow_markdown,
    gap_markdown,
    gap_rows,
    layer_csv_rows,
    layers_markdown,
    roofline_markdown,
    roofline_rows,
    summary_markdown,
    summary_rows,
)
from roofline import roofline_points
from shapes import KIND_GAP


def parse_pe_counts(text):
    """'2,4,8' 꼴을 정수 목록으로. 1 이상이어야 하고 같은 값이 두 번 나오면 거부한다."""
    counts = []
    for piece in text.split(','):
        value = int(piece.strip())
        if value < 1:
            raise ValueError(f'PE 수 {value} : 1 이상이어야 한다')
        if value in counts:
            raise ValueError(f'PE 수 {value}가 두 번 나온다')
        counts.append(value)
    return counts


def gap_mode_predictions(model, hw):
    """GAP 층마다 세 처리 방식을 모두 계산한다 (CA14 비교용). 다른 parameter는 그대로 둔다."""
    rows = []
    for index in range(len(model.specs)):
        spec = model.specs[index]
        if spec.kind != KIND_GAP:
            continue
        for mode in GAP_MODES_IN_ORDER:
            mode_hw = replace(hw, gap_mode=mode)
            rows.append((index, mode, predict_layer(index, spec, mode_hw)))
    return tuple(rows)


def run_one(model, hardware_file, pe_count, threshold_percent):
    """모델 하나, PE 수 하나의 예측 묶음을 만든다."""
    hw = hardware_for_pe_count(hardware_file, pe_count)
    inference = predict_inference(list(model.specs), hw)
    return RunResult(
        model=model,
        hw=hw,
        acc_width_bits=hardware_file.acc_width_bits,
        inference=inference,
        latency=latency_for(model.latency, inference.t_c_us),
        roofline=tuple(roofline_points(inference)),
        dataflow=compare_dataflows(list(model.specs), hw, threshold_percent),
        gap_modes=gap_mode_predictions(model, hw),
    )


def sha256_of(path):
    """파일의 SHA-256 16진수."""
    digest = hashlib.sha256()
    with open(path, 'rb') as handle:
        digest.update(handle.read())
    return digest.hexdigest()


def write_text(path, text):
    """UTF-8, 줄 끝 \\n으로 쓴다."""
    with open(path, 'w', encoding='utf-8', newline='\n') as handle:
        handle.write(text)


def generator_text(argv, model_paths, hardware_path):
    """generator.txt : 실행 명령, 예측 판, 입력 파일의 SHA-256."""
    lines = [
        'python3 -B model/perf/predict.py ' + shlex.join(argv),
        f'성능 모델 판 : {MODEL_VERSION}',
        '입력 파일 SHA-256 :',
    ]
    for path in model_paths:
        lines.append(f'{sha256_of(path)}  {path}')
    lines.append(f'{sha256_of(hardware_path)}  {hardware_path}')
    return '\n'.join(lines) + '\n'


def write_outputs(out_dir, results, argv, model_paths, hardware_path):
    """예측 파일을 모두 쓴다."""
    write_text(out_dir / 'layers.md', layers_markdown(results))
    write_text(out_dir / 'layers.csv', csv_text(LAYER_CSV_HEADERS, layer_csv_rows(results)))
    write_text(out_dir / 'summary.md', summary_markdown(results))
    write_text(out_dir / 'summary.csv', csv_text(SUMMARY_HEADERS, summary_rows(results)))
    write_text(out_dir / 'roofline.md', roofline_markdown(results))
    write_text(out_dir / 'roofline.csv', csv_text(ROOFLINE_HEADERS, roofline_rows(results)))
    write_text(out_dir / 'dataflow.md', dataflow_markdown(results))
    write_text(out_dir / 'dataflow.csv', csv_text(DATAFLOW_CSV_HEADERS, dataflow_csv_rows(results)))
    write_text(out_dir / 'gap_modes.md', gap_markdown(results))
    write_text(out_dir / 'gap_modes.csv', csv_text(GAP_HEADERS, gap_rows(results)))
    write_text(out_dir / 'generator.txt', generator_text(argv, model_paths, hardware_path))


def main():
    parser = argparse.ArgumentParser(description='성능 모델 예측 (모든 인수 필수)')
    parser.add_argument('--model', required=True, action='append', help='모델 JSON 파일. 여러 번 줄 수 있다')
    parser.add_argument('--hardware', required=True, help='하드웨어 JSON 파일')
    parser.add_argument('--pe-counts', required=True, help='쉼표로 나눈 PE 수 목록')
    parser.add_argument('--access-diff-percent', required=True, type=float,
                        help='데이터 흐름 판정 기준 % (CA1의 다시 열 조건)')
    parser.add_argument('--out', required=True, help='출력 폴더 (없거나 비어 있어야 한다)')
    args = parser.parse_args()

    out_dir = Path(args.out)
    if out_dir.exists() and any(out_dir.iterdir()):
        print(f'멈춤 : {out_dir}가 비어 있지 않다. 다른 폴더를 주거나 비운 뒤 다시 부른다', file=sys.stderr)
        return 2
    try:
        pe_counts = parse_pe_counts(args.pe_counts)
        hardware_file = load_hardware_file(args.hardware)
        models = []
        names = []
        for path in args.model:
            model = load_model_file(path)
            if model.name in names:
                raise ValueError(f'모델 이름 {model.name}가 두 파일에 있다. 표에서 구별하도록 이름을 다르게 한다')
            names.append(model.name)
            models.append(model)
        results = []
        for model in models:
            for pe_count in pe_counts:
                results.append(run_one(model, hardware_file, pe_count, args.access_diff_percent))
    except (OSError, ValueError) as error:
        print(f'입력 오류 : {error}', file=sys.stderr)
        return 1

    out_dir.mkdir(parents=True, exist_ok=True)
    write_outputs(out_dir, results, sys.argv[1:], args.model, args.hardware)
    print(f'모델 {len(models)}개 × PE 수 {len(pe_counts)}개의 예측을 {out_dir}에 썼다')
    return 0


if __name__ == '__main__':
    sys.exit(main())

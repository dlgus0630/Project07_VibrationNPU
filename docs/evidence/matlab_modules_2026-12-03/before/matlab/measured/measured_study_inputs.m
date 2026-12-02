function provenance = measured_study_inputs(projectRoot, dataset, motorRecords)
    % SHA-256은 파일 바이트의 지문이다. 동일 파일임을 추적하며 측정 정확도를 보증하지는 않는다.
    paths = {'data/dataset_source.json', 'data/model.json', 'data/train_samples.csv', ...
             'data/train_labels.csv', 'data/val_samples.csv', 'data/val_labels.csv'};
    % 입력뿐 아니라 계산에 사용하는 MATLAB 구현도 묶어 과거 결과와 새 코드를 구분한다.
    sources = {'RUN_MEASURED_STUDY.m', 'RUN_VIBRATION_FRAME.m', ...
               'matlab/fft64_fixed.m', 'matlab/band_features_fixed.m', ...
               'matlab/npu_layer_script.m', 'matlab/npu_int8.m', 'matlab/npu_hidden_layer.m', 'matlab/npu_output_layer.m', ...
               'matlab/infer_vibration_frame.m', 'matlab/infer_vibration_frames.m', ...
               'matlab/fourier_fft_sl.m', 'matlab/fourier_features_sl.m'};
    listed = dir(fullfile(projectRoot, 'matlab', 'measured', '*.m'));
    for itemIndex = 1:numel(listed)
        sources{end + 1} = ['matlab/measured/' listed(itemIndex).name];
    end %#ok<AGROW>
    paths = [paths, sources];
    references = {'reports/measured_offline/measured_reference.json', ...
                  'reports/measured_offline/measured_reference_frames.csv'};
    for itemIndex = 1:numel(references)
        if isfile(fullfile(projectRoot, references{itemIndex}))
            paths{end + 1} = references{itemIndex};
        end %#ok<AGROW>
    end
    for itemIndex = 1:numel(dataset.runs)
        recordedRun = dataset.runs(itemIndex);
        paths = [paths, {['measurements/final_50pct/' recordedRun.run_id '.csv'], ...
                         ['measurements/final_50pct/' recordedRun.run_id '.json']}]; %#ok<AGROW>
    end
    for itemIndex = 1:numel(motorRecords)
        paths{end + 1} = motorRecords(itemIndex).source_file;
    end %#ok<AGROW>
    provenance = struct('origin', 'RECORDED_HARDWARE_ONLY', 'matlab_sources', {sources}, 'files', struct([]));
    for itemIndex = 1:numel(paths)
        item = struct('file', paths{itemIndex}, 'sha256', measured_sha256(fullfile(projectRoot, paths{itemIndex})));
        if itemIndex == 1
            provenance.files = item;
        else
            provenance.files(itemIndex) = item;
        end
    end
end

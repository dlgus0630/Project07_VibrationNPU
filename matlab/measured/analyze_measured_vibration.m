function report = analyze_measured_vibration(dataset, outputFolder, visible)
    % 읽는 순서: 원본으로 정수 추론 → 진단용 진동 통계/PSD → 기존 정답 비교 → 그림/표 저장.
    % 입력 dataset: load_measured_vibration의 검증 결과, outdir: 저장 폴더, visible: 'on'/'off'.
    % 출력 report.runs(k): 실험별 결과, summary: 실험별 표, window_metrics: 프레임별 표입니다.
    % 원본 x는 [프레임 수 x 64] counts, features는 [프레임 수 x 4], logits는 [프레임 수 x 2]입니다.
    % ANALYZE_MEASURED_VIBRATION Analyze recorded frames without synthesizing data.
    % Inference uses the unmodified int16-range CSV counts, including DC.
    % Diagnostic PSD alone subtracts each frame mean and applies a periodic
    % Hann window. Its frequency grid uses the recorded NOMINAL 1000 Hz rate;
    % dt_us is retained and reported, not silently regularized/interpolated.
    % Frames are separated captures; a surface row is a frame, not an STFT hop.
    if nargin < 2 || isempty(outputFolder)
        outputFolder = fullfile(dataset.root, 'reports', 'measured_matlab');
    end
    if nargin < 3 || isempty(visible)
        visible = 'off';
    end
    assert(isfield(dataset, 'provenance_checked') && dataset.provenance_checked, ...
           'Measured:UncheckedInput', 'Load inputs with load_measured_vibration first.');
    assert(any(strcmp(visible, {'on', 'off'})), 'Measured:Visibility', ...
           'visible must be ''on'' or ''off''.');
    if ~isfolder(outputFolder)
        mkdir(outputFolder);
    end
    sampleRateHz = double(dataset.manifest.sample_rate_hz);
    results = struct([]);
    summary = table();
    windows = table();
    trainingConfusion = zeros(2, 2);
    validationConfusion = zeros(2, 2);
    for runIndex = 1:numel(dataset.runs)
        recordedRun = dataset.runs(runIndex);
        rawFrames = recordedRun.raw;
        frameCount = size(rawFrames, 1);
        %% 프레임별 정수 추론
        inference = infer_vibration_frames(rawFrames, dataset.model);
        features = inference.features;
        hidden = inference.hidden;
        logits = inference.logits;
        classes = inference.classes;
        fftReal = inference.fft_real;
        fftImag = inference.fft_imag;

        %% 진동·시간 품질과 진단 스펙트럼
        signals = analyze_recorded_frames(recordedRun, sampleRateHz);
        frequency = signals.frequency_hz;
        psd = signals.psd_counts2_per_hz;
        dc = signals.dc;
        acRMS = signals.ac_rms;
        rawRMS = signals.raw_rms;
        peakAC = signals.peak_ac;
        crest = signals.crest_factor;
        adcSaturation = signals.adc_saturation;
        peakFrequency = signals.peak_frequency;
        intervals = signals.intervals;
        meanDt = signals.mean_dt;
        stdDt = signals.std_dt;
        maxJitter = signals.max_jitter;
        frameDuration = signals.frame_duration;
        hostElapsed = signals.host_elapsed;
        frameGap = signals.frame_gap;

        %% 판정 비교와 원본 스키마의 표 구성
        featureSaturation = sum(features == 127, 2);
        hiddenSaturation = sum(hidden == 127, 2);
        logitSaturation = sum(logits == -128 | logits == 127, 2);
        truth = repmat(recordedRun.label, frameCount, 1);
        correct = classes == truth;
        confusion = accumarray([truth + 1 classes + 1], 1, [2 2]);
        % [주6] 혼동행렬은 행=기록된 정답, 열=예측입니다. 라벨 0/1에 1을 더해 MATLAB 인덱스로 씁니다.
        % 대각선은 맞힌 개수이며, 기존 학습/검증 실험을 나누어 기존 모델의 결과를 재현합니다.
        % 같은 실험의 프레임은 독립 표본이 아닐 수 있어 새 데이터의 성능으로 단정할 수 없습니다.
        if strcmp(recordedRun.split, 'train')
            trainingConfusion = trainingConfusion + confusion;
        else
            validationConfusion = validationConfusion + confusion;
        end
        metrics = table(repmat(string(recordedRun.run_id), frameCount, 1), ...
                        repmat(string(recordedRun.split), frameCount, 1), recordedRun.window_id, truth, classes, ...
                        features(:, 1), features(:, 2), features(:, 3), features(:, 4), ...
                        hidden(:, 1), hidden(:, 2), hidden(:, 3), hidden(:, 4), logits(:, 1), logits(:, 2), ...
                        recordedRun.host_time_s, hostElapsed, frameDuration, dc, acRMS, rawRMS, ...
                        peakAC, crest, adcSaturation, meanDt, stdDt, maxJitter, 1e6 ./ meanDt, ...
                        frameGap, peakFrequency, featureSaturation, hiddenSaturation, logitSaturation, ...
                        correct, 'VariableNames', {'RunID', 'Split', 'WindowID', 'TrueLabel', ...
                                                   'PredictedClass', 'F1', 'F2', 'F3', 'F4', 'H1', 'H2', 'H3', 'H4', 'L0', 'L1', ...
                                                   'HostTime_s', 'HostElapsed_s', 'FrameDuration_s', 'RawMean_counts', ...
                                                   'ACRMS_counts', 'RawRMS_counts', 'ACPeak_counts', 'CrestFactor', ...
                                                   'ADCSaturatedSamples', 'MeanDt_us', 'StdDt_us', 'MaxAbsJitter_us', ...
                                                   'MeanIntervalRate_Hz', 'HostReceiptInterval_s', 'PeakBinNominal_Hz', ...
                                                   'SaturatedFeatures', 'SaturatedHidden', 'SaturatedLogits', 'Correct'});
        windows = [windows; metrics]; %#ok<AGROW>
        item = struct('run_id', recordedRun.run_id, 'split', recordedRun.split, 'label', recordedRun.label, ...
                      'condition', recordedRun.condition, 'features', features, 'hidden', hidden, ...
                      'logits', logits, 'classes', classes, 'fft_real', fftReal, 'fft_imag', fftImag, ...
                      'frequency_hz', frequency, 'psd_counts2_per_hz', psd, ...
                      'window_metrics', metrics, 'confusion', confusion, ...
                      'accuracy', mean(correct), 'source_sha256', recordedRun.source_sha256, ...
                      'metadata_sha256', recordedRun.metadata_sha256);
        % 첫 결과로 구조체 배열의 필드를 확정하여 MATLAB release별
        % struct([]) 대입 동작 차이를 피합니다.
        if runIndex == 1
            results = item;
        else
            results(runIndex) = item; %#ok<AGROW>
        end
        summaryRow = table(string(recordedRun.run_id), string(recordedRun.condition), string(recordedRun.split), ...
                           frameCount, sum(correct), mean(correct), mean(dc), mean(acRMS), std(acRMS), ...
                           sum(adcSaturation), mean(intervals(:)), std(intervals(:)), ...
                           min(intervals(:)), max(intervals(:)), median(diff(recordedRun.host_time_s)), ...
                           string(recordedRun.source_sha256), string(recordedRun.metadata_sha256), ...
                           'VariableNames', {'RunID', 'Condition', 'Split', 'Windows', 'Correct', ...
                                             'Accuracy', 'MeanDC_counts', 'MeanACRMS_counts', 'StdACRMS_counts', ...
                                             'ADCSaturatedSamples', 'MeanDt_us', 'StdDt_us', 'MinDt_us', 'MaxDt_us', ...
                                             'MedianHostReceiptInterval_s', 'CSV_SHA256', 'Metadata_SHA256'});
        summary = [summary; summaryRow]; %#ok<AGROW>
    end
    report = struct('runs', results, 'summary', summary, 'window_metrics', windows, ...
                    'training_confusion', trainingConfusion, ...
                    'validation_confusion', validationConfusion, ...
                    'training_accuracy', trace(trainingConfusion) / sum(trainingConfusion(:)), ...
                    'validation_accuracy', trace(validationConfusion) / sum(validationConfusion(:)), ...
                    'model_sha256', dataset.model_sha256, 'manifest_sha256', dataset.manifest_sha256, ...
                    'confusion_order', {{'normal (0)', 'abnormal (1)'}}, ...
                    'confusion_axes', 'Rows: recorded truth; columns: predicted class', ...
                    'validation_note', ['Reproduction on the EXISTING validation runs, not new ' ...
                                        'held-out data. Within-run frames may be dependent; no independent-window ' ...
                                        'confidence interval or generalization claim is made.'], ...
                    'spectrum_note', ['Independent 64-sample, mean-removed periodic-Hann periodograms; ' ...
                                      'nominal frequency resolution 15.625 Hz. The nominal frequency axis does ' ...
                                      'not correct recorded sampling jitter. No continuous STFT, longer-record ' ...
                                      'spectrum, displacement, three-axis orbit, or mechanical plant is inferred.'], ...
                    'units', 'Uncalibrated raw sensor counts; PSD counts^2/Hz', ...
                    'output_directory', outputFolder);
    writetable(summary, fullfile(outputFolder, 'measured_runs.csv'));
    writetable(windows, fullfile(outputFolder, 'measured_windows.csv'));
    write_confusion(trainingConfusion, fullfile(outputFolder, 'training_confusion.csv'));
    write_confusion(validationConfusion, fullfile(outputFolder, 'existing_validation_confusion.csv'));
    write_spectrum_csv(results, fullfile(outputFolder, 'measured_spectra.csv'));
    save(fullfile(outputFolder, 'measured_analysis.mat'), 'report', '-v7');
    plot_measured_vibration(dataset, report, outputFolder, visible);
end

function write_confusion(confusion, path)
    % 보조 함수: 2x2 혼동행렬 C에 정답/예측 이름을 붙여 path의 CSV로 저장합니다.
    confusionTable = array2table(confusion, 'VariableNames', {'PredictedNormal', 'PredictedAbnormal'});
    confusionTable = addvars(confusionTable, ["normal"; "abnormal"], 'Before', 1, 'NewVariableNames', 'RecordedTruth');
    writetable(confusionTable, path);
end

function write_spectrum_csv(results, path)
    % 보조 함수: PSD [프레임 수 x 33]을 실험/프레임/주파수/PSD 열로 풀어 CSV로 저장합니다.
    spectra = table();
    for runIndex = 1:numel(results)
        runResult = results(runIndex);
        frameCount = size(runResult.psd_counts2_per_hz, 1);
        bins = numel(runResult.frequency_hz);
        % Window-major order makes every frequency bin traceable to its frame.
        rows = table(repmat(string(runResult.run_id), frameCount * bins, 1), ...
                     repelem(runResult.window_metrics.WindowID, bins), ...
                     repmat(runResult.frequency_hz(:), frameCount, 1), ...
                     reshape(runResult.psd_counts2_per_hz.', [], 1), ...
                     'VariableNames', {'RunID', 'WindowID', 'NominalFrequency_Hz', 'PSD_counts2_per_Hz'});
        spectra = [spectra; rows]; %#ok<AGROW>
    end
    writetable(spectra, path);
end

function report = analyze_measured_vibration(dataset, outputFolder, visible)
    % ANALYZE_MEASURED_VIBRATION 실측 진동 실험 전체를 분석하고 표·그림을 저장한다.
    % 입력 dataset : 검증된 실측 묶음, outputFolder : 결과 폴더, visible : 창 표시.
    % 출력 report : 실험별 추론·통계, 프레임별 표, 학습·검증 혼동행렬.
    % 원본 counts는 추론에 사용하고, 평균 제거·Hann PSD는 진단에 사용한다.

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
        [runResult, metrics, summaryRow] = analyze_vibration_run(recordedRun, dataset.model, sampleRateHz);
        if strcmp(recordedRun.split, 'train')
            trainingConfusion = trainingConfusion + runResult.confusion;
        else
            validationConfusion = validationConfusion + runResult.confusion;
        end
        windows = [windows; metrics]; %#ok<AGROW>
        % 첫 결과로 구조체 배열의 필드를 확정하여 MATLAB release별
        % struct([]) 대입 동작 차이를 피합니다.
        if runIndex == 1
            results = runResult;
        else
            results(runIndex) = runResult; %#ok<AGROW>
        end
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
    save_vibration_analysis(report, outputFolder);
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
        binCount = numel(runResult.frequency_hz);
        % Window-major order makes every frequencyHz bin traceable to its frame.
        rows = table(repmat(string(runResult.run_id), frameCount * binCount, 1), ...
                     repelem(runResult.window_metrics.WindowID, binCount), ...
                     repmat(runResult.frequency_hz(:), frameCount, 1), ...
                     reshape(runResult.psd_counts2_per_hz.', [], 1), ...
                     'VariableNames', {'RunID', 'WindowID', 'NominalFrequency_Hz', 'PSD_counts2_per_Hz'});
        spectra = [spectra; rows]; %#ok<AGROW>
    end
    writetable(spectra, path);
end

function [runResult, metrics, summaryRow] = analyze_vibration_run(recordedRun, model, sampleRateHz)
    % 한 실험의 추론·진동 통계·판정을 계산하고 기존 보고서 필드를 구성한다.
    rawFrames = recordedRun.raw;
    frameCount = size(rawFrames, 1);
    %% 프레임별 정수 추론
    inference = infer_vibration_frames(rawFrames, model);
    features = inference.features;
    hidden = inference.hidden;
    logits = inference.logits;
    classes = inference.classes;
    fftReal = inference.fft_real;
    fftImag = inference.fft_imag;

    %% 진동·시간 품질과 진단 스펙트럼
    signals = analyze_recorded_frames(recordedRun, sampleRateHz);
    frequencyHz = signals.frequency_hz;
    powerSpectralDensity = signals.psd_counts2_per_hz;
    frameMean = signals.dc;
    acRmsCounts = signals.ac_rms;
    adcSaturation = signals.adc_saturation;
    intervals = signals.intervals;

    %% 판정 비교와 원본 스키마의 표 구성
    truth = repmat(recordedRun.label, frameCount, 1);
    correct = classes == truth;
    confusion = accumarray([truth + 1 classes + 1], 1, [2 2]);
    % [주6] 혼동행렬은 행=기록된 정답, 열=예측입니다. 라벨 0/1에 1을 더해 MATLAB 인덱스로 씁니다.
    % 대각선은 맞힌 개수이며, 기존 학습/검증 실험을 나누어 기존 모델의 결과를 재현합니다.
    % 같은 실험의 프레임은 독립 표본이 아닐 수 있어 새 데이터의 성능으로 단정할 수 없습니다.
    metrics = vibration_window_table(recordedRun, inference, signals, truth, correct);
    runResult = struct('run_id', recordedRun.run_id, 'split', recordedRun.split, 'label', recordedRun.label, ...
                       'condition', recordedRun.condition, 'features', features, 'hidden', hidden, ...
                       'logits', logits, 'classes', classes, 'fft_real', fftReal, 'fft_imag', fftImag, ...
                       'frequency_hz', frequencyHz, 'psd_counts2_per_hz', powerSpectralDensity, ...
                       'window_metrics', metrics, 'confusion', confusion, ...
                       'accuracy', mean(correct), 'source_sha256', recordedRun.source_sha256, ...
                       'metadata_sha256', recordedRun.metadata_sha256);
    summaryRow = table(string(recordedRun.run_id), string(recordedRun.condition), string(recordedRun.split), ...
                       frameCount, sum(correct), mean(correct), mean(frameMean), mean(acRmsCounts), std(acRmsCounts), ...
                       sum(adcSaturation), mean(intervals(:)), std(intervals(:)), ...
                       min(intervals(:)), max(intervals(:)), median(diff(recordedRun.host_time_s)), ...
                       string(recordedRun.source_sha256), string(recordedRun.metadata_sha256), ...
                       'VariableNames', {'RunID', 'Condition', 'Split', 'Windows', 'Correct', ...
                                         'Accuracy', 'MeanDC_counts', 'MeanACRMS_counts', 'StdACRMS_counts', ...
                                         'ADCSaturatedSamples', 'MeanDt_us', 'StdDt_us', 'MinDt_us', 'MaxDt_us', ...
                                         'MedianHostReceiptInterval_s', 'CSV_SHA256', 'Metadata_SHA256'});
end

function metrics = vibration_window_table(recordedRun, inference, signals, truth, correct)
    % CSV 열 이름과 순서를 명시한다. 한 행은 원본 64샘플 프레임 하나다.
    frameCount = size(recordedRun.raw, 1);
    metrics = table();
    metrics.RunID = repmat(string(recordedRun.run_id), frameCount, 1);
    metrics.Split = repmat(string(recordedRun.split), frameCount, 1);
    metrics.WindowID = recordedRun.window_id;
    metrics.TrueLabel = truth;
    metrics.PredictedClass = inference.classes;
    metrics.F1 = inference.features(:, 1);
    metrics.F2 = inference.features(:, 2);
    metrics.F3 = inference.features(:, 3);
    metrics.F4 = inference.features(:, 4);
    metrics.H1 = inference.hidden(:, 1);
    metrics.H2 = inference.hidden(:, 2);
    metrics.H3 = inference.hidden(:, 3);
    metrics.H4 = inference.hidden(:, 4);
    metrics.L0 = inference.logits(:, 1);
    metrics.L1 = inference.logits(:, 2);
    metrics.HostTime_s = recordedRun.host_time_s;
    metrics.HostElapsed_s = signals.host_elapsed;
    metrics.FrameDuration_s = signals.frame_duration;
    metrics.RawMean_counts = signals.dc;
    metrics.ACRMS_counts = signals.ac_rms;
    metrics.RawRMS_counts = signals.raw_rms;
    metrics.ACPeak_counts = signals.peak_ac;
    metrics.CrestFactor = signals.crest_factor;
    metrics.ADCSaturatedSamples = signals.adc_saturation;
    metrics.MeanDt_us = signals.mean_dt;
    metrics.StdDt_us = signals.std_dt;
    metrics.MaxAbsJitter_us = signals.max_jitter;
    metrics.MeanIntervalRate_Hz = 1e6 ./ signals.mean_dt;
    metrics.HostReceiptInterval_s = signals.frame_gap;
    metrics.PeakBinNominal_Hz = signals.peak_frequency;
    metrics.SaturatedFeatures = sum(inference.features == 127, 2);
    metrics.SaturatedHidden = sum(inference.hidden == 127, 2);
    metrics.SaturatedLogits = sum(inference.logits == -128 | inference.logits == 127, 2);
    metrics.Correct = correct;
end

function save_vibration_analysis(report, outputFolder)
    % 보고서의 표와 스펙트럼을 기존 파일명으로 저장한다.
    summary = report.summary;
    windows = report.window_metrics;
    trainingConfusion = report.training_confusion;
    validationConfusion = report.validation_confusion;
    results = report.runs;
    writetable(summary, fullfile(outputFolder, 'measured_runs.csv'));
    writetable(windows, fullfile(outputFolder, 'measured_windows.csv'));
    write_confusion(trainingConfusion, fullfile(outputFolder, 'training_confusion.csv'));
    write_confusion(validationConfusion, fullfile(outputFolder, 'existing_validation_confusion.csv'));
    write_spectrum_csv(results, fullfile(outputFolder, 'measured_spectra.csv'));
    save(fullfile(outputFolder, 'measured_analysis.mat'), 'report', '-v7');
end

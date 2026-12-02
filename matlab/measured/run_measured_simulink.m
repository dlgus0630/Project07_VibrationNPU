function replay = run_measured_simulink(dataset, motorRecords, vibrationResults, outputFolder, options)
    % RUN_MEASURED_SIMULINK 진동·모터 기록의 Simulink 재생을 실행하고 비교한다.
    % 입력 dataset/motorRecords : 원본 기록, vibrationResults : 정수 기준 결과.
    %       outputFolder/options     : 결과 폴더와 실행 선택 사항.
    % 출력 replay : 생성 모델·그림·실험별 비교 결과·실행 상태.

    %% 1. 반환값과 실행 조건 준비
    replay.models = struct('vibration', '', 'motor', '');
    replay.diagram_files = {};
    replay.vibration = struct([]);
    replay.motor = struct([]);
    replay.status = 'DISABLED';
    if ~options.BuildSimulink
        return
    end
    canSimulate = ~isempty(which('new_system')) && license('test', 'Simulink');
    if ~canSimulate
        replay.status = 'UNAVAILABLE';
        warning('Measured:NoSimulink', ...
                'Simulink unavailable: measured MATLAB analysis ran; SLX generation/execution is NOT RUN.');
        return
    end

    %% 2. 이번 실행의 캐시·생성 폴더 설정
    configCleanup = configure_replay_cache(outputFolder); %#ok<NASGU>

    %% 3. 원본 기록을 담은 모델 생성
    replay.models = build_measured_models(outputFolder, dataset, motorRecords);

    %% 4. 진동 실험별 FFT·NPU와 재생 결과 비교
    replay.vibration = validate_vibration_runs(dataset, vibrationResults, outputFolder);

    %% 5. 모터 실험별 기록 채널 비교
    replay.motor = validate_motor_runs(motorRecords, outputFolder);
    replay.status = 'PASSED_EXACT_RECORDED_DATA_REPLAY';

    %% 6. 모델 그림 저장과 표시 상태 정리
    replay.diagram_files = export_replay_diagrams(outputFolder, options);

end

function report = validate_vibration(recordedRun, expected, folder)
    % 한 실측 run을 Simulink에 넣고 MATLAB의 FFT/NPU 결과와 비교한다.
    % r.raw: [윈도우 수 x 64], expected: 같은 원본으로 계산한 MATLAB 기준 결과.
    % [주3] tick=0,1,2,...는 재생 순번이다. 실제 경과 초로 해석하면 안 된다.
    modelName = 'measured_vibration_replay';
    recordCount = size(recordedRun.raw, 1);
    metadata = [recordedRun.window_id repmat(recordedRun.label, recordCount, 1) recordedRun.host_time_s];
    simulationInput = Simulink.SimulationInput(modelName);
    % 모델 파일을 매번 고치지 않고 이번 실행에 사용할 원본만 덮어 지정한다.
    % 원본 n개 기록을 tick 0..n-1에 배치한다. From Workspace는 보간을 끄고
    % 마지막 값 유지로 설정하며, StopTime은 마지막 원본 기록 시각이다.
    simulationInput = simulationInput.setVariable('measured_raw', replay_input(recordedRun.raw), 'Workspace', modelName);
    simulationInput = simulationInput.setVariable('measured_dt_us', replay_input(recordedRun.dt_us), 'Workspace', modelName);
    simulationInput = simulationInput.setVariable('measured_metadata', replay_input(metadata), 'Workspace', modelName);
    simulationInput = simulationInput.setModelParameter('StopTime', num2str(recordCount - 1));
    simulationOutput = sim(simulationInput);
    % 원본 64개, 측정 간격 64개, FFT 실수/허수 128개를 모두 꺼내 중간 단계까지 검사한다.
    logs.raw = read_log(simulationOutput, 'mv_raw', recordCount, 64);
    logs.dt_us = read_log(simulationOutput, 'mv_dt_us', recordCount, 64);
    logs.metadata = read_log(simulationOutput, 'mv_metadata', recordCount, 3);
    logs.fft = read_log(simulationOutput, 'mv_fft', recordCount, 128);
    logs.features = read_log(simulationOutput, 'mv_features', recordCount, 4);
    logs.hidden = read_log(simulationOutput, 'mv_hidden', recordCount, 4);
    logs.logits = read_log(simulationOutput, 'mv_logits', recordCount, 2);
    logs.classes = read_log(simulationOutput, 'mv_class', recordCount, 1);
    logs.quality = read_log(simulationOutput, 'mv_quality', recordCount, 7);
    logs.comparison = read_log(simulationOutput, 'mv_comparison', recordCount, 3);
    assert(isequal(logs.raw, recordedRun.raw) && isequal(logs.dt_us, recordedRun.dt_us) && isequal(logs.metadata, metadata), ...
           'Measured:ReplayMismatch', 'Original data/timing/labels changed during replay: %s.', recordedRun.run_id);
    assert(isequal(logs.fft, [expected.fft_real expected.fft_imag]) && ...
           isequal(logs.features, expected.features) && isequal(logs.hidden, expected.hidden) && ...
           isequal(logs.logits, expected.logits) && isequal(logs.classes, expected.classes), ...
           'Measured:InferenceMismatch', 'Measured-frame integer FFT/NPU mismatch: %s.', recordedRun.run_id);
    truth = repmat(recordedRun.label, recordCount, 1);
    assert(isequal(logs.comparison, [truth expected.classes double(truth == expected.classes)]), ...
           'Measured:LabelMismatch', 'Recorded label comparison mismatch.');
    intervalsUs = recordedRun.dt_us(:, 2:64);
    frameMean = mean(recordedRun.raw, 2);
    % 첫 dt는 0이라는 시작 표시이므로 제외한다. std(...,1,2)는 63개 간격의 모집단 표준편차다.
    % 품질 통계의 실수 연산에는 작은 허용오차를 주지만, 위 raw/FFT/NPU 정수값은 정확히 같아야 한다.
    quality = [frameMean sqrt(mean((recordedRun.raw - frameMean).^2, 2)) sum(recordedRun.raw == -32768 | recordedRun.raw == 32767, 2), ...
               mean(intervalsUs, 2) min(intervalsUs, [], 2) max(intervalsUs, [], 2) std(intervalsUs, 1, 2)];
    assert(max(abs(logs.quality(:) - quality(:))) < 1e-8, 'Measured:QualityMismatch', 'Derived quality mismatch.');
    save(fullfile(folder, 'simulink_measured_replay.mat'), 'logs');
    report = struct('run_id', recordedRun.run_id, 'status', 'PASSED', 'windows', recordCount, ...
                    'raw_and_metadata_exact', true, 'fft_and_npu_exact', true, ...
                    'physical_elapsed_time_simulated', false, 'source_sha256', recordedRun.source_sha256);
    write_measured_json(fullfile(folder, 'simulink_validation.json'), report);
end

function report = validate_motor(recordedRun, folder)
    % 기록된 속도·PWM·적분값·상태 비트를 그대로 재생한다. 새 제어 응답을 계산하는 함수는 아니다.
    % 원본 counter/time 열도 함께 비교하여 누락 구간을 임의로 채우지 않았는지 확인한다.
    modelName = 'measured_motor_telemetry_replay';
    recordCount = numel(recordedRun.t);
    recordTime = [recordedRun.t double(recordedRun.table.sample)];
    simulationInput = Simulink.SimulationInput(modelName);
    simulationInput = simulationInput.setVariable('motor_codes', replay_input(recordedRun.values), 'Workspace', modelName);
    simulationInput = simulationInput.setVariable('motor_exported', replay_input(recordedRun.exported_values), 'Workspace', modelName);
    simulationInput = simulationInput.setVariable('motor_record_time', replay_input(recordTime), 'Workspace', modelName);
    simulationInput = simulationInput.setModelParameter('StopTime', num2str(recordCount - 1));
    simulationOutput = sim(simulationInput);
    logs.codes = read_log(simulationOutput, 'mm_codes', recordCount, 7);
    logs.exported = read_log(simulationOutput, 'mm_exported', recordCount, 3);
    logs.record_time = read_log(simulationOutput, 'mm_record_time', recordCount, 2);
    assert(isequal(logs.codes, recordedRun.values) && isequal(logs.exported, recordedRun.exported_values) && ...
           isequal(logs.record_time, recordTime), 'Measured:MotorReplayMismatch', ...
           'Original motor telemetry changed during replay: %s.', recordedRun.name);
    save(fullfile(folder, 'simulink_telemetry_replay.mat'), 'logs');
    report = struct('name', recordedRun.name, 'status', 'PASSED', 'records', recordCount, 'all_recorded_channels_exact', true, ...
                    'closed_loop_simulation', false, 'source_sha256', recordedRun.sha256);
    write_measured_json(fullfile(folder, 'simulink_validation.json'), report);
end

function source = replay_input(values)
    % 원본 기록 수를 유지하면서 첫 열에 재생 순번만 붙인다.
    recordCount = size(values, 1);
    source = [(0:recordCount - 1)' values];
end

function values = read_log(simulationOutput, name, recordCount, width)
    % Simulink의 timeseries 저장 모양을 [기록 수 x 신호 수] 행렬로 통일한다.
    % squeeze는 크기가 1인 차원을 없앨 뿐, 샘플 값을 평균하거나 보간하지 않는다.
    loggedSignal = simulationOutput.get(name);
    assert(isa(loggedSignal, 'timeseries') && isequal(double(loggedSignal.Time(:)), (0:recordCount - 1)'), ...
           'Measured:ReplayClock', 'Unexpected record-index clock: %s.', name);
    values = double(squeeze(loggedSignal.Data));
    if isequal(size(values), [width recordCount]) && width ~= recordCount
        values = values';
    end
    assert(isequal(size(values), [recordCount width]), 'Measured:ReplayShape', 'Unexpected logged shape: %s.', name);
end

function cleanup = configure_replay_cache(outputFolder)
    % 현재 실행 폴더를 설정하고, 유효한 이전 설정의 복원 핸들을 돌려준다.
    cleanup = [];
    previousConfig = [];
    try
        previousConfig = Simulink.fileGenControl('getConfig');
    catch configError
        warning('Measured:PreviousFileGenConfig', ...
                ['Previous Simulink file-generation configuration could not be read; ' ...
                 'using this study folder. %s'], configError.message);
    end
    Simulink.fileGenControl('set', ...
                            'CacheFolder', fullfile(outputFolder, 'sim_cache'), ...
                            'CodeGenFolder', fullfile(outputFolder, 'sim_codegen'), ...
                            'keepPreviousPath', false, 'createDir', true);
    if ~isempty(previousConfig)
        cleanup = onCleanup(@() Simulink.fileGenControl( ...
                                                        'setConfig', 'config', previousConfig)); %#ok<NASGU>
    end

end

function results = validate_vibration_runs(dataset, vibrationResults, outputFolder)
    % 진동 실험마다 원본·FFT·NPU·라벨·품질 출력을 비교한다.
    results = struct([]);
    for runIndex = 1:numel(dataset.runs)
        recordedRun = dataset.runs(runIndex);
        runFolder = fullfile(outputFolder, 'vibration', recordedRun.run_id);
        if ~isfolder(runFolder)
            mkdir(runFolder);
        end
        fprintf('Simulink measured frame replay: %s\n', recordedRun.run_id);
        runResult = validate_vibration( ...
                                       recordedRun, vibrationResults.runs(runIndex), runFolder);
        if runIndex == 1
            results = runResult;
        else
            results(runIndex) = runResult;
        end
    end

end

function results = validate_motor_runs(motorRecords, outputFolder)
    % 모터 실험마다 기록된 전체 채널을 비교한다.
    results = struct([]);
    for runIndex = 1:numel(motorRecords)
        recordedRun = motorRecords(runIndex);
        runFolder = fullfile(outputFolder, 'motor', recordedRun.name);
        if ~isfolder(runFolder)
            mkdir(runFolder);
        end
        fprintf('Simulink original telemetry replay: %s\n', recordedRun.name);
        runResult = validate_motor(recordedRun, runFolder);
        if runIndex == 1
            results = runResult;
        else
            results(runIndex) = runResult;
        end
    end
end

function diagramFiles = export_replay_diagrams(outputFolder, options)
    % 생성한 모델 화면을 저장하고 표시 옵션을 적용한다.
    diagramFiles = {};
    modelNames = {'measured_vibration_replay'};
    if options.IncludeMotor
        modelNames{end + 1} = 'measured_motor_telemetry_replay';
    end
    for modelIndex = 1:numel(modelNames)
        modelName = modelNames{modelIndex};
        diagramPath = fullfile(outputFolder, [modelName '_diagram.png']);
        try
            print(['-s' modelName], '-dpng', '-r150', diagramPath);
            diagramFiles{end + 1} = diagramPath;
        catch printError
            warning('Measured:DiagramExport', ...
                    'Replay passed; diagram PNG unavailable: %s', printError.message);
        end
        if strcmp(options.Visible, 'on')
            open_system(modelName);
        else
            close_system(modelName, 0);
        end
    end
end

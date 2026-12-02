function study = RUN_MEASURED_STUDY(options)
    % RUN_MEASURED_STUDY 실측 원본의 분석·Simulink 재생·결과 저장을 실행한다.
    % 입력 options : BuildSimulink, IncludeMotor, Visible 선택 사항.
    % 출력 study   : 진동·모터 분석, 재생 비교, 출처·출력 지문과 결과 폴더.
    % 한 프레임의 계산만 읽으려면 RUN_VIBRATION_FRAME을 사용한다.

    %% 1. 실행 설정과 상태 파일 준비
    if nargin < 1
        options = struct;
    end
    options = defaults(options);
    projectRoot = fileparts(mfilename('fullpath'));
    addpath(fullfile(projectRoot, 'matlab'));
    addpath(fullfile(projectRoot, 'matlab', 'measured'));
    outputFolder = fullfile(projectRoot, 'reports', 'measured');
    if ~isfolder(outputFolder)
        mkdir(outputFolder);
    end
    status = struct('status', 'RUNNING', 'started', datestr(now, 30), ...
                    'matlab_version', version, 'input_origin', 'RECORDED_HARDWARE_ONLY', ...
                    'simulink', 'NOT_RUN', 'synthetic_input_used', false, ...
                    'hardware_gate_modified', false);
    statusPath = fullfile(outputFolder, 'measured_run_status.json');
    write_measured_json(statusPath, status);

    try
        %% 2. 원본 기록 읽기와 입력 지문 보관
        dataset = load_measured_vibration(projectRoot);
        motorRecords = [];
        if options.IncludeMotor
            motorRecords = load_measured_motor(projectRoot);
        end
        provenance = measured_study_inputs(projectRoot, dataset, motorRecords);
        write_measured_json(fullfile(outputFolder, 'input_provenance.json'), provenance);
        study = struct('options', options, 'output_directory', outputFolder, ...
                       'provenance', provenance);
        frameCount = sum(arrayfun(@(run) size(run.raw, 1), dataset.runs));
        fprintf('Measured vibration: %d original runs, %d recorded windows.\n', ...
                numel(dataset.runs), frameCount);

        %% 3. 진동 분석과 독립 기준값 비교
        vibrationFolder = fullfile(outputFolder, 'vibration');
        study.vibration = analyze_measured_vibration(dataset, vibrationFolder, options.Visible);
        study.python_reference = compare_measured_reference( ...
                                                            projectRoot, dataset, study.vibration);

        %% 4. 모터 기록 분석
        study.motor = struct;
        if options.IncludeMotor
            motorFolder = fullfile(outputFolder, 'motor');
            study.motor = analyze_measured_motor( ...
                                                 motorRecords, motorFolder, 'Visible', options.Visible);
        end

        %% 5. Simulink 재생과 정수·원본 채널 비교
        replay = run_measured_simulink( ...
                                       dataset, motorRecords, study.vibration, outputFolder, options);
        study.models = replay.models;
        study.diagram_files = replay.diagram_files;
        study.vibration_simulink = replay.vibration;
        study.motor_simulink = replay.motor;
        status.simulink = replay.status;

        %% 6. 입력 지문 재확인과 결과 저장
        verify_measured_inputs(projectRoot, provenance);
        status.status = 'COMPLETED';
        status.finished = datestr(now, 30);
        status.training_confusion = study.vibration.training_confusion;
        status.original_validation_confusion = study.vibration.validation_confusion;
        status.original_validation_accuracy = study.vibration.validation_accuracy;
        status.validation_scope = ...
            'Existing validation runs reused; not a new independent test.';
        status.python_reference = study.python_reference;
        study.status = status;
        save(fullfile(outputFolder, 'measured_study.mat'), 'study', '-v7');
        status.output_receipt = measured_study_outputs(projectRoot, study);
        verify_measured_inputs(projectRoot, provenance);
        study.status = status;
        write_measured_json(statusPath, status);

        correctFrames = trace(status.original_validation_confusion);
        validationFrames = sum(status.original_validation_confusion(:));
        fprintf('Original validation reproduction: %d/%d (%.4f%%).\n', ...
                correctFrames, validationFrames, 100 * status.original_validation_accuracy);
        fprintf('Simulink: %s\nRecorded-data outputs: %s\n', status.simulink, outputFolder);
    catch failure
        status.status = 'FAILED';
        status.error_identifier = failure.identifier;
        status.error_message = failure.message;
        write_measured_json(statusPath, status);
        rethrow(failure);
    end
end

function options = defaults(options)
    % 선택 가능한 옵션만 허용한다. 철자가 틀린 옵션을 조용히 무시하지 않기 위해서다.
    % BuildSimulink: 모델 생성/실행, IncludeMotor: 모터 기록 포함, Visible: 그림 창 표시.
    assert(isstruct(options) && isscalar(options), 'Options must be a scalar struct.');
    defaultOptions = struct('BuildSimulink', true, 'IncludeMotor', true, 'Visible', 'on');
    unknown = setdiff(fieldnames(options), fieldnames(defaultOptions));
    assert(isempty(unknown), 'Measured:Options', 'Unknown options: %s', strjoin(unknown, ', '));
    names = fieldnames(defaultOptions);
    for optionIndex = 1:numel(names)
        if ~isfield(options, names{optionIndex})
            options.(names{optionIndex}) = defaultOptions.(names{optionIndex});
        end
    end
    validateattributes(options.BuildSimulink, {'logical', 'numeric'}, {'scalar', 'binary'});
    validateattributes(options.IncludeMotor, {'logical', 'numeric'}, {'scalar', 'binary'});
    options.Visible = validatestring(options.Visible, {'on', 'off'});
end

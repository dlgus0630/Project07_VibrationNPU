function dataset = load_measured_vibration(projectRoot)
    % LOAD_MEASURED_VIBRATION 원본 진동 CSV·수집 조건·신경망 계수를 읽는다.
    % 입력 projectRoot : 프로젝트 루트. 생략하면 현재 파일 위치에서 찾는다.
    % 출력 dataset.runs : 실험별 raw [프레임 x 64 counts], dt_us [프레임 x 64 us],
    % host_time_s [프레임 x 1 s], 원본 메타데이터와 파일 지문.
    % 원본 파일·샘플 순서·정수 범위를 확인하고 기존 학습·검증 분할과 대조한다.

    if nargin < 1 || isempty(projectRoot)
        projectRoot = fileparts(fileparts(fileparts(mfilename('fullpath'))));
    end
    projectRoot = char(projectRoot);
    %% 1. 수집 조건과 학습·검증 실험 목록 확인
    [manifest, manifestPath, trainingRunIDs, validationRunIDs] = read_capture_manifest(projectRoot);
    runs = struct([]);
    %% 2. 실험별 원본 읽기와 프레임 복원
    for runIndex = 1:numel(manifest.source_runs)
        source = manifest.source_runs(runIndex);
        [csvPath, metadata, csvHash, metadataHash] = read_capture_source(projectRoot, manifest, source);
        [rawFrames, intervalsUs, hostTimestamps] = read_capture_frames(csvPath, source, metadata);
        frameCount = source.windows;
        if any(strcmp(source.run_id, trainingRunIDs))
            split = 'train';
        else
            split = 'validation';
        end
        % 시간 간격을 열 방향으로 누적하고 10^6으로 나누면 프레임 시작 기준 초(s)가 됩니다.
        run = struct('run_id', source.run_id, 'label', double(metadata.label), ...
                     'condition', source.condition, 'split', split, 'raw', rawFrames, ...
                     'dt_us', intervalsUs, 'relative_sample_time_s', cumsum(intervalsUs, 2) / 1e6, ...
                     'host_time_s', hostTimestamps(:, 1), 'window_id', (0:frameCount - 1).', ...
                     'metadata', metadata, 'csv_path', csvPath, 'source_sha256', csvHash, ...
                     'metadata_sha256', metadataHash);
        % MATLAB releases differ in whether a no-field struct([]) accepts a
        % whole struct by indexed assignment.  Seed the array with the first
        % fully formed run so every later element has the same schema.
        if runIndex == 1
            runs = run;
        else
            runs(runIndex) = run; %#ok<AGROW>
        end
    end
    verify_split(projectRoot, runs, trainingRunIDs, 'train', manifest.train_windows);
    verify_split(projectRoot, runs, validationRunIDs, 'val', manifest.validation_windows);
    %% 3. 저장된 분할과 신경망 계수 확인
    [model, modelPath] = read_integer_classifier(projectRoot);
    dataset = struct('root', projectRoot, 'manifest', manifest, 'runs', runs, 'model', model, ...
                     'manifest_sha256', measured_sha256(manifestPath), ...
                     'model_sha256', measured_sha256(modelPath), ...
                     'provenance_checked', true, 'units', 'raw sensor counts', ...
                     'time_note', ['Each frame has its own relative sensor time from dt_us. ' ...
                                   'host_time_s is frame receipt time; inter-frame sample timing is unavailable.']);
end

function require_fields(value, names, context)
    % 보조 함수: 구조체 value에 names의 필드가 있는지 확인하며, 누락 시 context를 표시합니다.
    assert(isstruct(value) && all(isfield(value, names)), 'Measured:MissingFields', ...
           'Required fields are missing from %s.', context);
end

function verify_split(projectRoot, runs, selectedRunIDs, filePrefix, expectedWindows)
    % 보조 함수: 원본 프레임과 기존 학습/검증 CSV의 값 및 순서를 비교합니다. 반환값은 없습니다.
    % 입력 ids는 실험 순서이며, samples는 [전체 프레임 수 x 64], labels는 [프레임 수 x 1]입니다.
    % The existing train/validation CSVs must equal the source frames byte-for-
    % value in their original split order. No reshuffling or retraining occurs.
    samples = zeros(0, 64);
    labels = zeros(0, 1);
    runIDs = {runs.run_id};
    for runIndex = 1:numel(selectedRunIDs)
        index = find(strcmp(runIDs, selectedRunIDs{runIndex}));
        samples = [samples; runs(index).raw]; %#ok<AGROW>
        labels = [labels; repmat(runs(index).label, size(runs(index).raw, 1), 1)]; %#ok<AGROW>
    end
    actualSamples = readmatrix(fullfile(projectRoot, 'data', [filePrefix '_samples.csv']));
    actualLabels = readmatrix(fullfile(projectRoot, 'data', [filePrefix '_labels.csv']));
    assert(size(samples, 1) == expectedWindows && isequal(actualSamples, samples) && ...
           isequal(actualLabels(:), labels), 'Measured:SplitMismatch', ...
           'Existing %s samples/labels do not match the recorded source frames.', filePrefix);
end

function [manifest, manifestPath, trainingRunIDs, validationRunIDs] = read_capture_manifest(projectRoot)
    % 수집 조건과 run 단위 분할 목록을 확인한다.
    manifestPath = fullfile(projectRoot, 'data', 'dataset_source.json');
    manifest = jsondecode(fileread(manifestPath));
    % manifest는 어떤 파일을 어떤 조건에서 수집했는지 적은 데이터 출처 목록입니다.
    % assert는 조건이 맞지 않으면 중단하여 잘못된 파일이 분석에 섞이지 않게 합니다.
    require_fields(manifest, {'type', 'sample_rate_hz', 'sensor', 'axis', 'range_g', ...
                              'samples_per_window', 'split_by', 'label_map', 'train_run_ids', ...
                              'validation_run_ids', 'train_windows', 'validation_windows', 'source_runs'}, ...
                   'dataset_source.json');
    assert(strcmp(manifest.type, 'real') && strcmp(manifest.split_by, 'run_id'), ...
           'Measured:NotRecorded', 'A real, run-separated measurement manifest is required.');
    assert(manifest.sample_rate_hz == 1000 && manifest.samples_per_window == 64 && ...
           strcmp(manifest.sensor, 'MPU-6500') && strcmp(manifest.axis, 'X') && ...
           manifest.range_g == 2 && manifest.label_map.normal == 0 && ...
           manifest.label_map.abnormal == 1, 'Measured:ManifestConfiguration', ...
           'Unexpected sensor, axis, sample rate, frame length, range, or label map.');
    trainingRunIDs = cellstr(string(manifest.train_run_ids(:)));
    % [주2] train/validation은 기존 학습/검증 실험 구분입니다. 같은 실험의 프레임은
    % 서로 비슷할 수 있어 run_id 전체를 한쪽에만 두며, 새로운 시험 세트는 아닙니다.
    validationRunIDs = cellstr(string(manifest.validation_run_ids(:)));
    allIDs = [trainingRunIDs; validationRunIDs];
    assert(numel(unique(allIDs)) == numel(allIDs), 'Measured:SplitOverlap', ...
           'Run IDs must be unique within and between the training and validation splits.');
    sources = manifest.source_runs;
    assert(numel(sources) == numel(allIDs), 'Measured:RunCount', ...
           'The source list and split lists have different lengths.');
    sourceIDs = string({sources.run_id});
    assert(numel(unique(sourceIDs)) == numel(sourceIDs) && ...
           isequal(sort(sourceIDs(:)), sort(string(allIDs(:)))), ...
           'Measured:MissingRun', 'Every source run must appear in exactly one split.');
end

function [csvPath, metadata, csvHash, metadataHash] = read_capture_source(projectRoot, manifest, source)
    % 한 실험의 CSV·메타데이터 바이트와 수집 조건을 확인한다.
    require_fields(source, {'run_id', 'condition', 'windows', 'file', 'sha256', ...
                            'metadata_sha256', 'acquisition'}, 'source run');
    assert(~isempty(regexp(source.run_id, '^[A-Za-z0-9_-]+$', 'once')), ...
           'Measured:RunName', 'Invalid run ID.');
    expectedRelative = ['measurements/final_50pct/' source.run_id '.csv'];
    assert(strcmp(strrep(source.file, '\', '/'), expectedRelative), ...
           'Measured:SourcePath', 'Unexpected source path for %s.', source.run_id);
    csvPath = fullfile(projectRoot, 'measurements', 'final_50pct', [source.run_id '.csv']);
    metadataPath = fullfile(projectRoot, 'measurements', 'final_50pct', [source.run_id '.json']);
    csvHash = measured_sha256(csvPath);
    % [주3] SHA-256은 파일 내용의 지문입니다. 출처 목록의 지문과 같아야
    % 원본 이후 바뀌지 않은 기록으로 취급합니다. 센서의 정확도까지 보증하지는 않습니다.
    metadataHash = measured_sha256(metadataPath);
    assert(strcmpi(csvHash, source.sha256), 'Measured:CSVHash', ...
           'Recorded CSV SHA-256 mismatch: %s', csvPath);
    assert(strcmpi(metadataHash, source.metadata_sha256), 'Measured:MetadataHash', ...
           'Metadata SHA-256 mismatch: %s', metadataPath);
    metadata = jsondecode(fileread(metadataPath));
    require_fields(metadata, {'format_version', 'run_id', 'condition', 'label', ...
                              'sample_rate_hz', 'sensor', 'axis', 'range_g', 'samples_per_window', ...
                              'windows', 'supply_v', 'motor_duty_pct', 'capture_csv'}, metadataPath);
    assert(isequaln(orderfields(metadata), orderfields(source.acquisition)), ...
           'Measured:MetadataManifest', 'Metadata disagrees with the manifest: %s', metadataPath);
    assert(strcmp(metadata.run_id, source.run_id) && strcmp(metadata.condition, source.condition), ...
           'Measured:RunMetadata', 'Run identity/condition mismatch: %s', metadataPath);
    assert(any(strcmp(metadata.condition, {'normal', 'abnormal'})) && ...
           metadata.label == manifest.label_map.(metadata.condition), ...
           'Measured:Label', 'Invalid measured condition/label: %s', metadataPath);
    assert(metadata.format_version == 1 && metadata.sample_rate_hz == 1000 && ...
           strcmp(metadata.sensor, 'MPU-6500') && strcmp(metadata.axis, 'X') && ...
           metadata.range_g == 2 && metadata.samples_per_window == 64 && ...
           metadata.supply_v == 12 && metadata.motor_duty_pct == 50 && ...
           metadata.windows == source.windows && metadata.windows == 60 && ...
           strcmp(metadata.capture_csv, [source.run_id '.csv']), ...
           'Measured:AcquisitionConfiguration', 'Unexpected acquisition setup: %s', metadataPath);
end

function [rawFrames, intervalsUs, hostTimestamps] = read_capture_frames(csvPath, source, metadata)
    % 원본 순서를 확인한 뒤 64행씩 한 프레임으로 복원한다.
    captureTable = readtable(csvPath, 'TextType', 'string');
    expectedColumns = {'run_id', 'label', 'condition', 'window', 'sample_index', ...
                       'raw_x', 'dt_us', 'host_time_s'};
    assert(isequal(captureTable.Properties.VariableNames, expectedColumns), ...
           'Measured:CSVColumns', 'Unexpected CSV columns: %s', csvPath);
    frameCount = source.windows;
    assert(height(captureTable) == frameCount * 64 && all(string(captureTable.run_id) == string(source.run_id)) && ...
           all(string(captureTable.condition) == string(source.condition)) && all(captureTable.label == metadata.label), ...
           'Measured:CSVIdentity', 'Wrong row count, identity, condition, or labels: %s', csvPath);
    assert(isequal(double(captureTable.window), repelem((0:frameCount - 1).', 64)) && ...
           isequal(double(captureTable.sample_index), repmat((0:63).', frameCount, 1)), ...
           'Measured:SampleOrder', 'Missing, duplicated, or reordered samples/frames: %s', csvPath);
    numericValues = double([captureTable.raw_x captureTable.dt_us captureTable.host_time_s]);
    assert(all(isfinite(numericValues(:))) && all(captureTable.raw_x == fix(captureTable.raw_x)) && ...
           all(captureTable.raw_x >= -32768 & captureTable.raw_x <= 32767) && ...
           all(captureTable.dt_us == fix(captureTable.dt_us)) && all(captureTable.host_time_s > 0), ...
           'Measured:SampleRange', 'Nonfinite/out-of-range sensor counts or timestamps: %s', csvPath);
    rawFrames = reshape(double(captureTable.raw_x), 64, frameCount).';
    % [주4] CSV의 연속된 64행을 한 프레임으로 묶습니다. 행은 프레임, 열은 샘플입니다.
    % 여러 프레임 사이의 센서 시각은 없으므로 한 개의 긴 연속 파형으로 잇지 않습니다.
    intervalsUs = reshape(double(captureTable.dt_us), 64, frameCount).';
    hostTimestamps = reshape(double(captureTable.host_time_s), 64, frameCount).';
    intervals = intervalsUs(:, 2:end);
    % [주5] 각 프레임의 첫 intervalsUs=0은 시작점 표시입니다. 실제 간격 통계는 나머지 63개입니다.
    % dt_us는 프레임 내부의 센서 간격, host_time_s는 PC가 프레임을 받은 시각입니다.
    % 수신 시각의 차이에는 통신 지연 등이 섞이므로 센서 샘플 간격으로 쓰지 않습니다.
    assert(all(intervalsUs(:, 1) == 0) && all(intervals(:) >= 700 & intervals(:) <= 1300), ...
           'Measured:Intervals', 'Invalid recorded within-frame intervals: %s', csvPath);
    assert(all(all(hostTimestamps == hostTimestamps(:, 1))) && all(diff(hostTimestamps(:, 1)) > 0), ...
           'Measured:HostTime', 'Frame receipt stamps must be constant per frame and increasing.');
end

function [model, modelPath] = read_integer_classifier(projectRoot)
    % 신경망의 차원·정수 범위·축소 비트 수를 확인한다.
    modelPath = fullfile(projectRoot, 'data', 'model.json');
    model = jsondecode(fileread(modelPath));
    % 기존 4입력 → 4은닉 → 2출력 분류기의 정수 가중치를 읽습니다. 재학습은 하지 않습니다.
    require_fields(model, {'w1', 'b1', 'w2', 'b2', 'shift1', 'shift2'}, modelPath);
    assert(isequal(size(model.w1), [4 4]) && numel(model.b1) == 4 && ...
           isequal(size(model.w2), [2 4]) && numel(model.b2) == 2, ...
           'Measured:ModelShape', 'Expected the current 4-4-2 classifier.');
    weights = double([model.w1(:); model.w2(:)]);
    biases = double([model.b1(:); model.b2(:)]);
    shifts = double([model.shift1; model.shift2]);
    assert(all(isfinite([weights; biases; shifts])) && ...
           all(weights == fix(weights) & weights >= -128 & weights <= 127) && ...
           all(biases == fix(biases) & abs(biases) < 2^31) && ...
           all(shifts == fix(shifts) & shifts >= 0 & shifts <= 31), ...
           'Measured:ModelInteger', 'Invalid integer classifier weights/biases/shifts.');
end

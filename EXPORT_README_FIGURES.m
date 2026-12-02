function EXPORT_README_FIGURES()
    % README용 실제 MATLAB 그림과 Simulink 다이어그램을 내보냅니다.
    % 먼저 RUN_MATLAB_CHECKS, RUN_MEASURED_STUDY를 실행합니다.
    % [주1] 원본 결과가 없거나 실측 Simulink 비교가 실패했으면 그림을 꾸며 대신하지 않습니다.
    % 이 함수는 기존 Python 미리보기 파일을 덮어쓰지 않고 matlab_exports에 따로 저장합니다.
    projectRoot = fileparts(mfilename('fullpath'));
    addpath(fullfile(projectRoot, 'matlab'), fullfile(projectRoot, 'matlab', 'measured'));
    reference = fullfile(projectRoot, 'reports', 'matlab_reference.mat');
    assert(isfile(reference), '먼저 RUN_MATLAB_CHECKS를 실행하세요.');
    statusPath = fullfile(projectRoot, 'reports', 'measured', 'measured_run_status.json');
    assert(isfile(statusPath), '먼저 RUN_MEASURED_STUDY를 실행하세요.');
    status = jsondecode(fileread(statusPath));
    assert(isfield(status, 'output_receipt') && ...
           isfield(status.output_receipt, 'format_version') && status.output_receipt.format_version == 1, ...
           'Measured:MissingReceipt', '결과 지문이 없는 이전 기록입니다. RUN_MEASURED_STUDY를 다시 실행하세요.');
    assert(strcmp(status.status, 'COMPLETED') && ...
           strcmp(status.simulink, 'PASSED_EXACT_RECORDED_DATA_REPLAY'), ...
           '실측 분석과 Simulink 원본 비교가 모두 통과해야 내보냅니다.');
    % [주2] 과거 PASS 문자열만 믿지 않고 그 실행의 입력·소스·모델·분석 결과를 모두 대조한다.
    % 지문 일치는 같은 파일이라는 뜻이며 새로운 독립 실험의 성능을 보증하지 않는다.
    verified = verify_files(projectRoot, status.output_receipt.files, '실측 결과');
    required = {'reports/measured/input_provenance.json', ...
                'reports/measured/measured_vibration_replay.slx', ...
                'reports/measured/measured_motor_telemetry_replay.slx'};
    assert(all(ismember(required, verified)), 'Measured:IncompleteReceipt', ...
           '진동·모터 모델의 결과 지문이 필요합니다. 기본 옵션으로 RUN_MEASURED_STUDY를 다시 실행하세요.');
    provenance = jsondecode(fileread(fullfile(projectRoot, required{1})));
    assert(isfield(provenance, 'matlab_sources') && ~isempty(provenance.matlab_sources), ...
           'Measured:MissingSourceReceipt', '소스 지문이 없습니다. RUN_MEASURED_STUDY를 다시 실행하세요.');
    verify_files(projectRoot, provenance.files, '실측 입력/소스');
    goldenHash = verify_golden(projectRoot);
    outputFolder = fullfile(projectRoot, 'docs', 'images', 'matlab_exports');
    if ~isfolder(outputFolder)
        mkdir(outputFolder);
    end
    export_golden_tensors(reference, outputFolder);

    % [주3] 이번 성공 receipt에 든 PNG/FIG만 복사하여 폴더에 남은 과거 그림을 제외한다.
    copy_verified_figures(projectRoot, verified, outputFolder);
    export_verified_models(projectRoot, outputFolder);
    % 내보내는 동안 원본이 바뀐 경우에도 성공 메시지를 남기지 않는다.
    verify_files(projectRoot, status.output_receipt.files, '실측 결과');
    verify_files(projectRoot, provenance.files, '실측 입력/소스');
    assert(strcmp(goldenHash, verify_golden(projectRoot)), 'Measured:GoldenChanged', ...
           '내보내는 동안 Golden 소스가 바뀌었습니다. RUN_MATLAB_CHECKS부터 다시 실행하세요.');
    copyfile(statusPath, fullfile(outputFolder, 'measured_run_status.json'));
    fprintf('Actual MATLAB/Simulink exports: %s\n', outputFolder);
end

function paths = verify_files(projectRoot, files, context)
    % 파일 하나라도 없거나 달라졌으면 이전 성공 결과를 현재 결과처럼 내보내지 않는다.
    assert(isstruct(files) && ~isempty(files) && all(isfield(files, {'file', 'sha256'})), ...
           'Measured:InvalidReceipt', '%s 지문 형식이 없습니다. RUN_MEASURED_STUDY를 다시 실행하세요.', context);
    paths = {files.file};
    assert(numel(unique(paths)) == numel(paths), 'Measured:DuplicateReceipt', '중복 결과 지문입니다.');
    for itemIndex = 1:numel(files)
        path = fullfile(projectRoot, files(itemIndex).file);
        assert(isfile(path) && strcmp(measured_sha256(path), files(itemIndex).sha256), ...
               'Measured:StaleExport', '%s 파일이 없거나 변경됐습니다: %s. RUN_MEASURED_STUDY를 다시 실행하세요.', ...
               context, files(itemIndex).file);
    end
end

function hash = verify_golden(projectRoot)
    % 기존 gate는 읽기만 한다. 실제 검증이 만든 ZIP의 MAT/SLX와 현재 결과도 대조한다.
    marker = fullfile(projectRoot, 'reports', 'matlab.pass');
    archive = fullfile(projectRoot, 'reports', 'matlab_results.zip');
    assert(isfile(marker) && isfile(archive), 'Measured:MissingGoldenGate', ...
           '현재 소스의 Golden 검증 결과가 필요합니다. RUN_MATLAB_CHECKS를 실행하세요.');
    hash = source_digest(projectRoot);
    assert(strcmp(strtrim(fileread(marker)), hash), 'Measured:StaleGoldenGate', ...
           'Golden 검증 이후 소스가 바뀌었습니다. RUN_MATLAB_CHECKS를 다시 실행하세요.');
    temporary = tempname;
    mkdir(temporary);
    figureCleanup = onCleanup(@()rmdir(temporary, 's')); %#ok<NASGU>
    unzip(archive, temporary);
    archivedMarker = fullfile(temporary, 'reports', 'matlab.pass');
    assert(isfile(archivedMarker) && strcmp(strtrim(fileread(archivedMarker)), hash), ...
           'Measured:StaleGoldenArchive', 'Golden 결과 ZIP이 이전 소스입니다. RUN_MATLAB_CHECKS를 다시 실행하세요.');
    outputs = {'matlab_reference.mat', 'fourier_npu_algorithm.slx'};
    for itemIndex = 1:numel(outputs)
        actual = fullfile(projectRoot, 'reports', outputs{itemIndex});
        saved = fullfile(temporary, 'reports', outputs{itemIndex});
        assert(isfile(actual) && isfile(saved) && strcmp(measured_sha256(actual), measured_sha256(saved)), ...
               'Measured:ChangedGoldenOutput', 'Golden 결과가 검증 당시와 다릅니다: %s. RUN_MATLAB_CHECKS를 다시 실행하세요.', outputs{itemIndex});
    end
end

function export_golden_tensors(reference, outputFolder)
    % 기존 실측 16개 사례의 특징·은닉값·점수를 내보낸다.
    referenceValues = load(reference);
    figureHandle = figure('Color', 'w', 'Position', [80 80 1400 650]);
    figureCleanup = onCleanup(@()close(figureHandle));
    tiledlayout(figureHandle, 1, 3, 'TileSpacing', 'compact');
    % Golden의 마지막 4개는 합성 극값 시험이므로 대표 실측 그래프에는 첫 16개만 표시합니다.
    values = {referenceValues.expected_f(1:16, :), referenceValues.expected_h(1:16, :), referenceValues.expected_o(1:16, :)};
    titles = {'4 band features', '4 hidden activations', '2 output logits'};
    for itemIndex = 1:3
        nexttile;
        imagesc(values{itemIndex});
        colorbar;
        xlabel('Channel (MATLAB 1-based index)');
        ylabel('Recorded Golden case (1..16)');
        title(titles{itemIndex});
    end
    sgtitle('MATLAB reference: 16 recorded frames -> features -> hidden -> logits');
    exportgraphics(figureHandle, fullfile(outputFolder, 'npu_tensors_matlab.png'), 'Resolution', 180);
    savefig(figureHandle, fullfile(outputFolder, 'npu_tensors_matlab.fig'));
    clear cleanup;

end

function copy_verified_figures(projectRoot, verified, outputFolder)
    % 현재 실행 지문에 포함된 PNG·FIG만 복사한다.
    folders = {'vibration', 'motor'};
    for itemIndex = 1:numel(folders)
        target = fullfile(outputFolder, folders{itemIndex});
        if ~isfolder(target)
            mkdir(target);
        end
        copied = 0;
        for fileIndex = 1:numel(verified)
            [folder, name, ext] = fileparts(verified{fileIndex});
            if strcmp(strrep(folder, '\', '/'), ['reports/measured/' folders{itemIndex}]) && ...
                    any(strcmpi(ext, {'.png', '.fig'}))
                copyfile(fullfile(projectRoot, verified{fileIndex}), fullfile(target, [name ext]));
                copied = copied + 1;
            end
        end
        assert(copied > 0, '실측 그래프 지문이 없습니다: %s. RUN_MEASURED_STUDY를 다시 실행하세요.', folders{itemIndex});
    end
end

function export_verified_models(projectRoot, outputFolder)
    % 검증된 모델의 루트와 실측 하위 블록 화면을 내보낸다.
    models = {'fourier_npu_algorithm', 'measured_vibration_replay', 'measured_motor_telemetry_replay'};
    paths = {fullfile(projectRoot, 'reports'), fullfile(projectRoot, 'reports', 'measured'), fullfile(projectRoot, 'reports', 'measured')};
    for itemIndex = 1:numel(models)
        modelName = models{itemIndex};
        path = fullfile(paths{itemIndex}, [modelName '.slx']);
        assert(isfile(path), '모델이 없습니다: %s', path);
        alreadyLoaded = bdIsLoaded(modelName);
        if alreadyLoaded
            assert(strcmp(get_param(modelName, 'Dirty'), 'off') && ...
                   strcmp(strrep(get_param(modelName, 'FileName'), '\', '/'), strrep(path, '\', '/')), ...
                   'Measured:UnsavedModel', '검증 파일과 다른 열린 모델입니다. 수정 내용을 보존한 뒤 %s 모델을 닫고 다시 내보내세요.', modelName);
        end
        load_system(path);
        print(['-s' modelName], '-dpng', '-r180', fullfile(outputFolder, [modelName '.png']));
        % 루트뿐 아니라 FFT/NPU/품질/로깅 등 실제 Subsystem 내부도 각각 내보냅니다.
        if itemIndex == 2
            subsystems = find_system(modelName, 'SearchDepth', 1, 'BlockType', 'SubSystem');
            for fileIndex = 1:numel(subsystems)
                name = get_param(subsystems{fileIndex}, 'Name');
                print(['-s' subsystems{fileIndex}], '-dpng', '-r180', fullfile(outputFolder, [name '.png']));
            end
        end
        if ~alreadyLoaded
            close_system(modelName, 0);
        end
    end
end

function RUN_MATLAB_CHECKS()
    % RUN_MATLAB_CHECKS 저장된 Golden 값과 MATLAB·Simulink의 정수 결과를 비교한다.
    % 입력 없음. data/의 20개 프레임과 기존 MEM 기준값을 사용한다.
    % 출력 reports/matlab_reference.mat, 모델, 검증 마커와 다운로드용 ZIP.

    %% 1. 실행 폴더·캐시·현재 소스 지문 준비
    projectRoot = fileparts(mfilename('fullpath'));
    previousFolder = pwd;
    folderCleanup = onCleanup(@() cd(previousFolder)); %#ok<NASGU>
    cd(projectRoot);
    addpath(fullfile(projectRoot, 'matlab'));
    outputFolder = fullfile(projectRoot, 'reports');
    if ~isfolder(outputFolder)
        mkdir(outputFolder);
    end
    Simulink.fileGenControl('set', ...
                            'CacheFolder', fullfile(outputFolder, 'sim_cache'), ...
                            'CodeGenFolder', fullfile(outputFolder, 'sim_codegen'), 'createDir', true);
    sourceHash = source_digest(projectRoot);
    markerPath = fullfile(outputFolder, 'matlab.pass');
    if isfile(markerPath)
        delete(markerPath);
    end

    %% 2. 저장된 모델·입력·중간값 읽기
    model = jsondecode(fileread(fullfile(projectRoot, 'data', 'model.json')));
    inputFrames = readmatrix(fullfile(projectRoot, 'data', 'cases.csv'));
    expectedFeatures = reshape(read_hex('features.mem', 8, false), 4, []).';
    expectedHidden = reshape(read_hex('hidden.mem', 8, true), 4, []).';
    expectedLogits = reshape(read_hex('logits.mem', 8, true), 2, []).';
    expectedReal = reshape(read_hex('fft_re.mem', 16, true), 64, []).';
    expectedImag = reshape(read_hex('fft_im.mem', 16, true), 64, []).';
    frameCount = size(inputFrames, 1);

    %% 3. MATLAB 계산의 FFT·특징·층별 정수값 비교
    for frameIndex = 1:frameCount
        result = infer_vibration_frame(inputFrames(frameIndex, :), model);
        fftMatches = isequal(result.fft_real.', expectedReal(frameIndex, :)) && ...
                     isequal(result.fft_imag.', expectedImag(frameIndex, :));
        npuMatches = isequal(result.features.', expectedFeatures(frameIndex, :)) && ...
                     isequal(result.hidden.', expectedHidden(frameIndex, :)) && ...
                     isequal(result.logits.', expectedLogits(frameIndex, :));
        assert(fftMatches, 'FFT Golden mismatch at case %d', frameIndex);
        assert(npuMatches, 'NPU Golden mismatch at case %d', frameIndex);
    end

    %% 4. 같은 입력의 Simulink 출력 점수 비교
    assignin('base', 'VIB_MODEL', model);
    assignin('base', 'VIB_INPUT', inputFrames(1, :).');
    build_model(outputFolder);
    for frameIndex = 1:frameCount
        assignin('base', 'VIB_INPUT', inputFrames(frameIndex, :).');
        simulationOutput = sim('fourier_npu_algorithm', 'ReturnWorkspaceOutputs', 'on');
        actualLogits = double(reshape(simulationOutput.get('sl_logits'), 1, []));
        assert(numel(actualLogits) == 2 && ...
               isequal(actualLogits, expectedLogits(frameIndex, :)), ...
               'Simulink NPU mismatch at case %d', frameIndex);
        fprintf('Fourier Simulink %d/%d PASS\n', frameIndex, frameCount);
    end

    %% 5. 기존 MAT 필드명으로 저장하고 검증 지문 발행
    reference = struct('M', model, 'expected_f', expectedFeatures, ...
                       'expected_h', expectedHidden, 'expected_o', expectedLogits, ...
                       'expected_r', expectedReal, 'expected_i', expectedImag);
    save(fullfile(outputFolder, 'matlab_reference.mat'), '-struct', 'reference');
    close_system('fourier_npu_algorithm', 0);
    assert(strcmp(sourceHash, source_digest(projectRoot)), ...
           'Source changed during validation; rerun.');
    write_marker(markerPath, sourceHash);
    zip(fullfile(outputFolder, 'matlab_results.zip'), ...
        {'reports/matlab.pass', 'reports/matlab_reference.mat', ...
         'reports/fourier_npu_algorithm.slx'}, projectRoot);
    fprintf('MATLAB/SIMULINK PASS. Download reports/matlab_results.zip.\n');
end

function write_marker(path, value)
    % 현재 소스 지문은 전체 MATLAB·Simulink 비교가 통과한 뒤에만 기록한다.
    file = fopen(path, 'w');
    assert(file >= 0, 'Cannot write marker');
    fileCleanup = onCleanup(@() fclose(file)); %#ok<NASGU>
    fprintf(file, '%s\n', value);
end

function values = read_hex(name, bits, signedValue)
    % MEM의 16진수 코드를 읽고 부호 비트가 켜진 값을 2의 보수로 변환한다.
    values = sscanf(fileread(fullfile('data', name)), '%x');
    if signedValue
        negative = values >= 2^(bits - 1);
        values(negative) = values(negative) - 2^bits;
    end
end

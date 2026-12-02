function verify_readable_math(projectRoot, workFolder)
    % VERIFY_READABLE_MATH 정리 전후의 실제 MATLAB 함수와 독립 기준값을 비교한다.
    % MATLAB 또는 GNU Octave에서 실행한다. Simulink 실행 검사는 별도다.

    addpath(fullfile(projectRoot, 'matlab'));
    addpath(fullfile(projectRoot, 'matlab', 'measured'));
    addpath(workFolder);
    inputs = load(fullfile(workFolder, 'inputs.mat'));
    model = jsondecode(fileread(fullfile(projectRoot, 'data', 'model.json')));
    assignin('base', 'VIB_MODEL', model);

    %% 1. FFT 성분·특징·은닉값·점수·클래스의 완전 일치
    frameCount = size(inputs.frames, 1);
    for frameIndex = 1:frameCount
        rawSamples = inputs.frames(frameIndex, :);
        [oldReal, oldImag, oldFeatures] = fft64_before(rawSamples);
        [oldHidden, oldLogits, oldClass] = npu_before(oldFeatures, model);
        original = [oldReal; oldImag; oldFeatures; oldHidden; oldLogits; oldClass];

        % 행과 열 입력을 번갈아 넣어 기존 인터페이스도 확인한다.
        if mod(frameIndex, 2) == 0
            rawSamples = rawSamples.';
        end
        result = infer_vibration_frame(rawSamples, model);
        actual = [result.fft_real; result.fft_imag; result.features; ...
                  result.hidden; result.logits; result.class_id];
        assert(isequal(actual, original), ...
               'Before/after mismatch at frame %d', frameIndex);
        assert(isequal(actual.', inputs.expected(frameIndex, :)), ...
               'Independent integer reference mismatch at frame %d', frameIndex);
    end
    fprintf('PASS integer pipeline: %d frames, 139 values each\n', frameCount);

    %% 2. Simulink 어댑터 함수와 배치 처리의 배열 방향 확인
    recordedIndices = 21:380;
    batch = infer_vibration_frames(inputs.frames(recordedIndices, :), model);
    for rowIndex = 1:numel(recordedIndices)
        frameIndex = recordedIndices(rowIndex);
        expected = inputs.expected(frameIndex, :);
        components = fourier_fft_sl(inputs.frames(frameIndex, :).');
        features = fourier_features_sl(components);
        hidden = fourier_hidden_sl(features);
        logits = fourier_logits_sl(hidden);
        assert(isequal([components; features; hidden; logits].', expected(1:138)));
        actualBatch = [batch.fft_real(rowIndex, :), batch.fft_imag(rowIndex, :), ...
                       batch.features(rowIndex, :), batch.hidden(rowIndex, :), ...
                       batch.logits(rowIndex, :), batch.classes(rowIndex)];
        assert(isequal(actualBatch, expected));
    end
    fprintf('PASS adapters and batch: %d recorded frames\n', numel(recordedIndices));

    %% 3. 기존 MEM 파일의 20개 Golden 중간값 비교
    names = {'fft_re.mem', 'fft_im.mem', 'features.mem', 'hidden.mem', 'logits.mem'};
    widths = [64, 64, 4, 4, 2];
    bits = [16, 16, 8, 8, 8];
    signedValues = [true, true, false, true, true];
    firstColumn = 1;
    for fileIndex = 1:numel(names)
        path = fullfile(projectRoot, 'data', names{fileIndex});
        values = sscanf(fileread(path), '%x');
        if signedValues(fileIndex)
            negative = values >= 2^(bits(fileIndex) - 1);
            values(negative) = values(negative) - 2^bits(fileIndex);
        end
        golden = reshape(values, widths(fileIndex), []).';
        lastColumn = firstColumn + widths(fileIndex) - 1;
        assert(isequal(golden, inputs.expected(1:20, firstColumn:lastColumn)));
        firstColumn = lastColumn + 1;
    end
    fprintf('PASS archived Golden MEM: 20 fixtures\n');

    %% 4. 음수 내림·포화·동점을 포함한 층별 경계값 비교
    for modelIndex = 1:numel(inputs.layer_models)
        testModel = inputs.layer_models(modelIndex);
        features = inputs.layer_features(modelIndex, :).';
        [oldHidden, oldLogits, oldClass] = npu_before(features, testModel);
        [hidden, logits, classId] = npu_int8(features, testModel);
        assert(isequal([hidden; logits; classId], [oldHidden; oldLogits; oldClass]));

        % Simulink에 삽입하는 코드 문자열도 실제 .m 함수로 실행해 비교한다.
        hiddenName = sprintf('generated_hidden_%d', modelIndex);
        outputName = sprintf('generated_output_%d', modelIndex);
        hiddenScript = npu_layer_script(testModel.w1, testModel.b1, ...
                                        testModel.shift1, 0, 127, 'f', 'h');
        outputScript = npu_layer_script(testModel.w2, testModel.b2, ...
                                        testModel.shift2, -128, 127, 'h', 'o');
        write_generated_function(workFolder, hiddenName, hiddenScript);
        write_generated_function(workFolder, outputName, outputScript);
        generatedHidden = feval(hiddenName, features);
        generatedLogits = feval(outputName, generatedHidden);
        assert(isequal([generatedHidden; generatedLogits], [oldHidden; oldLogits]));
    end
    fprintf('PASS layer boundary cases: %d models\n', numel(inputs.layer_models));

    %% 5. 실측 진동 통계·PSD·타이밍 결과의 완전 일치
    for runIndex = 1:numel(inputs.recorded_runs)
        recordedRun = inputs.recorded_runs(runIndex);
        original = analyze_recorded_before(recordedRun, 1000);
        actual = analyze_recorded_frames(recordedRun, 1000);
        assert(isequaln(actual, original), 'Recorded statistics mismatch: %d', runIndex);
    end
    fprintf('PASS recorded statistics: %d runs (including constant-frame boundary)\n', ...
            numel(inputs.recorded_runs));
end

function write_generated_function(folder, name, script)
    path = fullfile(folder, [name '.m']);
    file = fopen(path, 'w');
    assert(file >= 0, 'Cannot create generated function: %s', path);
    fileCleanup = onCleanup(@() fclose(file)); %#ok<NASGU>
    fprintf(file, '%s', strrep(script, 'fcn(', [name '(']));
end

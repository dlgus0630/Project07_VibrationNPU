function verify_matlab_modules(projectRoot, workFolder)
    % VERIFY_MATLAB_MODULES 모듈 정리 전후의 수치·프레임·상태 동작을 비교한다.
    % GNU Octave 또는 MATLAB의 수치 함수 검사다. GUI·Simulink 실행과 구분한다.
    addpath(fullfile(projectRoot, 'matlab'));
    addpath(fullfile(projectRoot, 'matlab', 'measured'));
    addpath(fullfile(projectRoot, 'matlab', 'research'));
    addpath(workFolder);
    inputs = load(fullfile(workFolder, 'inputs.mat'));
    parameters = vib3d_parameters();
    assert(isequaln(parameters, parameters_before()));

    %% TC1. 물리 행렬·가진력·주파수 응답
    counts.mechanical_variants = check_mechanical_modules(parameters);

    %% TC2. 짝수·홀수 창과 단일·다중 채널 스펙트럼
    counts.spectral_cases = check_spectral_module(parameters);

    %% TC3. 연속 판정·watchdog·명시적 해제의 상태 전이
    counts.policy_steps = check_policy_module();

    %% TC4. 불완전 프레임과 완성 프레임의 판정 시점
    counts.framing_lengths = check_framing_module(projectRoot, parameters, inputs.frames);

    %% TC5. 원본 모터 기록의 모든 통계 필드
    counts.motor_captures = check_motor_statistics(inputs.motor_records);

    %% TC6. 블록 내부 센서 변환·프레임 버퍼·실측 품질 코드
    counts.quality_frames = check_generated_blocks(workFolder, parameters, inputs);

    %% TC7. 애니메이션의 회전·지지대 곡선 수치
    counts.geometry_cases = check_geometry_math();
    file = fopen(fullfile(workFolder, 'counts.json'), 'w');
    assert(file >= 0);
    cleanup = onCleanup(@() fclose(file)); %#ok<NASGU>
    fprintf(file, '%s\n', jsonencode(counts));
end

function count = check_mechanical_modules(parameters)
    scenarios = {'normal', 'unbalance', 'misalignment', 'ripple'};
    for variantIndex = 1:4
        variant = parameters;
        variant.duration = 0.2;
        variant.mass = parameters.mass * (0.75 + 0.25 * variantIndex);
        variant.mount.stiffness = parameters.mount.stiffness * (0.8 + 0.1 * variantIndex);
        oldPlant = plant_before(variant);
        newPlant = vib3d_plant_matrices(variant);
        assert(isequaln(newPlant, oldPlant), 'Mechanical matrix mismatch');
        for scenarioIndex = 1:numel(scenarios)
            oldInput = excitation_before(variant, scenarios{scenarioIndex});
            newInput = vib3d_excitation(variant, scenarios{scenarioIndex});
            assert(isequaln(newInput, oldInput), 'Excitation mismatch');
        end
        [oldFrequency, oldResponse, oldAxis] = frf_before(variant, oldPlant);
        [frequency, response, forceAxis] = vib3d_frequency_response(variant, newPlant);
        assert(isequaln(frequency, oldFrequency) && isequaln(response, oldResponse));
        assert(isequal(forceAxis, oldAxis));
    end
    count = 4;
    fprintf('PASS mechanical variants: %d; 16 excitations; 8004 FRF rows\n', count);
end

function count = check_spectral_module(parameters)
    count = 0;
    sampleIndex = (0:1023).';
    signals = [sin(sampleIndex / 7), cos(sampleIndex / 19), (-1).^sampleIndex];
    for channelCount = [1, 3]
        for windowLength = [8, 63, 64, 255, 256, 1024]
            for overlap = [0, 0.5, 0.875]
                before = spectral_before(signals(:, 1:channelCount), parameters.fs, windowLength, overlap);
                after = vib3d_spectral(signals(:, 1:channelCount), parameters.fs, windowLength, overlap);
                assert(isequaln(after, before), 'Spectrum mismatch');
                count = count + 1;
            end
        end
    end
    fprintf('PASS spectral cases: %d\n', count);
end

function count = check_policy_module()
    rng(20261203, 'twister');
    before = zeros(5, 1);
    after = before;
    count = 5000;
    for stepIndex = 1:count
        classId = double(rand() > 0.4);
        frameValid = rand() > 0.3;
        heartbeat = rand() > 0.8;
        armed = rand() > 0.1;
        clearRequest = rand() > 0.98;
        duty = 1.4 * rand() - 0.2;
        [before, oldOutput] = supervisor_before(before, classId, frameValid, ...
                                                heartbeat, armed, clearRequest, duty, 7);
        [after, newOutput] = vib3d_supervisor_step(after, classId, frameValid, ...
                                                   heartbeat, armed, clearRequest, duty, 7);
        assert(isequaln(after, before) && isequaln(newOutput, oldOutput), 'Policy mismatch');
    end
    fprintf('PASS policy steps: %d\n', count);
end

function count = check_framing_module(projectRoot, parameters, frames)
    model = jsondecode(fileread(fullfile(projectRoot, 'data', 'model.json')));
    rawValues = reshape(frames.', [], 1);
    lengths = [1, 63, 64, 65, 127, 128, 513];
    for sampleCount = lengths
        input.raw = int16([rawValues(1:sampleCount), zeros(sampleCount, 2)]);
        input.t = (0:sampleCount - 1).' / parameters.fs;
        before = classify_before(input, parameters, model);
        after = vib3d_classify(input, parameters, model);
        assert(isequaln(after, before), 'Framing or held class mismatch');
    end
    count = numel(lengths);
    fprintf('PASS framing lengths: %d\n', count);
end

function count = check_motor_statistics(records)
    for recordIndex = 1:numel(records)
        before = motor_metrics_before(records{recordIndex});
        after = motor_record_metrics(records{recordIndex});
        assert(isequaln(after, before), 'Motor statistics mismatch');
    end
    % Zero target, disabled and faulted captures keep tracking metrics undefined.
    inactive = records{1};
    inactive.table.reference_q12(:) = 0;
    assert(isequaln(motor_record_metrics(inactive), motor_metrics_before(inactive)));
    count = numel(records);
    fprintf('PASS motor captures: %d and no-tracking boundary\n', count);
end

function count = check_generated_blocks(workFolder, parameters, inputs)
    write_block(workFolder, 'quality_before', make_quality_before());
    write_block(workFolder, 'frame_before', make_frame_before(parameters));
    write_block(workFolder, 'frame_after', make_frame_after(parameters));
    write_block(workFolder, 'sensor_before', make_sensor_before(parameters));
    write_block(workFolder, 'sensor_after', make_sensor_after(parameters));
    rehash;
    for frameIndex = 1:size(inputs.frames, 1)
        raw = inputs.frames(frameIndex, :).';
        intervals = inputs.intervals(frameIndex, :).';
        assert(isequaln(measured_frame_quality(raw, intervals), quality_before(raw, intervals)));
        assert(isequaln(sensor_after([raw(1); -raw(2); 1e9]), sensor_before([raw(1); -raw(2); 1e9])));
    end
    for sampleIndex = 1:193
        raw = [inputs.frames(1, mod(sampleIndex - 1, 64) + 1); 0; 0];
        [oldFrame, oldValid] = frame_before(raw);
        [newFrame, newValid] = frame_after(raw);
        assert(isequal(newFrame, oldFrame) && isequal(newValid, oldValid));
    end
    count = size(inputs.frames, 1);
    fprintf('PASS quality/sensor frames: %d; frame buffer samples: 193\n', count);
end

function count = check_geometry_math()
    for value = [-pi, -0.05, 0, 0.05, pi]
        angles = [value, value / 2, -value / 3];
        assert(isequaln(rotation_zyx_after(angles), rotation_zyx_before(angles)));
        [oldX, oldY, oldZ] = spring_curve_before([0 0 0], [0.02 value 0.1], 0.004, 6);
        [newX, newY, newZ] = spring_curve_after([0 0 0], [0.02 value 0.1], 0.004, 6);
        assert(isequaln([newX newY newZ], [oldX oldY oldZ]));
    end
    count = 5;
    fprintf('PASS geometry cases: %d\n', count);
end

function write_block(folder, name, script)
    file = fopen(fullfile(folder, [name '.m']), 'w');
    assert(file >= 0);
    cleanup = onCleanup(@() fclose(file)); %#ok<NASGU>
    fprintf(file, '%s', strrep(script, 'fcn(', [name '(']));
end

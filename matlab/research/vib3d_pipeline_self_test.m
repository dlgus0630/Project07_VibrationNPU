function report = vib3d_pipeline_self_test(projectRoot)
    % [읽기 안내] 기존 FFT/NPU 기준 벡터와 안전 정책의 경계 조건을 확인합니다.
    % 입력 root는 data 폴더를 가진 프로젝트 경로, 출력 report는 기준 사례 수와
    % 정책 검사 통과 여부입니다. 실패하면 assert가 오류를 내어 실행을 중단합니다.
    % [주1] 기준 벡터 일치는 정수 연산의 재현성 검사입니다. 실제 고장 진단 정확도나
    % RTL의 모든 클럭 동작, 모터의 실제 안전 정지 성능까지 입증하지는 않습니다.
    % Independent supplied hex vectors plus policy boundary inputFrames.
    %% TC1: 기존 Golden 파일의 모든 정수 중간값
    model = jsondecode(fileread(fullfile(projectRoot, 'data', 'model.json')));
    inputFrames = readmatrix(fullfile(projectRoot, 'data', 'cases.csv'));
    names = {'fft_re.mem', 'fft_im.mem', 'features.mem', 'hidden.mem', 'logits.mem'};
    fieldWidths = [64 64 4 4 2];
    fieldBits = [16 16 8 8 8];
    signedFields = [true true false true true];
    % [주2] 파일별로 FFT 실수부/허수부 64개, 특징 4개, 은닉값 4개, logit 2개입니다.
    % 16진수 파일에는 부호가 직접 보이지 않아 signedFields 항목만 2의 보수로 해석합니다.
    expected = cell(1, 5);
    for fieldIndex = 1:5
        hexValues = sscanf(fileread(fullfile(projectRoot, 'data', names{fieldIndex})), '%x');
        if signedFields(fieldIndex)
            hexValues(hexValues >= 2^(fieldBits(fieldIndex) - 1)) = hexValues(hexValues >= 2^(fieldBits(fieldIndex) - 1)) - 2^fieldBits(fieldIndex);
        end
        expected{fieldIndex} = reshape(hexValues, fieldWidths(fieldIndex), [])';
    end
    for caseIndex = 1:size(inputFrames, 1)
        % 최종 클래스만 맞으면 중간 계산 오류가 숨을 수 있어 각 단계의 모든 값을 비교합니다.
        % isequal을 쓰므로 허용 오차를 둔 근사가 아니라 정수값의 완전 일치가 기준입니다.
        [fftReal, fftImag, features] = fft64_fixed(inputFrames(caseIndex, :));
        [hiddenValues, outputLogits] = npu_int8(features, model);
        actual = {fftReal, fftImag, features, hiddenValues, outputLogits};
        for fieldIndex = 1:5
            assert(isequal(actual{fieldIndex}(:)', expected{fieldIndex}(caseIndex, :)), ...
                   'Research:GoldenMismatch', 'Golden %s, case %d.', names{fieldIndex}, caseIndex);
        end
    end
    %% TC2: 경고·제한·래치·명시적 해제
    policyState = zeros(5, 1);
    % [주3] 연속 이상 1회는 경고, 2회는 25% 제한, 정상 판정은 연속 횟수 초기화입니다.
    % 이후 연속 3회 이상으로 래치를 걸고, 정상 판정만으로 풀리지 않는지 확인합니다.
    [policyState, policyOutput] = vib3d_supervisor_step(policyState, 1, true, true, true, false, 0.5, 500);
    assert(policyOutput(2) == 1 && policyOutput(3) == 0 && policyOutput(6) == 0.5);
    [policyState, policyOutput] = vib3d_supervisor_step(policyState, 1, true, true, true, false, 0.5, 500);
    assert(policyOutput(3) == 1 && policyOutput(6) == 0.25);
    [policyState, policyOutput] = vib3d_supervisor_step(policyState, 0, true, true, true, false, 0.5, 500);
    assert(policyOutput(1) == 0 && policyOutput(2) == 0 && policyOutput(6) == 0.5);
    for caseIndex = 1:3
        [policyState, policyOutput] = vib3d_supervisor_step(policyState, 1, true, true, true, false, 0.5, 500);
    end
    assert(policyOutput(4) == 1 && policyOutput(5) == 1 && policyOutput(6) == 0);
    [policyState, policyOutput] = vib3d_supervisor_step(policyState, 0, true, true, true, false, 0.5, 500);
    assert(policyOutput(4) == 1 && policyOutput(6) == 0, 'Normal class must not clear a latch.');
    [policyState, policyOutput] = vib3d_supervisor_step(policyState, 0, false, true, false, true, 0.5, 500);
    % [주4] 명시적 해제 후에도 누적 이상 횟수는 남아야 합니다.
    % watchdog는 499회째까지 유지, 500회째 정지하는 경계를 검사합니다.
    % 500샘플이 500 ms가 되는 것은 샘플링 주파수가 1 kHz일 때입니다.
    assert(policyOutput(4) == 0 && policyOutput(7) == 5, 'Clear must retain abnormal lifetime count.');
    %% TC3: watchdog 499/500 샘플 경계
    for caseIndex = 1:499
        [policyState, policyOutput] = vib3d_supervisor_step(policyState, 0, false, false, true, false, 0.5, 500);
    end
    assert(policyOutput(4) == 0);
    [~, policyOutput] = vib3d_supervisor_step(policyState, 0, false, false, true, false, 0.5, 500);
    assert(policyOutput(4) == 1 && policyOutput(5) == 2, 'Watchdog boundary mismatch.');
    report = struct('golden_cases', size(inputFrames, 1), 'policy_tests_passed', true);
end

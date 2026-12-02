function result = RUN_VIBRATION_FRAME(runIndex, frameIndex)
    % RUN_VIBRATION_FRAME 실측 프레임 하나의 처리 과정을 순서대로 살펴본다.
    % 입력 runIndex/frameIndex : MATLAB의 1부터 시작하는 실험·프레임 번호.
    % 출력 result : 입력 원본과 FFT·특징·은닉값·점수·클래스.
    % 예: result = RUN_VIBRATION_FRAME(1, 1);

    %% 1. 실행 경로와 선택할 프레임 준비
    if nargin < 1
        runIndex = 1;
    end
    if nargin < 2
        frameIndex = 1;
    end
    projectRoot = fileparts(mfilename('fullpath'));
    addpath(fullfile(projectRoot, 'matlab'));
    addpath(fullfile(projectRoot, 'matlab', 'measured'));

    %% 2. 실측 원본 읽기
    dataset = load_measured_vibration(projectRoot);
    recordedRun = dataset.runs(runIndex);
    rawSamples = recordedRun.raw(frameIndex, :);

    %% 3. FFT -> 대역 특징 -> 정수 신경망
    result = infer_vibration_frame(rawSamples, dataset.model);

    %% 4. 결과를 원본 실험·프레임과 연결
    result.run_id = recordedRun.run_id;
    result.window_id = recordedRun.window_id(frameIndex);
    result.true_label = recordedRun.label;
    result.raw_samples = rawSamples;
end

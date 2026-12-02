function results = infer_vibration_frames(rawFrames, model)
    % INFER_VIBRATION_FRAMES 각 행의 원본 64개를 독립적으로 추론한다.
    % 입력 rawFrames : [프레임 수 x 64] 원시 counts, model : 정수 신경망.
    % 출력 results   : 행별 FFT·특징·은닉값·점수·클래스 행렬.

    %% 1. 프레임별 출력 공간 준비
    frameCount = size(rawFrames, 1);
    results.fft_real = zeros(frameCount, 64);
    results.fft_imag = zeros(frameCount, 64);
    results.features = zeros(frameCount, 4);
    results.hidden = zeros(frameCount, 4);
    results.logits = zeros(frameCount, 2);
    results.classes = zeros(frameCount, 1);

    %% 2. 입력 순서대로 독립 프레임 처리
    for frameIndex = 1:frameCount
        frame = infer_vibration_frame(rawFrames(frameIndex, :), model);
        results.fft_real(frameIndex, :) = frame.fft_real.';
        results.fft_imag(frameIndex, :) = frame.fft_imag.';
        results.features(frameIndex, :) = frame.features.';
        results.hidden(frameIndex, :) = frame.hidden.';
        results.logits(frameIndex, :) = frame.logits.';
        results.classes(frameIndex) = frame.class_id;
    end
end

function result = infer_vibration_frame(rawSamples, model)
    % INFER_VIBRATION_FRAME 한 프레임의 FFT·특징·신경망 결과를 계산한다.
    % 입력  rawSamples : 원시 센서 정수값 64개 [counts], DC 포함.
    %       model      : 학습된 정수 신경망 계수.
    % 출력  result     : FFT 실수/허수, 특징, 은닉값, 점수, 최종 클래스.

    %% 1. 주파수 특징 계산
    [fftReal, fftImag, bandFeatures] = fft64_fixed(rawSamples);

    %% 2. 정수 신경망 추론
    [hiddenValues, outputLogits, classId] = npu_int8(bandFeatures, model);

    %% 3. 각 계산 단계의 관측값 반환
    result.fft_real = fftReal;
    result.fft_imag = fftImag;
    result.features = bandFeatures;
    result.hidden = hiddenValues;
    result.logits = outputLogits;
    result.class_id = classId;
end

function bandFeatures = fourier_features_sl(fftComponents)
    % FOURIER_FEATURES_SL Simulink FFT 버스를 대역 특징 계산에 연결한다.
    % 입력  fftComponents : [실수부 64개; 허수부 64개].
    % 출력  bandFeatures  : 4x1 정수 특징, 범위 0..127.

    fftReal = fftComponents(1:64);
    fftImag = fftComponents(65:128);
    bandFeatures = band_features_fixed(fftReal, fftImag);
end

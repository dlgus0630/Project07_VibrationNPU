function fftComponents = fourier_fft_sl(rawSamples)
    % FOURIER_FFT_SL Simulink FFT 블록의 입출력 형태를 맞춘다.
    % 입력  rawSamples    : 원본 정수 64개, DC 포함.
    % 출력  fftComponents : 128x1. 앞 64개는 실수부, 뒤 64개는 허수부.

    [fftReal, fftImag] = fft64_fixed(rawSamples);
    fftComponents = [fftReal; fftImag];
end

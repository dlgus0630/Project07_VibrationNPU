function bandFeatures = band_features_fixed(fftReal, fftImag)
    % BAND_FEATURES_FIXED FFT 성분에서 NPU용 특징 4개를 추출한다.
    % 입력  fftReal/fftImag : 64개 FFT 실수부/허수부 [입력 정수 코드 단위].
    % 출력  bandFeatures   : 4x1 정수 특징, 각 값 0..127.
    % 대역  bin 1..6 / 7..12 / 13..20 / 21..31.

    %% 1. 주파수 대역과 출력 준비
    bandLimits = [1 6; 7 12; 13 20; 21 31];
    bandCount = size(bandLimits, 1);
    bandFeatures = zeros(bandCount, 1);

    %% 2. 각 대역의 |실수부| + |허수부|를 누적
    for bandIndex = 1:bandCount
        firstBin = bandLimits(bandIndex, 1);
        lastBin = bandLimits(bandIndex, 2);
        matlabIndices = (firstBin:lastBin) + 1;

        realMagnitude = abs(fftReal(matlabIndices));
        imagMagnitude = abs(fftImag(matlabIndices));
        bandMagnitude = sum(realMagnitude + imagMagnitude);

        %% 3. 5비트 축소와 NPU 입력 범위 포화
        scaledMagnitude = floor(bandMagnitude / 32);
        bandFeatures(bandIndex) = min(127, scaledMagnitude);
    end
end

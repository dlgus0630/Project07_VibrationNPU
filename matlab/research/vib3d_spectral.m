function spectrum = vib3d_spectral(samples, sampleRateHz, segmentLength, overlapFraction)
    % [읽기 안내] 신호를 짧은 구간으로 나누어 주파수별 세기와 시간 변화를 봅니다.
    % 입력 x는 N×채널수, fs는 샘플링 주파수(Hz), segment_length는 구간 샘플 수,
    % overlap_fraction은 구간 중첩 비율입니다. 각 열은 하나의 센서 축입니다.
    % 출력 psd는 주파수×채널, stft_psd는 주파수×시간구간×채널 배열입니다.
    % x가 가속도(m/s^2)이면 PSD 단위는 (m/s^2)^2/Hz이며 진폭 자체가 아닙니다.
    % VIB3D_SPECTRAL One-sided, Hann-window Welch PSD/STFT without toolboxes.
    % Columns are channels. Each segment has its own mean removed. PSD is
    % |FFT(hannWindow*samples)|^2/(sampleRateHz*sum(hannWindow.^2)), doubled except DC and even-length Nyquist.
    % Integrating PSD over frequency yields mean-square windowed acceleration.
    % Overlapping segments are correlated; no confidence intervals are claimed.
    samples = double(samples);
    if isvector(samples)
        samples = samples(:);
    end
    assert(size(samples, 1) >= 8 && all(isfinite(samples(:))) && sampleRateHz > 0);
    windowLength = min(floor(segmentLength), size(samples, 1));
    assert(windowLength >= 8 && overlapFraction >= 0 && overlapFraction < 1);
    hopSamples = max(1, round(windowLength * (1 - overlapFraction)));
    % [주1] hop은 다음 창으로 이동할 샘플 수입니다. 중첩을 늘리면 시간축이
    % 촘촘해지지만 이웃 구간은 독립 표본이 아니므로 정보량이 같은 비율로 늘지 않습니다.
    segmentStarts = 1:hopSamples:(size(samples, 1) - windowLength + 1);
    hannWindow = 0.5 - 0.5 * cos(2 * pi * (0:windowLength - 1)' / windowLength); % Periodic Hann, explicit convention.
    % Hann 창은 구간 양 끝을 부드럽게 줄여 주파수 누설을 완화합니다.
    % 각 창의 평균도 빼서 큰 DC 성분이 진동 해석을 가리지 않게 합니다.
    frequencyBinCount = floor(windowLength / 2) + 1;
    segmentPsd = zeros(frequencyBinCount, numel(segmentStarts), size(samples, 2));
    for segmentIndex = 1:numel(segmentStarts)
        segment = samples(segmentStarts(segmentIndex) + (0:windowLength - 1), :);
        segment = bsxfun(@minus, segment, mean(segment, 1));
        fftValues = fft(bsxfun(@times, segment, hannWindow), windowLength, 1);
        oneSidedPsd = abs(fftValues(1:frequencyBinCount, :)).^2 / (sampleRateHz * sum(hannWindow.^2));
        % [주2] sampleRateHz*sum(hannWindow.^2)로 나누어 샘플링 주파수와 창의 에너지를 보정합니다.
        % 양수 주파수만 남겼으므로 짝인 음수 주파수의 전력을 2배로 합칩니다.
        % DC와 짝수 길이의 Nyquist 성분은 짝이 없어서 2배로 만들지 않습니다.
        if mod(windowLength, 2) == 0
            oneSidedPsd(2:end - 1, :) = 2 * oneSidedPsd(2:end - 1, :);
        else
            oneSidedPsd(2:end, :) = 2 * oneSidedPsd(2:end, :);
        end
        segmentPsd(:, segmentIndex, :) = reshape(oneSidedPsd, [frequencyBinCount 1 size(samples, 2)]);
    end
    spectrum.frequency = (0:frequencyBinCount - 1)' * sampleRateHz / windowLength;
    % [주3] 창별 PSD를 평균한 것이 Welch PSD, 창별로 남긴 것이 STFT 전력 지도입니다.
    % sum(psd)*df는 창 가중 평균제곱에 대응하며, sqrt로 RMS 크기를 해석합니다.
    % PSD 봉우리 하나의 높이를 정현파 진폭으로 바로 읽으면 안 됩니다.
    spectrum.psd = reshape(mean(segmentPsd, 2), frequencyBinCount, size(samples, 2));
    spectrum.stft_psd = segmentPsd;
    spectrum.time = ((segmentStarts - 1) + (windowLength - 1) / 2)' / sampleRateHz;
    spectrum.df = sampleRateHz / windowLength;
    spectrum.enbw_hz = sampleRateHz * sum(hannWindow.^2) / sum(hannWindow)^2;
    % [주4] df=sampleRateHz/L은 주파수 칸 간격입니다. ENBW는 창이 잡음을 받아들이는
    % 유효 대역폭으로, 여기의 주기적 Hann 창은 1.5*df입니다.
    spectrum.segment_length = windowLength;
    spectrum.hop = hopSamples;
    spectrum.segments = numel(segmentStarts);
end

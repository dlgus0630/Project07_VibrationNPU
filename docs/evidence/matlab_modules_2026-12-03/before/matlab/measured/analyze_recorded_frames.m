function signals = analyze_recorded_frames(recordedRun, sampleRateHz)
    % ANALYZE_RECORDED_FRAMES 원본 프레임의 품질 통계와 진단용 PSD를 계산한다.
    % 입력 recordedRun : 원본 raw/dt/시각, sampleRateHz : 명목 샘플링률 [Hz].
    % 출력 signals : DC·RMS·파고율·타이밍 통계와 periodic-Hann PSD [counts^2/Hz].

    %% 1. 프레임 길이와 진단용 창 준비
    rawFrames = recordedRun.raw;
    sampleCount = size(rawFrames, 2);
    frequencyHz = (0:sampleCount / 2) * sampleRateHz / sampleCount;
    hannPeriodic = 0.5 - 0.5 * cos(2 * pi * (0:sampleCount - 1) / sampleCount);
    hannEnergy = sum(hannPeriodic.^2);
    %% 2. 평균·진동 크기·포화 통계
    frameMean = mean(rawFrames, 2);
    % 평균 제거는 진동 크기를 보는 진단용입니다. 정수 추론에는 원본 값을 사용합니다.
    % AC RMS는 평균 주변의 흔들림, raw RMS는 평균 성분까지 포함한 전체 크기입니다.
    centeredFrames = rawFrames - frameMean;
    acRMS = sqrt(mean(centeredFrames.^2, 2));
    rawRMS = sqrt(mean(rawFrames.^2, 2));
    peakAC = max(abs(centeredFrames), [], 2);
    crestFactor = peakAC ./ acRMS;
    % 파고율(crest factor)=AC 최대 절댓값/AC RMS로, 순간 피크가 두드러지는 정도입니다.
    % counts끼리 나누므로 무차원이며, 일정한 프레임은 분모가 0이어서 정의되지 않습니다.
    crestFactor(acRMS == 0) = NaN; % Undefined for a constant frame, not zero.
    adcSaturation = sum(rawFrames == -32768 | rawFrames == 32767, 2);
    %% 3. 평균 제거와 periodic Hann 창을 적용한 PSD
    diagnosticFFT = fft(centeredFrames .* hannPeriodic, sampleCount, 2);
    % Hann 창은 짧게 잘라 본 파형의 양끝 불연속에 따른 주파수 누설을 줄입니다.
    % PSD=|FFT|^2/(fs*창 에너지)의 단위는 counts^2/Hz이며 보정된 가속도 단위가 아닙니다.
    powerSpectralDensity = abs(diagnosticFFT(:, 1:sampleCount / 2 + 1)).^2 / (sampleRateHz * hannEnergy);
    powerSpectralDensity(:, 2:end - 1) = 2 * powerSpectralDensity(:, 2:end - 1);
    % 실수 신호의 음수 주파수 에너지를 양수 쪽에 합칩니다. DC와 Nyquist 끝점은 두 배 하지 않습니다.
    [~, peakIndex] = max(powerSpectralDensity(:, 2:end), [], 2);
    peakFrequency = reshape(frequencyHz(peakIndex + 1), [], 1);
    % 최대 PSD의 주파수는 DC를 제외한 '가장 큰 눈금'입니다. 정밀한 공진 주파수 추정은 아닙니다.
    %% 4. 원본 샘플 간격과 호스트 수신 시각의 통계
    intervals = recordedRun.dt_us(:, 2:end);
    meanIntervalUs = mean(intervals, 2);
    stdIntervalUs = std(intervals, 0, 2);
    maxJitterUs = max(abs(intervals - 1e6 / sampleRateHz), [], 2);
    % dt_us로 측정 간격의 흔들림을 따로 보고합니다. PSD의 명목 주파수 눈금이
    % 이 흔들림을 보정한 것은 아니며, host_time_s의 차이는 PC 수신 간격입니다.
    frameDurationSeconds = recordedRun.relative_sample_time_s(:, end);
    hostElapsedSeconds = recordedRun.host_time_s - recordedRun.host_time_s(1);
    hostReceiptIntervalSeconds = [NaN; diff(recordedRun.host_time_s)];

    %% 5. 단위와 배열 방향을 유지한 관측값 반환
    signals.frequency_hz = frequencyHz;
    signals.psd_counts2_per_hz = powerSpectralDensity;
    signals.dc = frameMean;
    signals.ac_rms = acRMS;
    signals.raw_rms = rawRMS;
    signals.peak_ac = peakAC;
    signals.crest_factor = crestFactor;
    signals.adc_saturation = adcSaturation;
    signals.peak_frequency = peakFrequency;
    signals.intervals = intervals;
    signals.mean_dt = meanIntervalUs;
    signals.std_dt = stdIntervalUs;
    signals.max_jitter = maxJitterUs;
    signals.frame_duration = frameDurationSeconds;
    signals.host_elapsed = hostElapsedSeconds;
    signals.frame_gap = hostReceiptIntervalSeconds;
end

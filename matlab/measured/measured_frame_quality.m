function quality = measured_frame_quality(rawSamples, recordedIntervals)
    % MEASURED_FRAME_QUALITY Simulink 한 프레임의 7개 품질 지표를 계산한다.
    % 입력 rawSamples : 64개 counts, recordedIntervals : 첫 0을 포함한 dt_us 64개.
    % 출력 순서 : DC, AC RMS, 포화 수, 간격 평균/최소/최대/모집단 표준편차.

    %% 1. 원본 샘플과 유효 간격 분리
    sampleValues = double(rawSamples(:));
    intervalsUs = double(recordedIntervals(2:64));

    %% 2. DC·평균 제거 RMS·ADC 양끝값 개수
    frameMean = sum(sampleValues) / 64;
    acRms = sqrt(sum((sampleValues - frameMean).^2) / 64);
    clippedSamples = sum(sampleValues == -32768 | sampleValues == 32767);

    %% 3. 63개 간격의 모집단 통계
    meanIntervalUs = sum(intervalsUs) / 63;
    jitterUs = sqrt(sum((intervalsUs - meanIntervalUs).^2) / 63);
    quality = [frameMean; acRms; clippedSamples; meanIntervalUs; ...
               min(intervalsUs); max(intervalsUs); jitterUs];
end

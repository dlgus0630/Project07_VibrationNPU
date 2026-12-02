function metrics = motor_record_metrics(record)
    % MOTOR_RECORD_METRICS 원본 모터 기록 한 개의 추종 오차와 상태 개수를 계산한다.
    % 입력 record.table : 원본 열, record.missing_counter_samples : 누락 기록 수.
    % 출력 metrics : RPM 오차·듀티·상태 통계. 유효 추종 샘플이 없으면 오차는 NaN.
    captureTable = record.table;
    metrics.TrackingRMSE_rpm = NaN;
    metrics.TrackingMAE_rpm = NaN;
    metrics.Samples = numel(captureTable.time_s);
    metrics.CounterSpanNominal_s = captureTable.time_s(end) - captureTable.time_s(1);
    metrics.MissingCounterSamples = record.missing_counter_samples;
    active = captureTable.armed == 1 & captureTable.enabled == 1 & captureTable.fault == 0 & captureTable.reference_q12 > 0;
    % [주1] 제어가 준비/활성 상태이고 고장이 없으며 목표 속도가 양수인 기록만 비교합니다.
    % 목표가 없는 개루프 실험은 추종 오차를 정의하기 어려워 NaN(계산 대상 아님)으로 둡니다.
    % Open-loop captures carry a zero target; tracking metrics remain NaN.
    metrics.TrackingSamples = sum(active);
    if any(active)
        trackingErrorRpm = captureTable.target_rpm(active) - captureTable.measured_rpm(active);
        % [주2] RMSE=sqrt(mean(trackingErrorRpm^2))는 큰 오차에 더 민감하고, MAE=mean(abs(trackingErrorRpm))는
        % 평균적인 오차 크기입니다. 둘 다 rpm 단위이며, 시작/과도 구간도 포함합니다.
        % 기록 하나당 같은 비중을 주는 통계이므로 정착시간이나 시간 가중 오차와 다릅니다.
        metrics.TrackingRMSE_rpm = sqrt(mean(trackingErrorRpm.^2));
        metrics.TrackingMAE_rpm = mean(abs(trackingErrorRpm));
    end
    metrics.RPMMinimum = min(captureTable.measured_rpm);
    metrics.RPMMaximum = max(captureTable.measured_rpm);
    metrics.DutyMean_percent = mean(captureTable.duty_percent);
    metrics.DutyMaximum_percent = max(captureTable.duty_percent);
    metrics.DutySaturatedSamples = sum(captureTable.duty_q12 == 4096);
    % [주3] 포화 개수는 PWM이 100%인 기록 수입니다. 적분기 포화 횟수나 고장 횟수는 아닙니다.
    metrics.FaultSamples = sum(captureTable.fault == 1);
    metrics.DisabledSamples = sum(captureTable.enabled == 0);
end

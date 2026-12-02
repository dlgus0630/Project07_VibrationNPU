% [공부/시연용] 12->9->12 V 외란시험 telemetry CSV를 그리고,
% IDENTIFY_MOTOR.m이 식별한 FOPDT 모델(plant gain/timeConstantSeconds/deadtime)의
% 예측 응답을 같은 duty 입력에 대해 시뮬레이션해서 겹쳐 보여준다.
%
% 게이트 검증 대상이 아닌 발표/README용 스크립트다. 로컬 저장소에서는
% docs/demo/ 아래에 있어(EXCLUDED라 digest에 안 잡힘), MATLAB Online에서
% 쓰려면 Project07_VibrationNPU/docs/demo/ 폴더를 만들어 이 파일만 넣으면
% 된다(그 폴더도 digest에서 제외되므로 기존 official gate에 영향 없음).
%
% 사용법 (MATLAB Online 또는 로컬 MATLAB):
%   csvPath = 'artifacts/experiments/disturbance_2026-09-17_v3.csv';
%   plot_disturbance_overlay(csvPath)

function plot_disturbance_overlay(csvPath)
    if nargin < 1
        csvPath = 'artifacts/experiments/disturbance_2026-09-17_v3.csv';
    end
    captureTable = readtable(csvPath);

    timeSeconds = captureTable.time_s;
    dutyPercent = captureTable.duty_percent;
    measuredRpm = captureTable.measured_rpm;
    targetRpm = captureTable.target_rpm;

    % 2026-09-17 IDENTIFY_MOTOR.m 식별 결과 (HANDOFF.md 참고)
    plantGain = 71.36;   % RPM per duty-fraction (0..1)
    timeConstantSeconds = 0.620;          % s
    deadTimeSeconds = 0.060;    % s

    dutyFraction = dutyPercent / 100.0;
    baselineDuty = mean(dutyFraction(timeSeconds < 3.5));
    baselineRpm = mean(measuredRpm(timeSeconds < 3.5));

    samplePeriodSeconds = mean(diff(timeSeconds));
    delaySamples = max(0, round(deadTimeSeconds / samplePeriodSeconds));
    delayedDuty = [repmat(dutyFraction(1), delaySamples, 1); dutyFraction(1:end-delaySamples)];

    identifiedPlant = tf(plantGain, [timeConstantSeconds, 1]);
    predictedDeltaRpm = lsim(identifiedPlant, delayedDuty - baselineDuty, timeSeconds);
    predictedRpm = baselineRpm + predictedDeltaRpm;

    figure('Color', 'w', 'Position', [100 100 900 600]);
    tiledlayout(2, 1);

    nexttile;
    plot(timeSeconds, dutyPercent, 'LineWidth', 1.3, 'Color', [0.2 0.4 0.8]);
    grid on;
    ylabel('PWM duty (%)');
    title('12 -> 9 -> 12 V disturbance: measured duty (actual PSU event)');

    nexttile;
    plot(timeSeconds, measuredRpm, 'LineWidth', 1.3, 'Color', [0.85 0.2 0.2]);
    hold on;
    plot(timeSeconds, predictedRpm, '--', 'LineWidth', 1.5, 'Color', [0.1 0.1 0.1]);
    yline(targetRpm(1), ':', 'target', 'Color', [0.4 0.4 0.4]);
    grid on;
    xlabel('Time (s)');
    ylabel('Speed (RPM)');
    legend('Measured (hardware)', 'FOPDT model prediction (from IDENTIFY\_MOTOR.m gains)', ...
        'Location', 'southeast');
    title(sprintf('Measured vs model-predicted response (K=%.2f, tau=%.3fs, delay=%.3fs)', ...
        plantGain, timeConstantSeconds, deadTimeSeconds));

    fprintf('Loaded %d samples from %s\n', height(captureTable), csvPath);
    fprintf('Baseline duty %.1f%%, baseline RPM %.2f\n', 100*baselineDuty, baselineRpm);
end

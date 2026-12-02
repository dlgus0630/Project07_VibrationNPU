function result = IDENTIFY_MOTOR(csvPath, makePlot)
    % Identify poleCoefficient firstTrainingRow-order-plus-dead-time model from open-loop UART telemetry.
    if nargin < 1
        csvPath = fullfile('data', 'open_loop_identification.csv');
    end
    if nargin < 2
        makePlot = true;
    end
    captureTable = readtable(csvPath);
    valid = captureTable.enabled == 1 & captureTable.fault == 0;
    timeSeconds = captureTable.time_s(valid);
    dutyFraction = captureTable.duty_percent(valid) / 100;
    speedRpm = captureTable.measured_rpm(valid);
    assert(numel(timeSeconds) >= 1000, 'Capture at least 10 seconds of valid open-loop data.');
    assert(max(dutyFraction) - min(dutyFraction) >= 0.20, 'Use at least 20 percentage points of duty excitation.');
    samplePeriodSeconds = median(diff(timeSeconds));
    speedRpm = movmean(speedRpm, [9 0]);
    sampleCount = numel(speedRpm);
    trainingEnd = floor(0.60 * sampleCount);
    validationEnd = floor(0.80 * sampleCount);

    best = fit_delayed_model(speedRpm, dutyFraction, samplePeriodSeconds, trainingEnd, validationEnd);

    values = motor_model_metrics(speedRpm, dutyFraction, samplePeriodSeconds, best, trainingEnd, validationEnd);
    gainRpmPerDuty = values.gain_rpm_per_pu;
    timeConstantSeconds = values.tau;
    deadTimeSeconds = values.dead_time;
    trainingRmse = values.train_rmse;
    validationRmse = values.validation_rmse;
    testRmse = values.test_rmse;
    testFitPercent = values.test_fit_percent;
    proportionalGain = values.kp_imc;
    integralGainPerSecond = values.ki_imc;
    result = table(gainRpmPerDuty, timeConstantSeconds, deadTimeSeconds, trainingRmse, validationRmse, testRmse, testFitPercent, ...
                   proportionalGain, integralGainPerSecond, round(proportionalGain * 65536), round(integralGainPerSecond * samplePeriodSeconds * 65536), ...
                   'VariableNames', {'PlantGain_RPM_per_dutyPU', 'Tau_s', 'DeadTime_s', 'Train_RMSE_RPM', ...
                                     'Validation_RMSE_RPM', 'Test_RMSE_RPM', 'TestFit_pct', 'IMC_Kp', 'IMC_Ki_per_s', ...
                                     'IMC_Kp_Q16', 'IMC_KiTs_Q16'});
    [folder, name] = fileparts(csvPath);
    if isempty(folder)
        folder = '.';
    end
    writetable(result, fullfile(folder, [name '_identified_model.csv']));
    if makePlot
        try
            plot_identified_model(timeSeconds, dutyFraction, speedRpm, best, trainingEnd, validationEnd, values, folder, name);
        catch plotError
            warning('Plot skipped: %s', plotError.message);
        end
    end
    disp(result);
end

function predicted = simulate_model(initial, dutyFraction, poleCoefficient, inputGain, offset, delaySamples)
    predicted = zeros(size(dutyFraction));
    predicted(1) = initial;
    for sampleIndex = 2:numel(dutyFraction)
        inputIndex = max(1, sampleIndex - 1 - delaySamples);
        predicted(sampleIndex) = poleCoefficient * predicted(sampleIndex - 1) + inputGain * dutyFraction(inputIndex) + offset;
    end
end

function best = fit_delayed_model(speedRpm, dutyFraction, samplePeriodSeconds, trainingEnd, validationEnd)
    % 지연 후보마다 학습 구간을 적합하고 검증 RMSE가 최소인 모델을 고른다.
    best.validation_rmse = Inf;
    for delaySamples = 0:round(0.5 / samplePeriodSeconds)
        firstTrainingRow = 2 + delaySamples;
        trainingRows = (firstTrainingRow:trainingEnd)';
        regressionMatrix = [speedRpm(trainingRows - 1), dutyFraction(trainingRows - 1 - delaySamples), ones(numel(trainingRows), 1)];
        coefficients = regressionMatrix \ speedRpm(trainingRows);
        poleCoefficient = coefficients(1);
        inputGain = coefficients(2);
        if poleCoefficient <= 0 || poleCoefficient >= 1 || inputGain <= 0
            continue
        end
        predicted = simulate_model(speedRpm(1), dutyFraction, poleCoefficient, inputGain, coefficients(3), delaySamples);
        validationRows = (trainingEnd + 1:validationEnd)';
        validationRmse = sqrt(mean((speedRpm(validationRows) - predicted(validationRows)).^2));
        if validationRmse < best.validation_rmse
            best = struct('validation_rmse', validationRmse, 'a', poleCoefficient, 'b', inputGain, 'offset', coefficients(3), ...
                          'delay', delaySamples, 'predicted', predicted);
        end
    end
    assert(isfinite(best.validation_rmse), 'Identification failed; inspect excitation and encoder data.');

end

function plot_identified_model(timeSeconds, dutyFraction, speedRpm, best, trainingEnd, validationEnd, values, folder, name)
    % 측정 속도와 적합 모델 응답을 학습·검증 경계와 함께 표시한다.
    testFitPercent = values.test_fit_percent;
    gainRpmPerDuty = values.gain_rpm_per_pu;
    timeConstantSeconds = values.tau;
    deadTimeSeconds = values.dead_time;
    figure('Color', 'w');
    tiledlayout(2, 1);
    nexttile;
    plot(timeSeconds, 100 * dutyFraction, 'LineWidth', 1.2);
    grid on;
    ylabel('PWM duty (%)');
    nexttile;
    plot(timeSeconds, speedRpm, 'LineWidth', 1.2);
    hold on;
    plot(timeSeconds, best.predicted, '--', 'LineWidth', 1.3);
    grid on;
    xlabel('Time (s)');
    ylabel('Speed (RPM)');
    legend('Measured', 'FOPDT/ARX fit');
    xline(timeSeconds(trainingEnd), ':', 'Train end');
    xline(timeSeconds(validationEnd), ':', 'Validation end');
    title(sprintf('Test fit %.1f%%, K %.2f RPM/pu, tau %.3f s, delay %.3f s', ...
                  testFitPercent, gainRpmPerDuty, timeConstantSeconds, deadTimeSeconds));
    exportgraphics(gcf, fullfile(folder, [name '_identification.png']), 'Resolution', 200);
end

function values = motor_model_metrics(speedRpm, dutyFraction, samplePeriodSeconds, best, trainingEnd, validationEnd)
    % 식별 계수의 물리 단위·분할별 오차·기존 IMC 게인을 계산한다.
    sampleCount = numel(speedRpm);
    gainRpmPerDuty = best.b / (1 - best.a);
    timeConstantSeconds = -samplePeriodSeconds / log(best.a);
    deadTimeSeconds = best.delay * samplePeriodSeconds;
    trainingRows = (2 + best.delay:trainingEnd)';
    validationRows = (trainingEnd + 1:validationEnd)';
    testRows = (validationEnd + 1:sampleCount)';
    trainingRmse = sqrt(mean((speedRpm(trainingRows) - best.predicted(trainingRows)).^2));
    validationRmse = sqrt(mean((speedRpm(validationRows) - best.predicted(validationRows)).^2));
    testRmse = sqrt(mean((speedRpm(testRows) - best.predicted(testRows)).^2));
    testFitPercent = 100 * (1 - norm(speedRpm(testRows) - best.predicted(testRows)) / ...
                            norm(speedRpm(testRows) - mean(speedRpm(testRows))));
    fullScaleRpm = 1800 * 60 / 988.427;
    normalizedGain = gainRpmPerDuty / fullScaleRpm;
    filterTimeConstant = max(timeConstantSeconds, 4 * samplePeriodSeconds);
    proportionalGain = timeConstantSeconds / (normalizedGain * (filterTimeConstant + deadTimeSeconds));
    integralGainPerSecond = proportionalGain / timeConstantSeconds;

    values.gain_rpm_per_pu = gainRpmPerDuty;
    values.tau = timeConstantSeconds;
    values.dead_time = deadTimeSeconds;
    values.train_rmse = trainingRmse;
    values.validation_rmse = validationRmse;
    values.test_rmse = testRmse;
    values.test_fit_percent = testFitPercent;
    values.kp_imc = proportionalGain;
    values.ki_imc = integralGainPerSecond;
end

function report = analyze_measured_motor(records, outputFolder, varargin)
    % 읽는 순서: 실험별 유효 기록 선택 → 추종 오차/상태 집계 → 그래프와 CSV/MAT 저장.
    % 입력 records: load_measured_motor의 구조체 배열, outputFolder: 결과 저장 폴더입니다.
    % 선택 입력 'Visible','on'은 그래프 창을 표시합니다. 기본값 'off'도 그림 파일은 저장합니다.
    % 출력 report.summary: 실험별 통계 표이며, 속도는 rpm, PWM 듀티는 %입니다.
    % ANALYZE_MEASURED_MOTOR Plot archived measurements and descriptive statistics.
    % RPM/duty use the original CSV exports; no fitted or simulated plant is used.
    optionParser = inputParser;
    addParameter(optionParser, 'Visible', 'off', @(x) any(strcmp(x, {'on', 'off'})));
    parse(optionParser, varargin{:});
    if ~isfolder(outputFolder)
        mkdir(outputFolder);
    end
    %% 1. 기록별 통계 표 구성
    summary = collect_motor_statistics(records);
    SHA256 = summary.SHA256;

    %% 2. 기록별 그림 저장
    figures = cell(numel(records), 1);
    for recordIndex = 1:numel(records)
        figures{recordIndex} = plot_motor_record( ...
                                                 records(recordIndex), outputFolder, optionParser.Results.Visible);
    end

    %% 3. 기존 보고서 형식으로 저장
    writetable(summary, fullfile(outputFolder, 'motor_measured_summary.csv'));
    report = struct('summary', summary, 'figure_files', {figures}, ...
                    'source_hashes', {SHA256}, 'time_basis', records(1).time_basis, ...
                    'tracking_metric_scope', ['Sample-weighted errors over armed, enabled, ' ...
                                              'fault-free, positive-reference samples; includes transients; not settling metrics']);
    save(fullfile(outputFolder, 'motor_measured_analysis.mat'), 'report');
end

function outputPath = plot_motor_record(record, outputFolder, visible)
    % 원본 속도·듀티·적분값·상태를 네 축에 표시하고 저장한다.
    captureTable = record.table;
    figureHandle = figure('Color', 'w', 'Visible', visible, ...
                          'Name', ['Measured motor: ' record.name], 'Position', [80 60 1200 950]);
    layout = tiledlayout(figureHandle, 4, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
    axesHandle = nexttile(layout);
    % Mark samples with gaps as points: connecting across a dropout could imply
    % an unrecorded trajectory. No timestamps or values are inserted.
    if record.missing_counter_samples > 0
        style = '.';
    else
        style = '-';
    end
    % [주4] 누락이 있으면 점으로 그려 기록되지 않은 구간을 선으로 추정하지 않습니다.
    % 가로축 time_s는 명목 100 Hz 카운터 시간이며 실제 측정 시계의 경과 시간이 아닙니다.
    plot(axesHandle, captureTable.time_s, captureTable.target_rpm, style, 'LineWidth', 1);
    hold(axesHandle, 'on');
    plot(axesHandle, captureTable.time_s, captureTable.measured_rpm, style, 'LineWidth', 1);
    ylabel(axesHandle, 'Speed [rpm]');
    grid(axesHandle, 'on');
    legend(axesHandle, {'Recorded reference (command)', 'Recorded encoder speed'}, 'Location', 'best');
    title(axesHandle, strrep(record.name, '_', '\_'));
    axesHandle = nexttile(layout);
    plot(axesHandle, captureTable.time_s, captureTable.duty_percent, style);
    ylabel(axesHandle, 'Recorded duty [%]');
    ylim(axesHandle, [-2 102]);
    grid(axesHandle, 'on');
    axesHandle = nexttile(layout);
    plot(axesHandle, captureTable.time_s, captureTable.integral_q12, style);
    ylabel(axesHandle, 'Integral register [Q12 code]');
    grid(axesHandle, 'on');
    axesHandle = nexttile(layout);
    plot(axesHandle, captureTable.time_s, captureTable{:, {'armed', 'fault', 'enabled'}}, '.');
    ylabel(axesHandle, 'Recorded status [0/1]');
    ylim(axesHandle, [-0.15 1.15]);
    grid(axesHandle, 'on');
    legend(axesHandle, {'armed', 'fault', 'enabled'}, 'Location', 'best');
    xlabel(axesHandle, 'CSV sample counter / nominal 100 Hz [s]; not wall-clock time');
    outputPath = fullfile(outputFolder, [record.name '_measured.png']);
    exportgraphics(figureHandle, outputPath, 'Resolution', 180);
    if strcmp(visible, 'off')
        close(figureHandle);
    end
end

function summary = collect_motor_statistics(records)
    % 통계 계산값을 기존 열 이름과 자료형의 표로 구성한다.
    recordCount = numel(records);
    assert(recordCount > 0, 'Measured:EmptyMotor', 'No motor captures were provided.');
    Name = cell(recordCount, 1);
    SourceFile = cell(recordCount, 1);
    SHA256 = cell(recordCount, 1);
    Samples = zeros(recordCount, 1);
    CounterSpanNominal_s = zeros(recordCount, 1);
    MissingCounterSamples = zeros(recordCount, 1);
    TrackingSamples = zeros(recordCount, 1);
    TrackingRMSE_rpm = nan(recordCount, 1);
    TrackingMAE_rpm = nan(recordCount, 1);
    RPMMinimum = zeros(recordCount, 1);
    RPMMaximum = zeros(recordCount, 1);
    DutyMean_percent = zeros(recordCount, 1);
    DutyMaximum_percent = zeros(recordCount, 1);
    DutySaturatedSamples = zeros(recordCount, 1);
    FaultSamples = zeros(recordCount, 1);
    DisabledSamples = zeros(recordCount, 1);
    for recordIndex = 1:recordCount
        record = records(recordIndex);
        values = motor_record_metrics(record);
        Name{recordIndex} = record.name;
        SourceFile{recordIndex} = record.source_file;
        SHA256{recordIndex} = record.sha256;
        Samples(recordIndex) = values.Samples;
        CounterSpanNominal_s(recordIndex) = values.CounterSpanNominal_s;
        MissingCounterSamples(recordIndex) = values.MissingCounterSamples;
        TrackingSamples(recordIndex) = values.TrackingSamples;
        TrackingRMSE_rpm(recordIndex) = values.TrackingRMSE_rpm;
        TrackingMAE_rpm(recordIndex) = values.TrackingMAE_rpm;
        RPMMinimum(recordIndex) = values.RPMMinimum;
        RPMMaximum(recordIndex) = values.RPMMaximum;
        DutyMean_percent(recordIndex) = values.DutyMean_percent;
        DutyMaximum_percent(recordIndex) = values.DutyMaximum_percent;
        DutySaturatedSamples(recordIndex) = values.DutySaturatedSamples;
        FaultSamples(recordIndex) = values.FaultSamples;
        DisabledSamples(recordIndex) = values.DisabledSamples;
    end
    summary = table(Name, Samples, CounterSpanNominal_s, MissingCounterSamples, ...
                    TrackingSamples, TrackingRMSE_rpm, TrackingMAE_rpm, RPMMinimum, RPMMaximum, ...
                    DutyMean_percent, DutyMaximum_percent, DutySaturatedSamples, FaultSamples, ...
                    DisabledSamples, SourceFile, SHA256);
end

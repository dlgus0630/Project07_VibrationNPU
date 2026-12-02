function plot_measured_vibration(dataset, report, outputFolder, visible)
    % 보조 함수: 입력 원본과 report로 파형, 3D 스펙트럼, 품질 지표, 혼동행렬 그림을 저장합니다.
    % [주7] 3D 축은 주파수 x 프레임 번호 x PSD입니다. 물체의 X/Y/Z 이동 궤적은 아닙니다.
    plot_raw_frames(dataset, report, outputFolder, visible);
    plot_spectrum_surface(dataset, report, outputFolder, visible);
    plot_frame_quality(dataset, report, outputFolder, visible);
    plot_classifier_confusion(dataset, report, outputFolder, visible);

end

function plot_confusion(axesHandle, confusion, name)
    % 보조 함수: 축 ax에 2x2 행렬 C를 그립니다. trace(C)/sum(C(:))는 전체 정답률입니다.
    imagesc(axesHandle, confusion);
    axis(axesHandle, 'image');
    colorbar(axesHandle);
    colormap(axesHandle, parula);
    set(axesHandle, 'XTick', [1 2], 'XTickLabel', {'normal', 'abnormal'}, ...
        'YTick', [1 2], 'YTickLabel', {'normal', 'abnormal'});
    xlabel(axesHandle, 'Predicted class');
    ylabel(axesHandle, 'Recorded truth');
    title(axesHandle, sprintf('%s: %d/%d (%.2f%%)', name, trace(confusion), sum(confusion(:)), ...
                              100 * trace(confusion) / sum(confusion(:))));
    for row = 1:2
        for column = 1:2
            text(axesHandle, column, row, num2str(confusion(row, column)), 'HorizontalAlignment', 'center', ...
                 'FontWeight', 'bold', 'FontSize', 16, 'Color', 'k', ...
                 'BackgroundColor', 'w', 'Margin', 2);
        end
    end
end

function finish_figure(figureHandle, outputFolder, name, visible)
    % 보조 함수: fig를 PNG와 편집 가능한 FIG로 저장하고, 비표시 모드이면 창을 닫습니다.
    exportgraphics(figureHandle, fullfile(outputFolder, [name '.png']), 'Resolution', 160);
    savefig(figureHandle, fullfile(outputFolder, [name '.fig']));
    if strcmp(visible, 'off')
        close(figureHandle);
    end
end

function plot_raw_frames(dataset, report, outputFolder, visible)
    % 원본 프레임 두 개의 시간 파형을 표시한다.
    runCount = numel(report.runs);
    columnCount = 2;
    rowCount = ceil(runCount / columnCount);
    figureHandle = figure('Visible', visible, 'Color', 'w', 'Position', [80 80 1450 1080]);
    tiledlayout(figureHandle, rowCount, columnCount, 'TileSpacing', 'compact', 'Padding', 'compact');
    for runIndex = 1:runCount
        recordedRun = dataset.runs(runIndex);
        axesHandle = nexttile;
        plot(axesHandle, recordedRun.relative_sample_time_s(1, :) * 1e3, recordedRun.raw(1, :), '.-', ...
             'LineWidth', 1, 'MarkerSize', 9);
        grid(axesHandle, 'on');
        xlabel(axesHandle, 'Recorded within-frame time (ms)');
        ylabel(axesHandle, 'Raw X-axis sensor counts');
        title(axesHandle, sprintf('%s / %s / frame 0', recordedRun.run_id, recordedRun.split), 'Interpreter', 'none');
    end
    sgtitle(figureHandle, 'Measured X-axis frames: original counts and recorded dt\_us');
    finish_figure(figureHandle, outputFolder, 'measured_raw_frames', visible);

end

function plot_spectrum_surface(dataset, report, outputFolder, visible)
    % 실측 프레임별 PSD를 3차원으로 표시한다.
    runCount = numel(report.runs);
    columnCount = 2;
    rowCount = ceil(runCount / columnCount);
    figureHandle = figure('Visible', visible, 'Color', 'w', 'Position', [80 80 1550 1150]);
    tiledlayout(figureHandle, rowCount, columnCount, 'TileSpacing', 'compact', 'Padding', 'compact');
    for runIndex = 1:runCount
        runResult = report.runs(runIndex);
        axesHandle = nexttile;
        waterfall(axesHandle, runResult.frequency_hz, runResult.window_metrics.WindowID, runResult.psd_counts2_per_hz);
        view(axesHandle, [-40 45]);
        grid(axesHandle, 'on');
        xlabel(axesHandle, 'Nominal frequency (Hz)');
        ylabel(axesHandle, 'Recorded frame index');
        zlabel(axesHandle, 'PSD (counts^2/Hz)');
        title(axesHandle, sprintf('%s / %s', runResult.run_id, runResult.split), 'Interpreter', 'none');
    end
    sgtitle(figureHandle, {'Recorded 3D spectrum: frequency x frame index x measured PSD', ...
                           'Separate 64-sample frames; mean removed only for PSD; nominal 1000 Hz grid'});
    finish_figure(figureHandle, outputFolder, 'measured_spectrum_3d', visible);

end

function plot_frame_quality(dataset, report, outputFolder, visible)
    % 진동 크기와 기록 간격의 품질을 표시한다.
    runCount = numel(report.runs);
    figureHandle = figure('Visible', visible, 'Color', 'w', 'Position', [80 80 1450 900]);
    tiledlayout(figureHandle, 2, 2, 'TileSpacing', 'compact', 'Padding', 'compact');
    axRMS = nexttile;
    hold(axRMS, 'on');
    grid(axRMS, 'on');
    axDC = nexttile;
    hold(axDC, 'on');
    grid(axDC, 'on');
    axDt = nexttile;
    hold(axDt, 'on');
    grid(axDt, 'on');
    axReceipt = nexttile;
    hold(axReceipt, 'on');
    grid(axReceipt, 'on');
    for runIndex = 1:runCount
        runResult = report.runs(runIndex);
        windowMetrics = runResult.window_metrics;
        plot(axRMS, windowMetrics.WindowID, windowMetrics.ACRMS_counts, '.-', 'DisplayName', runResult.run_id);
        plot(axDC, windowMetrics.WindowID, windowMetrics.RawMean_counts, '.-', 'DisplayName', runResult.run_id);
        plot(axDt, windowMetrics.WindowID, windowMetrics.StdDt_us, '.-', 'DisplayName', runResult.run_id);
        plot(axReceipt, windowMetrics.WindowID, windowMetrics.HostReceiptInterval_s, '.-', 'DisplayName', runResult.run_id);
    end
    title(axRMS, 'Within-frame AC RMS');
    ylabel(axRMS, 'Counts');
    title(axDC, 'Raw frame mean (DC preserved in inference)');
    ylabel(axDC, 'Counts');
    title(axDt, 'Within-frame interval variability');
    ylabel(axDt, 'std(dt\_us), microseconds');
    title(axReceipt, 'Host receipt intervals (not sample gaps)');
    ylabel(axReceipt, 'Seconds');
    for axesHandle = [axRMS axDC axDt axReceipt]
        xlabel(axesHandle, 'Recorded frame index');
        legend(axesHandle, 'Location', 'best', 'Interpreter', 'none');
    end
    sgtitle(figureHandle, 'Measurement quality and frame statistics');
    finish_figure(figureHandle, outputFolder, 'measured_quality', visible);

end

function plot_classifier_confusion(dataset, report, outputFolder, visible)
    % 기존 학습·검증 실험의 판정 개수를 표시한다.
    runCount = numel(report.runs);
    figureHandle = figure('Visible', visible, 'Color', 'w', 'Position', [80 80 1100 480]);
    tiledlayout(figureHandle, 1, 2, 'TileSpacing', 'compact', 'Padding', 'compact');
    plot_confusion(nexttile, report.training_confusion, 'Existing training runs');
    plot_confusion(nexttile, report.validation_confusion, 'Existing validation runs');
    sgtitle(figureHandle, 'Fixed integer inference on the original raw counts');
    finish_figure(figureHandle, outputFolder, 'measured_confusion', visible);
end

function receipt = measured_study_outputs(projectRoot, study)
    % 이번 실행에서 생성한 파일만 명시한다. 폴더 전체를 검색하면 과거 잔여 그림도 섞일 수 있다.
    folder = study.output_directory;
    paths = {fullfile(folder, 'input_provenance.json'), fullfile(folder, 'measured_study.mat')};
    vibration = {'measured_runs.csv', 'measured_windows.csv', 'training_confusion.csv', ...
                 'existing_validation_confusion.csv', 'measured_spectra.csv', 'measured_analysis.mat'};
    figures = {'measured_raw_frames', 'measured_spectrum_3d', 'measured_quality', 'measured_confusion'};
    for itemIndex = 1:numel(vibration)
        paths{end + 1} = fullfile(folder, 'vibration', vibration{itemIndex});
    end %#ok<AGROW>
    for itemIndex = 1:numel(figures)
        paths = [paths, {fullfile(folder, 'vibration', [figures{itemIndex} '.png']), ...
                         fullfile(folder, 'vibration', [figures{itemIndex} '.fig'])}]; %#ok<AGROW>
    end
    if study.options.IncludeMotor
        paths = [paths, reshape(study.motor.figure_files, 1, []), ...
                 {fullfile(folder, 'motor', 'motor_measured_summary.csv'), ...
                  fullfile(folder, 'motor', 'motor_measured_analysis.mat')}];
    end
    names = fieldnames(study.models);
    for itemIndex = 1:numel(names)
        if ~isempty(study.models.(names{itemIndex}))
            paths{end + 1} = study.models.(names{itemIndex});
        end %#ok<AGROW>
    end
    paths = [paths, study.diagram_files];
    for itemIndex = 1:numel(study.vibration_simulink)
        runName = study.vibration_simulink(itemIndex).run_id;
        paths = [paths, {fullfile(folder, 'vibration', runName, 'simulink_measured_replay.mat'), ...
                         fullfile(folder, 'vibration', runName, 'simulink_validation.json')}]; %#ok<AGROW>
    end
    for itemIndex = 1:numel(study.motor_simulink)
        runName = study.motor_simulink(itemIndex).name;
        paths = [paths, {fullfile(folder, 'motor', runName, 'simulink_telemetry_replay.mat'), ...
                         fullfile(folder, 'motor', runName, 'simulink_validation.json')}]; %#ok<AGROW>
    end
    receipt = struct('format_version', 1, 'files', struct([]));
    for itemIndex = 1:numel(paths)
        relative = strrep(paths{itemIndex}(numel(projectRoot) + 2:end), '\', '/');
        item = struct('file', relative, 'sha256', measured_sha256(paths{itemIndex}));
        if itemIndex == 1
            receipt.files = item;
        else
            receipt.files(itemIndex) = item;
        end
    end
end

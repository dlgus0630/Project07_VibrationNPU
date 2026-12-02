function checked = compare_measured_reference(projectRoot, dataset, report)
    % 다른 구현 언어로 계산한 참조 결과와 교차 확인한다. 먼저 같은 데이터/가중치인지 검사한다.
    % [주4] CSV의 F1..F4=입력 특징, H1..H4=은닉층, L0/L1=두 클래스의 점수다.
    folder = fullfile(projectRoot, 'reports', 'measured_offline');
    jsonPath = fullfile(folder, 'measured_reference.json');
    csvPath = fullfile(folder, 'measured_reference_frames.csv');
    if ~isfile(jsonPath) || ~isfile(csvPath)
        checked = struct('status', 'NOT_AVAILABLE', 'frames', 0);
        warning('Measured:NoPythonReference', 'Independent Python reference is absent; no cross-language comparison is claimed.');
        return
    end
    reference = jsondecode(fileread(jsonPath));
    assert(strcmp(reference.model_sha256, dataset.model_sha256) && ...
           strcmp(reference.manifest_sha256, dataset.manifest_sha256), ...
           'Measured:StaleReference', 'Python reference uses different weights or measurement manifest.');
    assert(isfield(reference, 'source_files'), 'Measured:ReferenceSchema', 'Reference source list is missing.');
    for runIndex = 1:numel(reference.source_files)
        source = reference.source_files(runIndex);
        assert(strcmp(measured_sha256(fullfile(projectRoot, source.file)), source.sha256), ...
               'Measured:ReferenceInput', 'Python reference input changed: %s.', source.file);
    end
    expectedFrames = readtable(csvPath, 'TextType', 'string');
    count = 0;
    for runIndex = 1:numel(dataset.runs)
        runResult = dataset.runs(runIndex);
        actual = report.runs(runIndex);
        rows = expectedFrames(string(expectedFrames.RunID) == string(runResult.run_id), :);
        assert(isequal(rows.WindowID, runResult.window_id) && all(rows.TrueLabel == runResult.label) && ...
               all(string(rows.Split) == string(runResult.split)), ...
               'Measured:ReferenceIdentity', 'Reference frame identity mismatch: %s.', runResult.run_id);
        assert(isequal(rows{:, {'F1', 'F2', 'F3', 'F4'}}, actual.features) && ...
               isequal(rows{:, {'H1', 'H2', 'H3', 'H4'}}, actual.hidden) && ...
               isequal(rows{:, {'L0', 'L1'}}, actual.logits) && isequal(rows.PredictedClass, actual.classes), ...
               'Measured:PythonMismatch', 'Python/MATLAB measured inference mismatch: %s.', runResult.run_id);
        count = count + height(rows);
    end
    assert(height(expectedFrames) == count, 'Measured:ExtraReferenceFrames', 'Unexpected frames in independent reference.');
    checked = struct('status', 'PASSED', 'frames', count, 'features_hidden_logits_classes_exact', true);
end

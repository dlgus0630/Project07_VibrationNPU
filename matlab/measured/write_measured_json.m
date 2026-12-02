function write_measured_json(path, value)
    % 사람이 읽을 수 있는 상태 파일을 남긴다. onCleanup은 오류가 나도 파일을 닫아 준다.
    fileHandle = fopen(path, 'w');
    assert(fileHandle >= 0, 'Cannot write %s.', path);
    fileCleanup = onCleanup(@()fclose(fileHandle)); %#ok<NASGU>
    fprintf(fileHandle, '%s\n', jsonencode(value, 'PrettyPrint', true));
end

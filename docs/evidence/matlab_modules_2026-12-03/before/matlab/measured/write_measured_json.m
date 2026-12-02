function write_measured_json(path, value)
    % 사람이 읽을 수 있는 상태 파일을 남긴다. onCleanup은 오류가 나도 파일을 닫아 준다.
    fid = fopen(path, 'w');
    assert(fid >= 0, 'Cannot write %s.', path);
    cleanup = onCleanup(@()fclose(fid)); %#ok<NASGU>
    fprintf(fid, '%s\n', jsonencode(value, 'PrettyPrint', true));
end

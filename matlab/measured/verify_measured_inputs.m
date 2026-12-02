function verify_measured_inputs(projectRoot, provenance)
    % 입력이나 계산 소스가 실행 도중 수정되면 어느 버전으로 계산했는지 모호해지므로 중단한다.
    for fileIndex = 1:numel(provenance.files)
        assert(strcmp(measured_sha256(fullfile(projectRoot, provenance.files(fileIndex).file)), provenance.files(fileIndex).sha256), ...
               'Measured:InputChanged', 'Input/source changed during the run: %s.', provenance.files(fileIndex).file);
    end
end

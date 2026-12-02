function value = source_digest(projectRoot)
    % Byte-identical to tools/gates.py. JVM is available in normal MATLAB Online sessions.
    directoryEntries = dir(fullfile(projectRoot, '**', '*'));
    paths = {};
    for fileIndex = 1:numel(directoryEntries)
        if directoryEntries(fileIndex).isdir
            continue
        end
        absolutePath = fullfile(directoryEntries(fileIndex).folder, directoryEntries(fileIndex).name);
        relativePath = strrep(absolutePath(numel(projectRoot) + 2:end), '\', '/');
        parts = strsplit(relativePath, '/');
        if any(ismember(parts, {'artifacts', 'reports', 'build', 'measurements', '__pycache__', '.git', 'docs'}))
            continue
        end
        [~, ~, extension] = fileparts(relativePath);
        if strcmpi(extension, '.md')
            continue
        end
        paths{end + 1} = relativePath;
    end
    paths = sort(paths);
    sha256Digest = java.security.MessageDigest.getInstance('SHA-256');
    for fileIndex = 1:numel(paths)
        sha256Digest.update(typecast(uint8(unicode2native(paths{fileIndex}, 'UTF-8')), 'int8'));
        fileHandle = fopen(fullfile(projectRoot, paths{fileIndex}), 'rb');
        assert(fileHandle >= 0, 'Source missing');
        bytes = fread(fileHandle, Inf, '*uint8');
        fclose(fileHandle);
        sha256Digest.update(typecast(bytes, 'int8'));
    end
    value = lower(reshape(dec2hex(typecast(sha256Digest.digest(), 'uint8'), 2)', 1, []));
end

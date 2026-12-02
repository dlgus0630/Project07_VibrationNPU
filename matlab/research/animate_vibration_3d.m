function outputs = animate_vibration_3d(result, parameters, outputFolder, options)
    % [읽기 안내] 계산된 몸체 자세를 모터·축·센서·지지대가 있는 3D 장면으로 재생합니다.
    % 입력 result.t는 N×1(settings), q는 N×6([이동 m, 회전 rad]), accel은 N×3(m/settings^2)입니다.
    % parameters.geometry는 가정한 형상, options는 표시 설정이며 출력 outputs에 그림·영상 경로를 담습니다.
    % [주1] 연구 실행기의 result는 가상 물리 모델 결과입니다. 아래 영문 설명의
    % measured라는 표현은 실제 계측 파일이 입력되었다는 뜻으로 읽지 마세요.
    % 애니메이션은 새 운동방정식을 풀지 않고 입력된 궤적을 시각화합니다.
    % 옵션: visible, exportVideo, maxFrames, motionScale, rotorSpeedScale,
    % frameRate, realtime, closeFigure. 입력 궤적과 물리 수치는 유지한다.

    %% 1. 입력과 표시 설정 확인
    if nargin < 3 || isempty(outputFolder)
        outputFolder = fullfile(pwd, 'reports');
    end
    if nargin < 4 || isempty(options)
        options = struct;
    end
    options = animation_options(options);
    timeSeconds = result.t(:);
    poseHistory = result.q;
    accel = result.accel;
    validate_trajectory(result, parameters);
    if ~exist(outputFolder, 'dir')
        mkdir(outputFolder);
    end
    [scenario, fileTag] = animation_file_tag(result);
    %% 2. 출력 경로와 표시 프레임 선택
    outputs = struct('snapshot', fullfile(outputFolder, ['vibration_3d_' fileTag '.png']), ...
                     'video', '', 'figure', [], 'motionScale', options.motionScale, ...
                     'rotorSpeedScale', options.rotorSpeedScale, 'snapshotTime', NaN, ...
                     'videoFrameCount', 0, 'videoDuration', 0);
    indices = unique(round(linspace(1, numel(timeSeconds), min(options.maxFrames, numel(timeSeconds)))));
    % [주3] 1 kHz의 모든 샘플을 영상으로 그리지 않고 시간축에서 일부를 골라 재생합니다.
    % 영상 길이는 프레임 수/frameRate이며 실험 시간과 같지 않을 수 있습니다.
    timelineSpeed = (timeSeconds(end) - timeSeconds(1)) * options.frameRate / (numel(indices) - 1);
    outputs.videoTimelineSpeed = timelineSpeed;

    %% 3. 장면과 진단 그래프 생성
    scene = create_animation_scene(result, parameters, options, scenario);
    figureHandle = scene.figure;
    figureCleanup = onCleanup(@() cleanup_figure(figureHandle, options.closeFigure)); %#ok<NASGU>

    %% 4. 선택한 시각의 장면 재생과 영상 기록
    writer = [];
    videoCleanup = []; %#ok<NASGU>
    % [주6] 영상 저장은 렌더링된 화면을 프레임별로 기록합니다. 저장된 정지 그림은
    % 무게중심 이동이 가장 큰 시각을 고르며, 최대 가속도 시각과 다를 수 있습니다.
    if options.exportVideo
        [writer, outputs.video] = open_video(outputFolder, fileTag, options.frameRate);
        videoCleanup = onCleanup(@() close_video(writer));
    end
    animationStart = tic;
    for frame = 1:numel(indices)
        if ~isgraphics(figureHandle)
            error('Vibration3D:Closed', 'The scene was closed during rendering.');
        end
        sampleIndex = indices(frame);
        update_frame(sampleIndex, result, parameters, options, scene, timelineSpeed);
        drawnow;
        if ~isempty(writer)
            % getframe may require a working desktop/display. A rendering error is
            % surfaced rather than pretending an exported video was produced.
            writeVideo(writer, getframe(figureHandle));
            outputs.videoFrameCount = outputs.videoFrameCount + 1;
        end
        if options.realtime && strcmpi(options.visible, 'on')
            pause(max(0, timeSeconds(sampleIndex) - timeSeconds(indices(1)) - toc(animationStart)));
        end
    end
    if ~isempty(writer)
        close(writer); % Surface finalization failures; cleanup below is best-effort.
        clear videoCleanup;
        outputs.videoDuration = outputs.videoFrameCount / options.frameRate;
    end
    %% 5. 최대 변위 시각의 정지 그림 저장
    [~, peakIndex] = max(sum(poseHistory(:, 1:3).^2, 2));
    update_frame(peakIndex, result, parameters, options, scene, timelineSpeed);
    drawnow;
    outputs.snapshotTime = timeSeconds(peakIndex);
    set(figureHandle, 'PaperPositionMode', 'auto', 'InvertHardcopy', 'off');
    print(figureHandle, outputs.snapshot, '-dpng', '-r160');
    if ~options.closeFigure
        outputs.figure = figureHandle;
    end

end

function settings = set_default(settings, name, value)
    if ~isfield(settings, name) || isempty(settings.(name))
        settings.(name) = value;
    end
end

function style_axes(sceneAxes)
    set(sceneAxes, 'Color', [0.055 0.075 0.11], 'XColor', [0.76 0.83 0.91], ...
        'YColor', [0.76 0.83 0.91], 'ZColor', [0.76 0.83 0.91], ...
        'GridColor', [0.42 0.53 0.65], 'GridAlpha', 0.25, 'FontSize', 9, 'Box', 'on');
    grid(sceneAxes, 'on');
end

function draw_box(parent, center, dimensions, color)
    corners = [-1 -1 -1; 1 -1 -1; 1 1 -1; -1 1 -1; ...
               -1 -1 1; 1 -1 1; 1 1 1; -1 1 1];
    vertices = corners .* (dimensions / 2) + center;
    faces = [1 4 3 2; 5 6 7 8; 1 2 6 5; 2 3 7 6; 3 4 8 7; 4 1 5 8];
    patch('Parent', parent, 'Faces', faces, 'Vertices', vertices, 'FaceColor', color, ...
          'EdgeColor', color * 0.66, 'FaceLighting', 'gouraud');
end

function draw_cylinder_x(parent, start, lengthX, radius, color)
    [cy, cz, cx] = cylinder(radius, 40);
    surface('Parent', parent, 'XData', start(1) + cx * lengthX, ...
            'YData', start(2) + cy, 'ZData', start(3) + cz, 'FaceColor', color, ...
            'EdgeColor', 'none', 'FaceLighting', 'gouraud', 'AmbientStrength', 0.45);
    for elementIndex = 1:2
        patch('Parent', parent, 'XData', start(1) + ones(1, size(cy, 2)) * (elementIndex - 1) * lengthX, ...
              'YData', start(2) + cy(elementIndex, :), 'ZData', start(3) + cz(elementIndex, :), ...
              'FaceColor', color * 0.90, 'EdgeColor', 'none', 'FaceLighting', 'gouraud');
    end
end

function h = plot3_local(parent, x, y, z, varargin)
    h = line('Parent', parent, 'XData', x, 'YData', y, 'ZData', z, varargin{:});
end

function draw_triad(parent, origin, scale, labels)
    colors = [0.98 0.35 0.29; 0.29 0.87 0.47; 0.28 0.61 1];
    names = 'XYZ';
    for elementIndex = 1:3
        tip = origin;
        tip(elementIndex) = tip(elementIndex) + scale;
        plot3_local(parent, [origin(1) tip(1)], [origin(2) tip(2)], [origin(3) tip(3)], ...
                    'Color', colors(elementIndex, :), 'LineWidth', 2, 'Marker', '.', 'MarkerSize', 9);
        if labels
            text('Parent', parent, 'Position', tip, 'String', names(elementIndex), ...
                 'Color', colors(elementIndex, :), 'FontWeight', 'bold', 'FontSize', 10);
        end
    end
end

function rotationMatrix = rotation_zyx(angles)
    % angles=[roll pitch yaw]일 때 Rz*Ry*Rx의 성분을 계산한다.
    cosRoll = cos(angles(1));
    sinRoll = sin(angles(1));
    cosPitch = cos(angles(2));
    sinPitch = sin(angles(2));
    cosYaw = cos(angles(3));
    sinYaw = sin(angles(3));
    rotationMatrix = [ ...
                      cosYaw * cosPitch, ...
                      cosYaw * sinPitch * sinRoll - sinYaw * cosRoll, ...
                      cosYaw * sinPitch * cosRoll + sinYaw * sinRoll; ...
                      sinYaw * cosPitch, ...
                      sinYaw * sinPitch * sinRoll + cosYaw * cosRoll, ...
                      sinYaw * sinPitch * cosRoll - cosYaw * sinRoll; ...
                      -sinPitch, cosPitch * sinRoll, cosPitch * cosRoll];
end

function [x, y, z] = spring_curve(bottom, top, radius, turns)
    direction = top - bottom;
    if norm(direction) < eps
        direction = [0 0 1];
    end
    direction = direction / norm(direction);
    helper = [1 0 0];
    if abs(dot(helper, direction)) > 0.9
        helper = [0 1 0];
    end
    radialUnitU = cross(direction, helper);
    radialUnitU = radialUnitU / norm(radialUnitU);
    radialUnitV = cross(direction, radialUnitU);
    pathFraction = linspace(0, 1, 100).';
    % Smoothly taper the coil at its two attachment points.
    envelope = min(1, min(pathFraction * 12, (1 - pathFraction) * 12));
    points = bottom + pathFraction .* (top - bottom) + radius * envelope .* ( ...
                                                                             cos(2 * pi * turns * pathFraction) .* radialUnitU + sin(2 * pi * turns * pathFraction) .* radialUnitV);
    x = points(:, 1);
    y = points(:, 2);
    z = points(:, 3);
end

function [writer, path] = open_video(outputFolder, fileTag, frameRate)
    path = fullfile(outputFolder, ['vibration_3d_' fileTag '.mp4']);
    writer = [];
    try
        writer = VideoWriter(path, 'MPEG-4');
        writer.FrameRate = frameRate;
        open(writer);
    catch mp4Error
        close_video(writer);
        warning('Vibration3D:AVIFallback', 'MPEG-4 unavailable (%s). Trying Motion JPEG AVI.', mp4Error.message);
        path = fullfile(outputFolder, ['vibration_3d_' fileTag '.avi']);
        writer = VideoWriter(path, 'Motion JPEG AVI');
        writer.FrameRate = frameRate;
        open(writer);
    end
end

function close_video(writer)
    if ~isempty(writer)
        try
            close(writer);
        catch
        end %#ok<CTCH>
    end
end

function cleanup_figure(figureHandle, shouldClose)
    if shouldClose && isgraphics(figureHandle)
        close(figureHandle);
    end
end

function options = animation_options(options)
    % 표시 배율·영상 속도·창 옵션을 준비한다.
    options = set_default(options, 'visible', 'on');
    options = set_default(options, 'exportVideo', false);
    options = set_default(options, 'maxFrames', 240);
    options = set_default(options, 'motionScale', 30);
    % [주2] motionScale은 장면 속 이동과 회전을 함께 확대하는 표시 배율입니다.
    % 실제 계산된 변위·각도는 바뀌지 않으며 오른쪽 그래프에는 원래 수치를 표시합니다.
    options = set_default(options, 'rotorSpeedScale', 0.02);
    % 빠른 회전은 영상 프레임만으로 구분하기 어려워 회전자 표시 각도를 줄입니다.
    % 이는 실제 회전수를 바꾸는 설정이 아니며 잔상·역회전처럼 보이는 에일리어싱도 가능합니다.
    options = set_default(options, 'frameRate', 30);
    options = set_default(options, 'realtime', false);
    options = set_default(options, 'closeFigure', strcmpi(options.visible, 'off'));
    validateattributes(options.motionScale, {'numeric'}, {'scalar', 'finite', 'positive'});
    validateattributes(options.rotorSpeedScale, {'numeric'}, {'scalar', 'finite', 'positive'});
    validateattributes(options.maxFrames, {'numeric'}, {'scalar', 'integer', '>=', 2});
    validateattributes(options.frameRate, {'numeric'}, {'scalar', 'finite', 'positive'});
    assert(any(strcmpi(options.visible, {'on', 'off'})), 'visible must be on or off.');
end

function validate_trajectory(result, parameters)
    % 궤적과 기하 입력의 크기·단위 전제를 확인한다.
    timeSeconds = result.t(:);
    poseHistory = result.q;
    accel = result.accel;
    validateattributes(timeSeconds, {'numeric'}, {'column', 'finite', 'real', 'nonempty'});
    assert(numel(timeSeconds) >= 2 && all(diff(timeSeconds) > 0), 'Time must be strictly increasing.');
    validateattributes(poseHistory, {'numeric'}, {'size', [numel(timeSeconds), 6], 'finite', 'real'});
    validateattributes(accel, {'numeric'}, {'size', [numel(timeSeconds), 3], 'finite', 'real'});
    rotorAngle = result.rotor_angle(:);
    rpm = result.rpm(:);
    validateattributes(rotorAngle, {'numeric'}, {'size', [numel(timeSeconds), 1], 'finite', 'real'});
    validateattributes(rpm, {'numeric'}, {'size', [numel(timeSeconds), 1], 'finite', 'real'});
    assert(isstruct(parameters) && isfield(parameters, 'geometry'), 'p.geometry is required.');
    geometry = parameters.geometry;
    validateattributes(geometry.body_size, {'numeric'}, {'size', [1, 3], 'finite', 'positive'});
    validateattributes(geometry.mount_points, {'numeric'}, {'size', [4, 3], 'finite', 'real'});
    validateattributes(geometry.sensor_position, {'numeric'}, {'size', [1, 3], 'finite', 'real'});
    validateattributes(geometry.shaft_length, {'numeric'}, {'scalar', 'finite', 'positive'});
    validateattributes(geometry.rotor_radius, {'numeric'}, {'scalar', 'finite', 'positive'});
end

function [scenario, fileTag] = animation_file_tag(result)
    % 시나리오 이름을 안전한 출력 파일명으로 바꾼다.
    scenario = 'scenario';
    if isfield(result, 'scenario')
        if isstruct(result.scenario) && isfield(result.scenario, 'name')
            scenario = char(result.scenario.name);
        elseif ischar(result.scenario) || isstring(result.scenario)
            scenario = char(result.scenario);
        end
    end
    fileTag = regexprep(scenario, '[^A-Za-z0-9_-]', '_');
    if isempty(fileTag)
        fileTag = 'scenario';
    end
end

function scene = create_animation_scene(result, parameters, options, scenario)
    % 몸체·회전자·지지대와 진단 그래프의 핸들을 반환한다.
    timeSeconds = result.t(:);
    poseHistory = result.q;
    accel = result.accel;
    geometry = parameters.geometry;
    figureHandle = figure('Color', [0.055 0.075 0.11], 'Name', 'Vibration NPU | 6-DOF research scene', ...
                          'NumberTitle', 'off', 'Visible', options.visible, 'Position', [60 60 1480 860]);
    try
        annotation(figureHandle, 'textbox', [0.035 0.935 0.94 0.045], ...
                   'String', ['6-DOF motor vibration  |  ' scenario], 'Interpreter', 'none', ...
                   'Color', [0.93 0.96 1], 'FontSize', 19, 'FontWeight', 'bold', 'EdgeColor', 'none');
        annotation(figureHandle, 'textbox', [0.035 0.898 0.94 0.035], ...
                   'String', sprintf(['Illustrative geometry / uncalibrated parameters  |  ' ...
                                      'Pose display gain x%.3g  |  Rotor angle display factor %.3g'], ...
                                     options.motionScale, options.rotorSpeedScale), ...
                   'Color', [0.69 0.79 0.90], 'FontSize', 10, 'EdgeColor', 'none');

        sceneAxes = axes('Parent', figureHandle, 'Position', [0.035 0.225 0.62 0.66]);
        style_axes(sceneAxes);
        hold(sceneAxes, 'on');
        axis(sceneAxes, 'equal');
        view(sceneAxes, [-36 24]);
        xlabel(sceneAxes, 'X / shaft axis [m]');
        ylabel(sceneAxes, 'Y [m]');
        zlabel(sceneAxes, 'Z [m]');
        set(sceneAxes, 'Projection', 'perspective');
        bodyLength = geometry.body_size(1);
        bodyRadius = min(geometry.body_size(2:3)) / 2;
        shaftRadius = bodyRadius * 0.16;
        rotorX = bodyLength / 2 + geometry.shaft_length * 0.70;
        springLength = max(0.022, 0.48 * geometry.body_size(3));
        baseTop = min(geometry.mount_points(:, 3)) - springLength;
        baseHalf = [max(bodyLength * 0.78, rotorX + geometry.rotor_radius * 0.15), ...
                    max(geometry.body_size(2) * 0.85, geometry.rotor_radius * 1.25)];
        draw_box(sceneAxes, [0 0 baseTop - 0.006], [2 * baseHalf 0.012], [0.23 0.28 0.35]);
        for baseXSign = [-1 1]
            for baseYSign = [-1 1]
                draw_box(sceneAxes, [baseXSign * baseHalf(1) * 0.85 baseYSign * baseHalf(2) * 0.80 baseTop + 0.001], ...
                         [0.008 0.008 0.003], [0.63 0.70 0.77]);
            end
        end
        body = draw_motor_body(sceneAxes, geometry, bodyLength, bodyRadius, shaftRadius);
        rotor = draw_rotor(sceneAxes, body, geometry, shaftRadius, rotorX);
        anchors = geometry.mount_points;
        anchors(:, 3) = baseTop + 0.002;
        % 지지대 아래 끝은 바닥에 고정하고 위 끝은 몸체 자세에 따라 옮깁니다.
        % 코일 곡선은 시각화용 도형이며 추가적인 스프링 물리 계산을 하지 않습니다.
        springs = gobjects(4, 1);
        for elementIndex = 1:4
            [springX, springY, springZ] = spring_curve(anchors(elementIndex, :), geometry.mount_points(elementIndex, :), 0.004, 6);
            springs(elementIndex) = plot3(sceneAxes, springX, springY, springZ, 'Color', [0.72 0.79 0.87], 'LineWidth', 1.5);
        end
        draw_triad(sceneAxes, [-baseHalf(1) * 0.80 -baseHalf(2) * 0.83 baseTop + 0.004], 0.03, true);
        trail = plot3(sceneAxes, NaN, NaN, NaN, 'Color', [0.98 0.52 0.30], 'LineWidth', 1.2);
        maxTranslation = max(abs(poseHistory(:, 1:3) * options.motionScale), [], 1);
        % A circumscribed radius encloses every displayed rotation, so camera bounds
        % remain fixed even when the pose gain makes a rotation appreciable.
        bodyExtent = max(norm([rotorX + 0.02 geometry.rotor_radius geometry.rotor_radius]), ...
                         max(sqrt(sum(geometry.mount_points.^2, 2)))) + 0.015;
        limit = max(maxTranslation + bodyExtent, [baseHalf abs(baseTop)] + 0.01);
        xlim(sceneAxes, [-limit(1) limit(1)]);
        ylim(sceneAxes, [-limit(2) limit(2)]);
        zlim(sceneAxes, [-limit(3) limit(3)]);
        camlight(sceneAxes, 'headlight');
        lighting(sceneAxes, 'gouraud');

        diagnostics = draw_diagnostic_plots(figureHandle, result);
        dispCursor = diagnostics.dispCursor;
        accCursor = diagnostics.accCursor;
        orbitMarker = diagnostics.orbitMarker;
        readout = diagnostics.readout;
        policyReadout = diagnostics.policyReadout;
        scene.hasPolicy = isfield(result, 'class_stream') && isfield(result, 'safety') ...
            && numel(result.class_stream) == numel(timeSeconds) && isequal(size(result.safety), [numel(timeSeconds), 7]);

        scene.body = body;
        scene.rotor = rotor;
        scene.rotorX = rotorX;
        scene.anchors = anchors;
        scene.springs = springs;
        scene.trail = trail;
        scene.dispCursor = dispCursor;
        scene.accCursor = accCursor;
        scene.orbitMarker = orbitMarker;
        scene.readout = readout;
        scene.policyReadout = policyReadout;
        scene.figure = figureHandle;
    catch creationError
        cleanup_figure(figureHandle, options.closeFigure);
        rethrow(creationError);
    end

end

function body = draw_motor_body(sceneAxes, geometry, bodyLength, bodyRadius, shaftRadius)
    % 하우징·축·센서·지지점의 몸체 도형을 만든다.
    body = hgtransform('Parent', sceneAxes);
    % [주4] 몸체에 속한 그림은 공통 좌표변환 아래 둡니다. 몸체가 움직이면
    % 센서·축도 함께 움직이며, 회전자는 몸체 안에서 한 번 더 회전합니다.
    draw_cylinder_x(body, [-bodyLength / 2 0 0], bodyLength, bodyRadius, [0.22 0.48 0.66]);
    for x = linspace(-0.39 * bodyLength, 0.37 * bodyLength, 10)
        draw_cylinder_x(body, [x 0 0], 0.013 * bodyLength, 1.075 * bodyRadius, [0.37 0.62 0.76]);
    end
    draw_cylinder_x(body, [-bodyLength / 2 - 0.003 0 0], 0.007, bodyRadius * 0.96, [0.15 0.26 0.34]);
    draw_cylinder_x(body, [bodyLength / 2 - 0.003 0 0], 0.007, bodyRadius * 0.96, [0.15 0.26 0.34]);
    draw_cylinder_x(body, [bodyLength / 2 0 0], geometry.shaft_length, shaftRadius, [0.74 0.79 0.83]);
    plot3_local(body, [-0.60 * bodyLength bodyLength / 2 + geometry.shaft_length], [0 0], [0 0], ...
                'Color', [0.75 0.84 0.90], 'LineStyle', '--', 'LineWidth', 0.7);
    for elementIndex = 1:4
        draw_box(body, geometry.mount_points(elementIndex, :) + [0 0 0.004], [0.022 0.015 0.008], ...
                 [0.27 0.41 0.51]);
    end
    sensorSize = [0.019 0.013 0.006];
    draw_box(body, geometry.sensor_position + sensorSize .* [0 0 0.5], sensorSize, [0.10 0.78 0.50]);
    text('Parent', body, 'Position', geometry.sensor_position + [0 0 0.013], ...
         'String', '3-axis sensor', 'Color', [0.48 1 0.75], 'FontSize', 9);
    draw_triad(body, geometry.sensor_position + [0 0 sensorSize(3)], 0.017, false);
    plot3_local(body, 0, 0, 0, 'Marker', 'o', 'Color', [1 0.91 0.38], ...
                'MarkerFaceColor', [1 0.91 0.38], 'MarkerSize', 4);

end

function rotor = draw_rotor(sceneAxes, body, geometry, shaftRadius, rotorX)
    % 몸체 아래에 회전자 변환과 편심 질량 도형을 만든다.
    rotor = hgtransform('Parent', body);
    draw_cylinder_x(rotor, [-0.003 0 0], 0.006, geometry.rotor_radius, [0.80 0.62 0.25]);
    draw_cylinder_x(rotor, [-0.004 0 0], 0.008, shaftRadius * 1.7, [0.47 0.50 0.54]);
    draw_cylinder_x(rotor, [0.003 geometry.rotor_radius * 0.70 0], 0.008, ...
                    geometry.rotor_radius * 0.19, [0.96 0.30 0.18]);
    plot3_local(rotor, [0.004 0.004], [0 geometry.rotor_radius * 0.70], [0 0], ...
                'Color', [1 0.91 0.63], 'LineWidth', 2);
    text(sceneAxes, rotorX, 0, geometry.rotor_radius + 0.013, 'Eccentric rotor', ...
         'Color', [1 0.80 0.43], 'FontSize', 9, 'HorizontalAlignment', 'center');
end

function diagnostics = draw_diagnostic_plots(figureHandle, result)
    % 실제 단위의 변위·가속도·궤적과 상태 표시창을 만든다.
    timeSeconds = result.t(:);
    poseHistory = result.q;
    accel = result.accel;
    colors = [0.98 0.44 0.37; 0.39 0.86 0.58; 0.39 0.68 1];
    dispAxes = axes('Parent', figureHandle, 'Position', [0.715 0.665 0.255 0.19]);
    % [주5] 변위 그래프는 m를 um로, 각도 표시는 rad를 mrad로 바꿔 읽기 쉽게 합니다.
    % 이 단위 변환과 장면 확대 배율은 서로 다른 것이므로 수치를 구분해서 읽습니다.
    style_axes(dispAxes);
    hold(dispAxes, 'on');
    for elementIndex = 1:3
        plot(dispAxes, timeSeconds, poseHistory(:, elementIndex) * 1e6, 'Color', colors(elementIndex, :), 'LineWidth', 0.9);
    end
    title(dispAxes, 'Physical CG translation', 'Color', [0.9 0.94 1]);
    ylabel(dispAxes, 'Displacement [um]');
    xlim(dispAxes, [timeSeconds(1) timeSeconds(end)]);
    legend(dispAxes, {'X', 'Y', 'Z'}, 'Location', 'northeast', 'TextColor', [0.9 0.94 1], ...
           'Color', [0.07 0.10 0.15], 'Orientation', 'horizontal');
    dispCursor = plot(dispAxes, [timeSeconds(1) timeSeconds(1)], ylim(dispAxes), 'w:', 'LineWidth', 1.1);
    accAxes = axes('Parent', figureHandle, 'Position', [0.715 0.405 0.255 0.19]);
    style_axes(accAxes);
    hold(accAxes, 'on');
    for elementIndex = 1:3
        plot(accAxes, timeSeconds, accel(:, elementIndex), 'Color', colors(elementIndex, :), 'LineWidth', 0.8);
    end
    title(accAxes, 'Dynamic acceleration at sensor', 'Color', [0.9 0.94 1]);
    ylabel(accAxes, 'Acceleration [m/s^2]');
    xlabel(accAxes, 'Physical time [s]');
    xlim(accAxes, [timeSeconds(1) timeSeconds(end)]);
    accCursor = plot(accAxes, [timeSeconds(1) timeSeconds(1)], ylim(accAxes), 'w:', 'LineWidth', 1.1);
    orbitAxes = axes('Parent', figureHandle, 'Position', [0.745 0.085 0.205 0.23]);
    style_axes(orbitAxes);
    hold(orbitAxes, 'on');
    plot(orbitAxes, poseHistory(:, 2) * 1e6, poseHistory(:, 3) * 1e6, 'Color', [0.40 0.49 0.61], 'LineWidth', 0.6);
    orbitMarker = plot(orbitAxes, poseHistory(1, 2) * 1e6, poseHistory(1, 3) * 1e6, 'o', ...
                       'MarkerFaceColor', [1 0.59 0.31], 'MarkerEdgeColor', 'none', 'MarkerSize', 6);
    title(orbitAxes, 'Physical CG orbit (Y-Z)', 'Color', [0.9 0.94 1]);
    xlabel(orbitAxes, 'Y [um]');
    ylabel(orbitAxes, 'Z [um]');
    axis(orbitAxes, 'equal');
    orbitLimit = max(1e-3, max(abs(poseHistory(:, 2:3)), [], 'all') * 1e6 * 1.1);
    xlim(orbitAxes, [-orbitLimit orbitLimit]);
    ylim(orbitAxes, [-orbitLimit orbitLimit]);
    readout = annotation(figureHandle, 'textbox', [0.045 0.035 0.62 0.165], ...
                         'String', '', 'Color', [0.89 0.94 1], 'FontSize', 10, 'FontName', 'FixedWidth', ...
                         'EdgeColor', [0.28 0.38 0.48], 'BackgroundColor', [0.075 0.11 0.16], ...
                         'Margin', 10, 'Interpreter', 'none');
    policyReadout = annotation(figureHandle, 'textbox', [0.045 0.202 0.62 0.027], ...
                               'String', 'Physical replay; classification data not provided.', ...
                               'Color', [0.69 0.79 0.90], 'FontSize', 10, 'EdgeColor', 'none', 'Interpreter', 'none');
    diagnostics.dispCursor = dispCursor;
    diagnostics.accCursor = accCursor;
    diagnostics.orbitMarker = orbitMarker;
    diagnostics.readout = readout;
    diagnostics.policyReadout = policyReadout;
end

function update_frame(sampleIndex, result, parameters, options, scene, timelineSpeed)
    timeSeconds = result.t(:);
    poseHistory = result.q;
    accel = result.accel;
    rpm = result.rpm(:);
    rotorAngle = result.rotor_angle(:);
    geometry = parameters.geometry;
    body = scene.body;
    rotor = scene.rotor;
    rotorX = scene.rotorX;
    anchors = scene.anchors;
    springs = scene.springs;
    trail = scene.trail;
    dispCursor = scene.dispCursor;
    accCursor = scene.accCursor;
    orbitMarker = scene.orbitMarker;
    readout = scene.readout;
    policyReadout = scene.policyReadout;
    hasPolicy = scene.hasPolicy;
    % [주7] q의 roll/pitch/yaw로 표시 회전행렬을 만들고 이동 벡터를 붙입니다.
    % 그리기는 유한 회전행렬을 쓰지만 원래 역학은 작은 각도 근사라는 점은 같습니다.
    pose = eye(4);
    pose(1:3, 1:3) = rotation_zyx(poseHistory(sampleIndex, 4:6) * options.motionScale);
    pose(1:3, 4) = (poseHistory(sampleIndex, 1:3) * options.motionScale).';
    set(body, 'Matrix', pose);
    rotorPose = eye(4);
    rotorPose(1:3, 1:3) = rotation_zyx([rotorAngle(sampleIndex) * options.rotorSpeedScale 0 0]);
    rotorPose(1, 4) = rotorX;
    set(rotor, 'Matrix', rotorPose);
    endpoints = (pose(1:3, 1:3) * geometry.mount_points.' + pose(1:3, 4)).';
    for supportIndex = 1:4
        [springX, springY, springZ] = spring_curve(anchors(supportIndex, :), endpoints(supportIndex, :), 0.004, 6);
        set(springs(supportIndex), 'XData', springX, 'YData', springY, 'ZData', springZ);
    end
    tailStart = max(1, sampleIndex - round(0.7 / median(diff(timeSeconds))));
    shownTrail = poseHistory(tailStart:sampleIndex, 1:3) * options.motionScale;
    set(trail, 'XData', shownTrail(:, 1), 'YData', shownTrail(:, 2), 'ZData', shownTrail(:, 3));
    set(dispCursor, 'XData', [timeSeconds(sampleIndex) timeSeconds(sampleIndex)]);
    set(accCursor, 'XData', [timeSeconds(sampleIndex) timeSeconds(sampleIndex)]);
    set(orbitMarker, 'XData', poseHistory(sampleIndex, 2) * 1e6, 'YData', poseHistory(sampleIndex, 3) * 1e6);
    if hasPolicy
        if isfield(result, 'frame_index') && sampleIndex < result.frame_index(1)
            policyText = 'NPU: waiting for 64 samples | policy observer; forcing is prescribed';
        else
            policyText = sprintf(['NPU class %d | warn %d | derate %d | latch %d | ' ...
                                  'allowed %.0f%% (observer only)'], result.class_stream(sampleIndex), ...
                                 result.safety(sampleIndex, 2:4), 100 * result.safety(sampleIndex, 6));
        end
        set(policyReadout, 'String', policyText);
    end
    set(readout, 'String', sprintf([ ...
                                    't = %7.3f s   rpm = %7.1f   true rotor angle = %6.1f deg (mod 360)\n' ...
                                    'CG [X Y Z] = [%9.2f %9.2f %9.2f] um\n' ...
                                    'roll/pitch/yaw = [%8.3f %8.3f %8.3f] mrad\n' ...
                                    'Dynamic sensor a = [%8.3f %8.3f %8.3f] m/s^2\n' ...
                                    'Scene pose x%.3g; rotor angle x%.3g; movie timeline x%.3g. May alias.'], ...
                                   timeSeconds(sampleIndex), rpm(sampleIndex), mod(rotorAngle(sampleIndex) * 180 / pi, 360), poseHistory(sampleIndex, 1:3) * 1e6, ...
                                   poseHistory(sampleIndex, 4:6) * 1e3, accel(sampleIndex, :), options.motionScale, options.rotorSpeedScale, ...
                                   timelineSpeed));
end

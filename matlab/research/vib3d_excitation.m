function input = vib3d_excitation(parameters, scenario)
    % [읽기 안내] 정상·불평형·정렬 불량·리플의 가상 외력을 만드는 함수입니다.
    % 입력 p는 설정, scenario는 시나리오 이름입니다. 출력 input.t는 N×1(s),
    % input.wrench는 N×6([힘 3축 N, 토크 3축 N m])이며 시간별 외력을 담습니다.
    % [주1] 고장 이름은 물리 현상을 설명하기 위한 가정입니다. 실제 측정 파형이나
    % 진단 정답 라벨이 아니며, 회전자 속도도 모델 밖에서 지정합니다.
    % VIB3D_EXCITATION Prescribed synthetic rotor load, not ripplePhase calibrated diagnosis.
    % Shaft is +X. Radial unbalance rotates in YZ. Torque includes r_force x forceHistory.
    if nargin < 2
        scenario = 'normal';
    end
    scenario = char(scenario);
    assert(any(strcmp(scenario, {'normal', 'unbalance', 'misalignment', 'ripple'})), ...
           'vib3d:Scenario', 'Unknown scenario: %s', scenario);
    timeSeconds = (0:round(parameters.duration / parameters.dt))' * parameters.dt;
    ramp = min(1, timeSeconds / parameters.rotor.ramp_time);
    ramp = 3 * ramp.^2 - 2 * ramp.^3;
    % [주2] 부드러운 속도 상승으로 시작 순간의 급격한 입력을 줄입니다.
    % RPM×2*pi/60으로 rad/s로 바꾸고 적분하면 회전자 각도(rad)가 됩니다.
    rpm = parameters.rotor.rpm_start + (parameters.rotor.rpm_final - parameters.rotor.rpm_start) * ramp ...
        + parameters.rotor.speed_modulation_rpm * sin(2 * pi * parameters.rotor.speed_modulation_hz * timeSeconds);
    angularSpeed = rpm * (2 * pi / 60);
    rotorAngle = cumtrapz(timeSeconds, angularSpeed);
    angularAcceleration = gradient(angularSpeed, parameters.dt);
    eccentricMassRadius = parameters.rotor.normal_unbalance;
    % [주3] U는 편심 질량×반경입니다. eccentricMassRadius*angularSpeed^2는 회전에 따른 힘 크기이고,
    % eccentricMassRadius*angularAcceleration 항은 속도가 변할 때 생기는 접선 방향 반력을 반영합니다.
    % 축은 X 방향이므로 원심 불평형 힘은 주로 Y-Z 평면에서 회전합니다.
    if strcmp(scenario, 'unbalance')
        eccentricMassRadius = parameters.rotor.fault_unbalance;
    end
    % Reaction of prescribed eccentric mass includes angular acceleration.
    forceHistory = [0.025 * sin(rotorAngle + 0.3), ...
                    eccentricMassRadius * (angularSpeed.^2 .* cos(rotorAngle) + angularAcceleration .* sin(rotorAngle)), ...
                    eccentricMassRadius * (angularSpeed.^2 .* sin(rotorAngle) - angularAcceleration .* cos(rotorAngle))];
    torqueHistory = zeros(numel(timeSeconds), 3);
    torqueHistory(:, 1) = 0.0003 * sin(2 * rotorAngle);
    switch scenario
        % 정렬 불량에는 회전수의 2배 성분을, 리플에는 기본파와 홀수 고조파를
        % 더해 비교합니다. 실제 장비의 고장별 고유 파형을 식별한 결과는 아닙니다.
        case 'misalignment'
            forceHistory = forceHistory + [0.24 * sin(2 * rotorAngle + 0.4), 0.10 * cos(2 * rotorAngle), ...
                                           0.10 * sin(2 * rotorAngle)];
            torqueHistory(:, 2) = 0.0015 * sin(2 * rotorAngle + 0.2);
        case 'ripple'
            ripplePhase = 2 * pi * parameters.rotor.ripple_hz * timeSeconds;
            rippleWave = sin(ripplePhase) + sin(3 * ripplePhase) / 3 + sin(5 * ripplePhase) / 5;
            forceHistory(:, 1) = forceHistory(:, 1) + 0.30 * rippleWave;
            torqueHistory(:, 1) = torqueHistory(:, 1) + 0.0035 * rippleWave;
    end
    forceLeverArm = repmat(parameters.geometry.force_position, numel(timeSeconds), 1);
    % [주4] 힘이 무게중심에서 떨어진 위치에 작용하면 forceLeverArm×forceHistory 토크도 생깁니다.
    % 지정한 직접 토크 T와 이 모멘트를 더해 6자유도 입력을 완성합니다.
    input.t = timeSeconds;
    input.wrench = [forceHistory, torqueHistory + cross(forceLeverArm, forceHistory, 2)];
    input.rotor_angle = rotorAngle;
    input.rpm = rpm;
    input.scenario = scenario;
    input.description = ['Synthetic ' scenario ' load; prescribed rotor RPM, ' ...
                         'not gearbox-output speed or a measured fault signature.'];
end

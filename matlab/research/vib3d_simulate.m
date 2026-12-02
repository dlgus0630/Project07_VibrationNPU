function result = vib3d_simulate(parameters, excitation)
    % [읽기 안내] 설정 p와 시간별 외력 input으로 합성 진동 응답을 계산합니다.
    % 출력 result.q는 N×6(m, rad), qd는 N×6(m/s, rad/s), accel은 N×3(m/s^2),
    % raw는 N×3의 int16 센서 카운트입니다. N은 저장된 시간점 수입니다.
    % 함수의 sensorSpecificForce 이름은 가상 센서 출력을 뜻하며 실제 계측 파일이 아닙니다.
    % VIB3D_SIMULATE Exact ZOH state update, left-endpoint outputs at timeSeconds(sampleIndex).
    % Wrench(sampleIndex,:) is held on [timeSeconds(sampleIndex),timeSeconds(sampleIndex+1)). No Control/Signal toolbox needed.
    plant = vib3d_plant_matrices(parameters);
    timeSeconds = excitation.t(:);
    wrenchHistory = double(excitation.wrench);
    sampleCount = numel(timeSeconds);
    assert(sampleCount >= 2 && isequal(size(wrenchHistory), [sampleCount 6]) && all(isfinite(wrenchHistory(:))));
    assert(all(abs(diff(timeSeconds) - parameters.dt) < max(1e-12, 1e-8 * parameters.dt)), ...
           'vib3d:TimeGrid', 'Input must use uniform p.dt sampling.');
    assert(numel(parameters.initial_state) == 12 && all(isfinite(parameters.initial_state(:))));
    stateHistory = zeros(sampleCount, 12);
    stateHistory(1, :) = parameters.initial_state(:)';
    % [주1] stateHistory(sampleIndex)는 timeSeconds(sampleIndex)의 상태입니다. wrenchHistory(sampleIndex)를 다음 시각까지 일정하게 유지해
    % stateHistory(sampleIndex+1)을 계산하므로 입력과 출력의 시간 인덱스를 한 칸 밀면 안 됩니다.
    for sampleIndex = 1:sampleCount - 1
        stateHistory(sampleIndex + 1, :) = (plant.Ad * stateHistory(sampleIndex, :)' + plant.Bd * wrenchHistory(sampleIndex, :)')';
    end
    dynamicAcceleration = stateHistory * plant.Cacc' + wrenchHistory * plant.Dacc';
    % [주2] acc는 진동으로 생기는 동적 가속도입니다. specific에는 기울기에 따른
    % 중력 투영과 정지 시 Z축의 +1 g가 포함되어 가속도계 출력을 설명합니다.
    specificForce = stateHistory * plant.Cspecific' + wrenchHistory * plant.Dspecific' + repmat(plant.gravity_offset', sampleCount, 1);
    % RandStream is local: this function does not alter the caller's RNG state.
    noiseStream = RandStream('mt19937ar', 'Seed', parameters.seed);
    % [주3] 고정 seed의 잡음은 같은 가상 실험을 다시 비교하기 위한 장치입니다.
    % 지역 난수기를 써서 다른 코드의 난수 상태를 바꾸지 않으며, 실측값은 아닙니다.
    sensorNoise = bsxfun(@times, randn(noiseStream, sampleCount, 3), parameters.sensor.noise_std(:)');
    sensorSpecificForce = specificForce + sensorNoise + repmat(parameters.sensor.bias(:)', sampleCount, 1);
    unclippedCounts = round(sensorSpecificForce * parameters.sensor.counts_per_g / parameters.gravity);
    % [주4] m/s^2를 g로 나누고 counts/g를 곱해 정수 센서값으로 만듭니다.
    % int16 범위 밖은 잘라 저장하고 saturated에 기록해 포화 여부를 확인합니다.
    raw = int16(max(-32768, min(32767, unclippedCounts)));
    result.t = timeSeconds;
    result.q = stateHistory(:, 1:6);
    result.qd = stateHistory(:, 7:12);
    result.accel = dynamicAcceleration;
    result.specific_force = specificForce;
    result.measured_specific_force = sensorSpecificForce;
    result.raw = raw;
    result.saturated = unclippedCounts > 32767 | unclippedCounts < -32768;
    result.sensor_noise = sensorNoise;
    result.rotor_angle = excitation.rotor_angle;
    result.rpm = excitation.rpm;
    result.wrench = wrenchHistory;
    result.scenario = excitation.scenario;
    % [주5] energy는 운동+탄성 에너지(J), dissipation은 감쇠 소모율(W),
    % input_power는 외력이 주는 일률(W)입니다. 수치해의 물리적 일관성을 봅니다.
    result.energy = 0.5 * sum((result.qd * plant.M) .* result.qd, 2) ...
        + 0.5 * sum((result.q * plant.K) .* result.q, 2);
    result.dissipation = sum((result.qd * plant.C) .* result.qd, 2);
    result.input_power = sum(result.qd .* wrenchHistory, 2);
end

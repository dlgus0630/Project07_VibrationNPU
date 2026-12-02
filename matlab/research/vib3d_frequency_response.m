function [frequency, accelerationResponse, forceAxis] = vib3d_frequency_response(parameters, plant)
    % VIB3D_FREQUENCY_RESPONSE 무게중심 단위 힘에서 센서 가속도까지의 모델 FRF.
    % 출력 frequency [Hz], accelerationResponse [주파수 수 x 3]의 단위는 (m/s^2)/N.
    frequency = linspace(0, min(450, parameters.fs * 0.45), 2001)';
    accelerationResponse = zeros(numel(frequency), 3);
    forceAxis = parameters.analysis.frf_force_axis;
    assert(ismember(forceAxis, 1:3), 'FRF excitation must be a translational force.');
    for frequencyIndex = 1:numel(frequency)
        accelerationResponse(frequencyIndex, :) = (plant.Cacc * ((1i * 2 * pi * frequency(frequencyIndex) * eye(12) - plant.A) ...
                                                                 \ plant.B(:, forceAxis)) + plant.Dacc(:, forceAxis)).';
    end
end

function modelPath = build_research_model(outputFolder, parameters, plant, result, model)
    % BUILD_RESEARCH_MODEL 6자유도 계산과 FFT·NPU의 Simulink 모델을 생성한다.
    % 입력 outputFolder : 저장 폴더, parameters : 물리·센서 설정,
    % plant : 상태공간 행렬, result : 입력 이력, model : 정수 신경망 계수.
    % 출력 modelPath : .slx 경로. 각 build_* 함수는 해당 하위 블록을 연결한다.

    modelName = 'vibration_npu_3d';
    if ~exist(outputFolder, 'dir')
        mkdir(outputFolder);
    end
    if bdIsLoaded(modelName)
        close_system(modelName, 0);
    end
    load_system('simulink');
    new_system(modelName);
    set_param(modelName, 'Solver', 'FixedStepDiscrete', 'FixedStep', num2str(parameters.dt, 17), ...
              'StopTime', num2str(result.t(end), 17), 'ReturnWorkspaceOutputs', 'on');
    modelWorkspace = get_param(modelName, 'ModelWorkspace');
    % [주2] 행렬과 시간별 외력을 모델 작업공간에 담아 .slx가 입력을 보유하게 합니다.
    % 참고 MATLAB 결과에서 궤적을 그대로 재생하는 대신, 같은 외력으로 Simulink가
    % 상태를 별도로 갱신하여 두 구현의 수치 결과를 비교할 수 있게 합니다.
    assignin(modelWorkspace, 'Ad', plant.Ad);
    assignin(modelWorkspace, 'Bd', plant.Bd);
    assignin(modelWorkspace, 'Cy', [eye(12); plant.Cacc; plant.Cspecific]);
    assignin(modelWorkspace, 'Dy', [zeros(12, 6); plant.Dacc; plant.Dspecific]);
    assignin(modelWorkspace, 'x0', parameters.initial_state(:));
    assignin(modelWorkspace, 'wrench_data', [result.t result.wrench]);
    assignin(modelWorkspace, 'noise_data', [result.t result.sensor_noise]);
    assignin(modelWorkspace, 'heartbeat_data', [result.t double(result.heartbeat)]);
    % The saved model carries its input data/matrices. Helpers are in the input ZIP.
    set_param(modelName, 'InitFcn', sprintf(['research_root=fileparts(fileparts(fileparts(get_param(bdroot,''FileName''))));\n' ...
                                             'addpath(fullfile(research_root,''matlab''),fullfile(research_root,''matlab'',''research''));']));

    build_excitation_sources(modelName, parameters);

    build_mechanical_body(modelName, parameters);

    build_accelerometer(modelName, parameters);

    build_frame_acquisition(modelName);

    build_integer_inference(modelName, model);

    build_policy_observer(modelName, parameters);

    wire(modelName, '01_Excitation/1', '02_Housing_6DOF/1');
    wire(modelName, '02_Housing_6DOF/3', '03_XYZ_Accelerometer/1');
    wire(modelName, '01_Excitation/2', '03_XYZ_Accelerometer/2');
    wire(modelName, '03_XYZ_Accelerometer/1', '04_X_axis_64_sample_frames/1');
    wire(modelName, '04_X_axis_64_sample_frames/1', '05_FFT64_INT8_NPU/1');
    wire(modelName, '04_X_axis_64_sample_frames/2', '05_FFT64_INT8_NPU/Enable');
    wire(modelName, '05_FFT64_INT8_NPU/4', '06_Safety_policy_observer/1');
    wire(modelName, '04_X_axis_64_sample_frames/2', '06_Safety_policy_observer/2');
    wire(modelName, '01_Excitation/3', '06_Safety_policy_observer/3');

    build_research_logs(modelName, parameters);

    note(modelName, 'VIBRATION NPU | 6-DOF mechanics -> XYZ sensing -> FPGA-compatible X-only FFT/INT8 inference', [35 20 1380 65]);
    note(modelName, ['Illustrative mechanical parameters; see research guide. 3D playback uses logged q(t). ' ...
                     'Synthetic predictions do not establish real fault accuracy.'], [35 570 1390 620]);
    set_param(modelName, 'Location', [30 50 1510 780], 'ZoomFactor', 'FitSystem');
    modelPath = fullfile(outputFolder, [modelName '.slx']);
    save_system(modelName, modelPath);
end

function path = subsystem(parent, name, position)
    path = [parent '/' name];
    add_block('built-in/Subsystem', path, 'Position', position, 'BackgroundColor', 'lightBlue');
end

function port(parent, direction, name, index, position)
    add_block(['built-in/' direction 'port'], [parent '/' direction '_' name], ...
              'Port', num2str(index), 'Position', position);
end

function chart(parent, name, script, position)
    % 아래 보조 함수들은 블록·포트·배선·주석을 만드는 반복 작업을 묶은 것입니다.
    % chart는 MATLAB Function 블록의 내부 코드를 설정합니다.
    path = [parent '/' name];
    add_block('simulink/User-Defined Functions/MATLAB Function', path, 'Position', position);
    functionChart = find(sfroot, '-isa', 'Stateflow.EMChart', 'Path', path);
    assert(isscalar(functionChart), 'Could not configure MATLAB Function: %s', path);
    functionChart.Script = script;
end

function wire(parent, source, destination)
    add_line(parent, source, destination, 'autorouting', 'on');
end

function note(parent, content, position)
    annotation = Simulink.Annotation(parent, content);
    annotation.Position = position;
    annotation.FontSize = 12;
end

function build_excitation_sources(modelName, parameters)
    % 외력·센서 잡음·heartbeat 입력을 만든다.
    source = subsystem(modelName, '01_Excitation', [35 140 180 285]);
    % From Workspace의 Interpolate='off'는 샘플 사이를 직선으로 잇지 않고
    % 이전 값을 유지합니다. 정확한 ZOH 상태행렬의 입력 가정과 일치해야 합니다.
    variables = {'wrench_data', 'noise_data', 'heartbeat_data'};
    names = {'Wrench_N_Nm', 'Sensor_noise_mps2', 'Heartbeat_100ms'};
    for portIndex = 1:3
        add_block('simulink/Sources/From Workspace', [source '/' names{portIndex}], ...
                  'VariableName', variables{portIndex}, 'Interpolate', 'off', ...
                  'OutputAfterFinalValue', 'Holding final value', 'SampleTime', num2str(parameters.dt, 17), ...
                  'Position', [35 35 + 65 * portIndex 195 65 + 65 * portIndex]);
        port(source, 'Out', names{portIndex}, portIndex, [250 40 + 65 * portIndex 280 60 + 65 * portIndex]);
        wire(source, [names{portIndex} '/1'], ['Out_' names{portIndex} '/1']);
    end
    note(source, 'Deterministic SI forcing + seeded noise; heartbeat is a sampled PS stimulus.', [25 25 540 55]);

end

function build_mechanical_body(modelName, parameters)
    % 12개 상태의 6자유도 이산 상태공간 블록을 만든다.
    body = subsystem(modelName, '02_Housing_6DOF', [240 130 415 230]);
    % [주3] 상태는 [q;qdot]의 12개, 외력은 [F;T]의 6개입니다.
    % 출력 18개를 상태 12개·동적 가속도 3개·중력 상수 제외 비력 3개로 나눕니다.
    port(body, 'In', 'Wrench', 1, [20 95 50 115]);
    add_block('simulink/Discrete/Discrete State-Space', [body '/Exact_ZOH_coupled_mechanics'], ...
              'A', 'Ad', 'B', 'Bd', 'C', 'Cy', 'D', 'Dy', 'InitialCondition', 'x0', ...
              'SampleTime', num2str(parameters.dt, 17), 'Position', [100 70 310 145]);
    add_block('simulink/Signal Routing/Demux', [body '/State_acceleration_specific_force'], ...
              'Outputs', '[12 3 3]', 'Position', [355 65 360 160]);
    wire(body, 'In_Wrench/1', 'Exact_ZOH_coupled_mechanics/1');
    wire(body, 'Exact_ZOH_coupled_mechanics/1', 'State_acceleration_specific_force/1');
    outs = {'State_q_qdot', 'Sensor_dynamic_accel', 'Specific_force_without_g0'};
    for portIndex = 1:3
        port(body, 'Out', outs{portIndex}, portIndex, [460 30 + 55 * portIndex 490 50 + 55 * portIndex]);
        wire(body, sprintf('State_acceleration_specific_force/%d', portIndex), ['Out_' outs{portIndex} '/1']);
    end
    note(body, ['M*qdd + C*qd + K*q = [F;T]; q = x,y,z,roll,pitch,yaw. ' ...
                'Full mount coupling; sensor offset and linearized gravity are explicit output maps.'], [20 220 670 275]);

end

function build_accelerometer(modelName, parameters)
    % 중력·바이어스·잡음을 더해 정수 센서 코드를 만든다.
    sensor = subsystem(modelName, '03_XYZ_Accelerometer', [480 145 645 255]);
    % [주4] 비력에 정지 시 +1 g, 가정한 바이어스와 합성 잡음을 더합니다.
    % 마지막에 센서 카운트로 반올림·포화합니다. 실제 측정 데이터가 아닙니다.
    port(sensor, 'In', 'Specific_without_g0', 1, [20 80 50 100]);
    port(sensor, 'In', 'Noise', 2, [20 155 50 175]);
    add_block('simulink/Sources/Constant', [sensor '/Gravity_at_equilibrium'], ...
              'Value', mat2str([0; 0; parameters.gravity], 17), 'Position', [75 220 175 250]);
    add_block('simulink/Sources/Constant', [sensor '/Bias_mps2'], ...
              'Value', mat2str(parameters.sensor.bias(:), 17), 'Position', [75 285 175 315]);
    add_block('simulink/Math Operations/Sum', [sensor '/Specific_force'], ...
              'Inputs', '++++', 'Position', [225 85 255 230]);
    wire(sensor, 'In_Specific_without_g0/1', 'Specific_force/1');
    wire(sensor, 'In_Noise/1', 'Specific_force/2');
    wire(sensor, 'Gravity_at_equilibrium/1', 'Specific_force/3');
    wire(sensor, 'Bias_mps2/1', 'Specific_force/4');
    script = sprintf(['function raw=fcn(a)\n' ...
                      '    sensorCounts = a(:) * %.17g / %.17g;\n' ...
                      '    roundedCounts = round(sensorCounts);\n' ...
                      '    raw = max(-32768, min(32767, roundedCounts));\nend'], ...
                     parameters.sensor.counts_per_g, parameters.gravity);
    chart(sensor, 'INT16_counts_at_2g', script, [320 125 485 185]);
    wire(sensor, 'Specific_force/1', 'INT16_counts_at_2g/1');
    port(sensor, 'Out', 'Raw_XYZ', 1, [550 145 580 165]);
    wire(sensor, 'INT16_counts_at_2g/1', 'Out_Raw_XYZ/1');
    note(sensor, 'Counts retained as exact integer-valued doubles, matching the existing MATLAB Golden.', [25 365 640 405]);

end

function build_frame_acquisition(modelName)
    % X축 64개 샘플을 모으고 프레임 완료를 출력한다.
    acquisitionSystem = subsystem(modelName, '04_X_axis_64_sample_frames', [710 150 900 255]);
    % [주5] 3축 중 X만 64개 모읍니다. fs=1 kHz, 첫 시각=0이면 첫 valid는
    % 63 ms에 발생하고 이후 64 ms마다 갱신됩니다. valid가 프레임 경계를 알려 줍니다.
    port(acquisitionSystem, 'In', 'Raw_XYZ', 1, [20 80 50 100]);
    script = sprintf(['function [frame,valid]=fcn(raw)\n' ...
                      'persistent buffer count\n' ...
                      'if isempty(count)\n' ...
                      '    buffer = zeros(64,1);\n' ...
                      '    count = 0;\n' ...
                      'end\n' ...
                      'count = count + 1;\n' ...
                      'buffer(count) = double(raw(1));\n' ...
                      'valid = (count == 64);\n' ...
                      'frame = buffer;\n' ...
                      'if valid\n' ...
                      '    count = 0;\n' ...
                      'end\nend']);
    chart(acquisitionSystem, 'Nonoverlapping_frame_buffer', script, [100 65 305 125]);
    wire(acquisitionSystem, 'In_Raw_XYZ/1', 'Nonoverlapping_frame_buffer/1');
    port(acquisitionSystem, 'Out', 'Frame', 1, [390 60 420 80]);
    port(acquisitionSystem, 'Out', 'Valid', 2, [390 115 420 135]);
    wire(acquisitionSystem, 'Nonoverlapping_frame_buffer/1', 'Out_Frame/1');
    wire(acquisitionSystem, 'Nonoverlapping_frame_buffer/2', 'Out_Valid/1');
    note(acquisitionSystem, '1 kHz sample rate; first completed frame at 63 ms; update period 64 ms. X-only deployed contract.', [20 185 580 235]);

end

function build_integer_inference(modelName, model)
    % 프레임 완료 시 FFT·NPU를 실행하는 하위 블록을 만든다.
    inferenceSystem = subsystem(modelName, '05_FFT64_INT8_NPU', [965 125 1160 275]);
    % [주6] Enable 포트로 완성된 프레임에서만 NPU를 실행합니다.
    % 정수 FFT/64→4개 대역 특징→4개 ReLU 은닉값→2개 logit 순서입니다.
    % logit은 확률이 아닌 정수 점수이며 동점이면 정상 클래스를 선택합니다.
    % sprintf 문자열은 블록 안에 들어갈 별도 MATLAB 코드를 생성합니다.
    add_block('simulink/Ports & Subsystems/Enable', [inferenceSystem '/Frame_valid'], ...
              'Position', [35 20 55 40]);
    port(inferenceSystem, 'In', 'Frame', 1, [20 105 50 125]);
    chart(inferenceSystem, 'Fixed_point_FFT64', sprintf('function v=fcn(u)\nv=fourier_fft_sl(u);\nend'), [95 90 245 140]);
    chart(inferenceSystem, 'Four_band_L1_features', sprintf('function f=fcn(u)\nf=fourier_features_sl(u);\nend'), [295 90 465 140]);
    chart(inferenceSystem, 'INT8_4x4_ReLU', ...
          npu_layer_script(model.w1, model.b1, model.shift1, 0, 127, 'f', 'h'), [515 90 670 140]);
    chart(inferenceSystem, 'INT8_4x2_logits', ...
          npu_layer_script(model.w2, model.b2, model.shift2, -128, 127, 'h', 'o'), [720 90 875 140]);
    chart(inferenceSystem, 'Argmax_tie_to_normal', sprintf('function c=fcn(o)\nc=double(o(2)>o(1));\nend'), [925 90 1090 140]);
    chain = {'In_Frame', 'Fixed_point_FFT64', 'Four_band_L1_features', 'INT8_4x4_ReLU', 'INT8_4x2_logits', 'Argmax_tie_to_normal'};
    for portIndex = 1:numel(chain) - 1
        wire(inferenceSystem, [chain{portIndex} '/1'], [chain{portIndex + 1} '/1']);
    end
    outputs = {'Features', 'Hidden', 'Logits', 'Class'};
    for portIndex = 1:4
        port(inferenceSystem, 'Out', outputs{portIndex}, portIndex, [410 + 175 * portIndex 235 440 + 175 * portIndex 255]);
        wire(inferenceSystem, [chain{portIndex + 2} '/1'], ['Out_' outputs{portIndex} '/1']);
    end
    note(inferenceSystem, 'Enabled only at complete frames. Rectangular window, FFT/64, bins 1..6 / 7..12 / 13..20 / 21..31; integer floor + saturation.', [45 320 1130 365]);

end

function build_policy_observer(modelName, parameters)
    % 판정 이력과 watchdog의 상태 관찰 블록을 만든다.
    policySystem = subsystem(modelName, '06_Safety_policy_observer', [970 380 1160 515]);
    % [주7] 경고·25% 제한·정지 래치·watchdog를 관찰하되 그 출력은 외력에
    % 연결하지 않습니다. 따라서 안전 정책에 따른 모터 감속을 계산하는 폐루프는 아닙니다.
    inputs = {'Class', 'Valid', 'Heartbeat'};
    for portIndex = 1:3
        port(policySystem, 'In', inputs{portIndex}, portIndex, [20 35 + 60 * portIndex 50 55 + 60 * portIndex]);
    end
    script = sprintf(['function y=fcn(cls,valid,hb)\n' ...
                      'persistent state\n' ...
                      'if isempty(state)\n' ...
                      '    state = zeros(5,1);\n' ...
                      'end\n' ...
                      '[state,y]=vib3d_supervisor_step(state,cls,valid,hb,true,false,0.5,%d);\nend'], round(0.5 * parameters.fs));
    chart(policySystem, 'Warning_derate_latch_watchdog', script, [130 105 365 185]);
    for portIndex = 1:3
        wire(policySystem, ['In_' inputs{portIndex} '/1'], sprintf('Warning_derate_latch_watchdog/%d', portIndex));
    end
    port(policySystem, 'Out', 'Policy', 1, [440 135 470 155]);
    wire(policySystem, 'Warning_derate_latch_watchdog/1', 'Out_Policy/1');
    note(policySystem, 'Sampled observer: 1/2/3 abnormal frames -> warning / 25% cap / latch. 500 ms watchdog. Output does not drive the prescribed mechanical excitation.', [25 270 650 330]);

end

function build_research_logs(modelName, parameters)
    % 상태·가속도·추론·정책 관측값을 기록한다.
    logging = subsystem(modelName, '07_Research_logging', [1230 135 1415 505]);
    % [주8] Timeseries로 모든 샘플을 보관해 MATLAB 기준 계산과 같은 시각을 비교합니다.
    % 클래스가 유지되는 구간과 새 판정 valid를 함께 보아야 프레임 수를 정확히 셉니다.
    signals = {'state', 'accel', 'raw', 'valid', 'features', 'hidden', 'logits', 'class', 'safety'};
    origins = {'02_Housing_6DOF/1', '02_Housing_6DOF/2', '03_XYZ_Accelerometer/1', ...
               '04_X_axis_64_sample_frames/2', '05_FFT64_INT8_NPU/1', '05_FFT64_INT8_NPU/2', ...
               '05_FFT64_INT8_NPU/3', '05_FFT64_INT8_NPU/4', '06_Safety_policy_observer/1'};
    for portIndex = 1:numel(signals)
        port(logging, 'In', signals{portIndex}, portIndex, [25 25 + 55 * portIndex 55 45 + 55 * portIndex]);
        add_block('simulink/Sinks/To Workspace', [logging '/Log_' signals{portIndex}], ...
                  'VariableName', ['sl_' signals{portIndex}], 'SaveFormat', 'Timeseries', ...
                  'MaxDataPoints', 'inf', 'Decimation', '1', 'SampleTime', num2str(parameters.dt, 17), ...
                  'Position', [145 20 + 55 * portIndex 315 50 + 55 * portIndex]);
        wire(logging, ['In_' signals{portIndex} '/1'], ['Log_' signals{portIndex} '/1']);
        wire(modelName, origins{portIndex}, sprintf('07_Research_logging/%d', portIndex));
    end
end

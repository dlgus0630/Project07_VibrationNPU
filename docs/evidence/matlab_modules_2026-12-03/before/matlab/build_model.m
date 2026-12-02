function build_model(outputFolder)
    % BUILD_MODEL FFT·NPU 처리 순서대로 Simulink 블록을 만들고 저장한다.
    % 입력 outputFolder : .slx 저장 폴더. 학습 계수는 기존 VIB_MODEL에서 읽는다.

    %% 1. 모델과 입력 블록 준비
    model = evalin('base', 'VIB_MODEL');
    modelName = 'fourier_npu_algorithm';
    if bdIsLoaded(modelName)
        close_system(modelName, 0);
    end
    new_system(modelName);
    set_param(modelName, 'Solver', 'FixedStepDiscrete', 'FixedStep', '1', 'StopTime', '0');
    add_block('simulink/Sources/Constant', [modelName '/Samples'], 'Value', 'VIB_INPUT', 'Position', [20 50 90 90]);
    %% 2. FFT → 특징 → 은닉층 → 출력층 연결
    names = {'FFT64', 'Band_features', 'Hidden_ReLU', 'Output_requantize'};
    scripts = { ...
               sprintf('function v=fcn(u)\nv=fourier_fft_sl(u);\nend'), ...
               sprintf('function f=fcn(u)\nf=fourier_features_sl(u);\nend'), ...
               npu_layer_script(model.w1, model.b1, model.shift1, 0, 127, 'u', 'h'), ...
               npu_layer_script(model.w2, model.b2, model.shift2, -128, 127, 'u', 'o')};
    previous = 'Samples';
    for blockIndex = 1:4
        add_matlab_function(modelName, names{blockIndex}, scripts{blockIndex}, [130 * blockIndex 45 130 * blockIndex + 100 95]);
        add_line(modelName, [previous '/1'], [names{blockIndex} '/1']);
        previous = names{blockIndex};
    end
    %% 3. 출력 로그와 모델 저장
    add_block('simulink/Sinks/To Workspace', [modelName '/Logits'], ...
              'VariableName', 'sl_logits', 'SaveFormat', 'Array', 'Position', [680 50 770 90]);
    add_line(modelName, [previous '/1'], 'Logits/1');
    save_system(modelName, fullfile(outputFolder, [modelName '.slx']));
end

function add_matlab_function(model, name, script, position)
    path = [model '/' name];
    add_block('simulink/User-Defined Functions/MATLAB Function', path, 'Position', position);
    chart = find(sfroot, '-isa', 'Stateflow.EMChart', 'Path', path);
    assert(isscalar(chart), 'Could not configure MATLAB Function block: %s', path);
    chart.Script = script;
end

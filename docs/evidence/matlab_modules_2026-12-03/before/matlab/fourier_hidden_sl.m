function hiddenValues = fourier_hidden_sl(bandFeatures)
    % FOURIER_HIDDEN_SL Simulink 은닉층 블록을 공통 추론 함수에 연결한다.
    % 입력 bandFeatures : 4x1 특징. 출력 hiddenValues : 4x1 은닉값.
    % RUN_MATLAB_CHECKS가 base workspace에 VIB_MODEL을 준비한다.

    model = evalin('base', 'VIB_MODEL');
    hiddenValues = npu_hidden_layer(bandFeatures, model);
end

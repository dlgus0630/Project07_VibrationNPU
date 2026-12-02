function outputLogits = fourier_logits_sl(hiddenValues)
    % FOURIER_LOGITS_SL Simulink 출력층 블록을 공통 추론 함수에 연결한다.
    % 입력 hiddenValues : 4x1 은닉값. 출력 outputLogits : 정상/이상 점수 2개.
    % 출력층은 -128..127의 signed 정수 점수를 보존한다.

    model = evalin('base', 'VIB_MODEL');
    outputLogits = npu_output_layer(hiddenValues, model);
end

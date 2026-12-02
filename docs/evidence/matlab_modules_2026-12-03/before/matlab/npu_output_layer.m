function outputLogits = npu_output_layer(hiddenValues, model)
    % NPU_OUTPUT_LAYER 은닉값 4개로 정상·주입 이상 점수 2개를 계산한다.
    % 입력  hiddenValues : 4개 은닉값, model : w2(2x4), b2(2개), shift2.
    % 출력  outputLogits : 2x1 signed INT8 범위의 정수 비교 점수.

    %% 1. 학습 계수와 입력 준비
    hiddenVector = hiddenValues(:);
    weights = double(model.w2);
    biases = double(model.b2(:));

    %% 2. 두 클래스의 가중합 계산
    weightedSum = weights * hiddenVector + biases;

    %% 3. 정수 축소와 signed INT8 포화
    outputScale = 2^model.shift2;
    scaledSum = floor(weightedSum / outputScale);
    outputLogits = max(-128, min(127, scaledSum));
end

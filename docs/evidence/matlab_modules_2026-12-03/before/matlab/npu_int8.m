function [hiddenValues, outputLogits, classId] = npu_int8(bandFeatures, model)
    % NPU_INT8 학습된 4 -> 4 ReLU -> 2 정수 신경망으로 추론한다.
    % 입력  bandFeatures : 0..127의 대역 특징 4개.
    %       model        : w1/b1/w2/b2/shift1/shift2를 가진 모델 구조체.
    % 출력  hiddenValues : 4x1 은닉값 0..127.
    %       outputLogits : 2x1 클래스 점수 -128..127, 순서 정상/주입 이상.
    %       classId      : 정상 0 또는 주입 이상 1. 동점은 0.

    %% 1. 은닉층: 가중합 -> 정수 축소 -> ReLU·포화
    hiddenValues = npu_hidden_layer(bandFeatures, model);

    %% 2. 출력층: 가중합 -> 정수 축소 -> signed INT8 포화
    outputLogits = npu_output_layer(hiddenValues, model);

    %% 3. 두 클래스의 정수 점수 비교
    normalScore = outputLogits(1);
    abnormalScore = outputLogits(2);
    classId = double(abnormalScore > normalScore);
end

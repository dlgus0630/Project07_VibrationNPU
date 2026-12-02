function hiddenValues = npu_hidden_layer(bandFeatures, model)
    % NPU_HIDDEN_LAYER 대역 특징 4개를 은닉 뉴런 4개의 정수값으로 변환한다.
    % 입력  bandFeatures : 4개 특징, model : w1(4x4), b1(4개), shift1.
    % 출력  hiddenValues : 4x1, 정수 범위 0..127.

    %% 1. 입력과 학습 계수 준비
    featureVector = double(bandFeatures(:));
    weights = double(model.w1);
    biases = double(model.b1(:));

    %% 2. 뉴런별 가중합 계산
    weightedSum = weights * featureVector + biases;

    %% 3. 산술 우시프트와 같은 방향으로 정수 축소
    outputScale = 2^model.shift1;
    scaledSum = floor(weightedSum / outputScale);

    %% 4. ReLU와 최대값 포화
    hiddenValues = max(0, min(127, scaledSum));
end

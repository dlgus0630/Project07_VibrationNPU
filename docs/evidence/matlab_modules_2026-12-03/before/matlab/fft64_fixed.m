function [fftReal, fftImag, bandFeatures] = fft64_fixed(inputSamples)
    % FFT64_FIXED 64개 원시 샘플의 고정소수점 FFT와 대역 특징을 계산한다.
    % 입력  inputSamples : signed INT16 범위의 정수 64개 [counts].
    % 출력  fftReal/fftImag : 64x1 정수 FFT 성분, 전체 스케일 FFT(x)/64.
    %       bandFeatures   : 4x1 정수 대역 특징, 각 값 0..127.
    % 산술  각 butterfly에서 floor와 INT16 포화를 적용한다.

    %% 1. 입력을 비트 반전 순서로 배치
    sampleCount = 64;
    assert(numel(inputSamples) == sampleCount);
    inputSamples = double(inputSamples(:));
    [fftReal, fftImag] = load_bit_reversed_samples(inputSamples);

    %% 2. Q1.15 회전 계수 준비
    [twiddleReal, twiddleImag] = create_twiddle_table();

    %% 3. 6단계 radix-2 butterfly 계산
    stageCount = 6;
    for stageIndex = 1:stageCount
        groupSize = 2^stageIndex;
        halfGroupSize = groupSize / 2;

        for groupStart = 0:groupSize:sampleCount - 1
            for pairOffset = 0:halfGroupSize - 1
                upperIndex = groupStart + pairOffset + 1;
                lowerIndex = upperIndex + halfGroupSize;
                twiddleIndex = pairOffset * sampleCount / groupSize + 1;

                [upperReal, upperImag, lowerReal, lowerImag] = ...
                    calculate_butterfly( ...
                                        fftReal(upperIndex), fftImag(upperIndex), ...
                                        fftReal(lowerIndex), fftImag(lowerIndex), ...
                                        twiddleReal(twiddleIndex), twiddleImag(twiddleIndex));

                fftReal(upperIndex) = upperReal;
                fftImag(upperIndex) = upperImag;
                fftReal(lowerIndex) = lowerReal;
                fftImag(lowerIndex) = lowerImag;
            end
        end
    end

    %% 4. 주파수 대역 4개를 NPU 입력으로 변환
    bandFeatures = band_features_fixed(fftReal, fftImag);
end

function [fftReal, fftImag] = load_bit_reversed_samples(inputSamples)
    % 0..63의 주소를 6비트 반전한다. 예: 000001(1) -> 100000(32).
    sampleCount = 64;
    addressBits = 6;
    fftReal = zeros(sampleCount, 1);
    fftImag = zeros(sampleCount, 1);

    for sampleIndex = 0:sampleCount - 1
        remainingAddress = sampleIndex;
        reversedAddress = 0;

        for bitIndex = 1:addressBits
            nextBit = mod(remainingAddress, 2);
            reversedAddress = 2 * reversedAddress + nextBit;
            remainingAddress = floor(remainingAddress / 2);
        end

        fftReal(sampleIndex + 1) = inputSamples(reversedAddress + 1);
    end
end

function [twiddleReal, twiddleImag] = create_twiddle_table()
    % exp(-j*2*pi*k/64)를 Q1.15로 표현하고 INT16 범위로 제한한다.
    sampleCount = 64;
    fractionalScale = 32768;
    frequencyBins = 0:31;
    phaseAngles = -2 * pi * frequencyBins / sampleCount;

    realCodes = round(fractionalScale * cos(phaseAngles));
    imagCodes = round(fractionalScale * sin(phaseAngles));
    twiddleReal = max(-32768, min(32767, realCodes));
    twiddleImag = max(-32768, min(32767, imagCodes));
end

function [upperReal, upperImag, lowerReal, lowerImag] = ...
        calculate_butterfly(inputUpperReal, inputUpperImag, ...
                            inputLowerReal, inputLowerImag, ...
                            twiddleReal, twiddleImag)
    % B*W를 계산한 뒤 A+B*W와 A-B*W를 각각 /2·포화한다.
    % 입력 A는 네 출력을 모두 계산할 때까지 원래 값을 사용한다.
    fractionalScale = 32768;
    realProduct = inputLowerReal * twiddleReal - inputLowerImag * twiddleImag;
    imagProduct = inputLowerReal * twiddleImag + inputLowerImag * twiddleReal;
    rotatedReal = floor(realProduct / fractionalScale);
    rotatedImag = floor(imagProduct / fractionalScale);

    upperReal = scale_butterfly_output(inputUpperReal + rotatedReal);
    upperImag = scale_butterfly_output(inputUpperImag + rotatedImag);
    lowerReal = scale_butterfly_output(inputUpperReal - rotatedReal);
    lowerImag = scale_butterfly_output(inputUpperImag - rotatedImag);
end

function value = scale_butterfly_output(unscaledValue)
    % 한 단계의 /2와 signed INT16 포화. 음수도 아래 정수로 내린다.
    scaledValue = floor(unscaledValue / 2);
    value = max(-32768, min(32767, scaledValue));
end

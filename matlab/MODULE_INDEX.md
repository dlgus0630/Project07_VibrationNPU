# MATLAB 전체 파일의 역할과 하위 함수

공개 함수는 파일 이름과 같고, 파일 내부 전용 작업은 이름을 붙인 하위 함수로 둔다.
계산 함수는 입력과 결과를 주고받으며, 실행기는 호출 순서를 보여 준다.

| 파일 | 책임 | 하위 함수 수 |
|---|---|---:|
| [EXPORT_README_FIGURES.m](../EXPORT_README_FIGURES.m) | 검증된 결과와 블록 화면 내보내기 | 5 |
| [RUN_MATLAB_CHECKS.m](../RUN_MATLAB_CHECKS.m) | 저장된 Golden·Simulink 정수 결과 검사 | 2 |
| [RUN_MEASURED_STUDY.m](../RUN_MEASURED_STUDY.m) | 실측 전체 분석의 실행 순서 | 1 |
| [RUN_RESEARCH_STUDY.m](../RUN_RESEARCH_STUDY.m) | 조건별 3D 계산의 실행 순서 | 8 |
| [RUN_VIBRATION_FRAME.m](../RUN_VIBRATION_FRAME.m) | 실측 프레임 하나 선택·추론 | 0 |
| [matlab/IDENTIFY_MOTOR.m](IDENTIFY_MOTOR.m) | 지연 후보 적합·오차·물리 계수·그림 | 4 |
| [matlab/band_features_fixed.m](band_features_fixed.m) | FFT 성분에서 NPU용 특징 4개를 추출한다. | 0 |
| [matlab/build_model.m](build_model.m) | FFT·NPU 처리 순서대로 Simulink 블록을 만들고 저장한다. | 1 |
| [matlab/fft64_fixed.m](fft64_fixed.m) | 64개 원시 샘플의 고정소수점 FFT와 대역 특징을 계산한다. | 4 |
| [matlab/fourier_features_sl.m](fourier_features_sl.m) | Simulink FFT 버스를 대역 특징 계산에 연결한다. | 0 |
| [matlab/fourier_fft_sl.m](fourier_fft_sl.m) | Simulink FFT 블록의 입출력 형태를 맞춘다. | 0 |
| [matlab/fourier_hidden_sl.m](fourier_hidden_sl.m) | Simulink 은닉층 블록을 공통 추론 함수에 연결한다. | 0 |
| [matlab/fourier_logits_sl.m](fourier_logits_sl.m) | Simulink 출력층 블록을 공통 추론 함수에 연결한다. | 0 |
| [matlab/infer_vibration_frame.m](infer_vibration_frame.m) | 한 프레임의 FFT·특징·신경망 결과를 계산한다. | 0 |
| [matlab/infer_vibration_frames.m](infer_vibration_frames.m) | 각 행의 원본 64개를 독립적으로 추론한다. | 0 |
| [matlab/measured/analyze_measured_motor.m](measured/analyze_measured_motor.m) | 모터 통계 표·그림·보고서 저장 | 2 |
| [matlab/measured/analyze_measured_vibration.m](measured/analyze_measured_vibration.m) | 실험별 추론·통계·표 구성 | 5 |
| [matlab/measured/analyze_recorded_frames.m](measured/analyze_recorded_frames.m) | 원본 프레임의 진동·PSD·타이밍 통계 | 0 |
| [matlab/measured/build_measured_models.m](measured/build_measured_models.m) | 입력·FFT·NPU·품질·판정 하위 블록 연결 | 17 |
| [matlab/measured/compare_measured_reference.m](measured/compare_measured_reference.m) | 구현 언어로 계산한 참조 결과와 교차 확인한다. 먼저 같은 데이터/가중치인지 검사한다. | 0 |
| [matlab/measured/load_measured_motor.m](measured/load_measured_motor.m) | 모터 기록 형식·상태·단위 확인 | 3 |
| [matlab/measured/load_measured_vibration.m](measured/load_measured_vibration.m) | 수집 목록·원본·프레임·신경망 계수 읽기 | 6 |
| [matlab/measured/measured_frame_quality.m](measured/measured_frame_quality.m) | 한 프레임의 DC·RMS·샘플 간격 품질 | 0 |
| [matlab/measured/measured_sha256.m](measured/measured_sha256.m) | 원본 파일이 바뀌었는지 비교할 수 있도록 내용의 지문을 만듭니다. | 0 |
| [matlab/measured/measured_study_inputs.m](measured/measured_study_inputs.m) | 파일 바이트의 지문이다. 동일 파일임을 추적하며 측정 정확도를 보증하지는 않는다. | 0 |
| [matlab/measured/measured_study_outputs.m](measured/measured_study_outputs.m) | 실행에서 생성한 파일만 명시한다. 폴더 전체를 검색하면 과거 잔여 그림도 섞일 수 있다. | 0 |
| [matlab/measured/motor_record_metrics.m](measured/motor_record_metrics.m) | 추종 오차·듀티·상태 수치 계산 | 0 |
| [matlab/measured/plot_measured_vibration.m](measured/plot_measured_vibration.m) | 파형·PSD·품질·혼동행렬 표시 | 6 |
| [matlab/measured/run_measured_simulink.m](measured/run_measured_simulink.m) | 캐시 설정·실험별 재생 비교·다이어그램 저장 | 8 |
| [matlab/measured/verify_measured_inputs.m](measured/verify_measured_inputs.m) | 계산 소스가 실행 도중 수정되면 어느 버전으로 계산했는지 모호해지므로 중단한다. | 0 |
| [matlab/measured/write_measured_json.m](measured/write_measured_json.m) | 읽을 수 있는 상태 파일을 남긴다. onCleanup은 오류가 나도 파일을 닫아 준다. | 0 |
| [matlab/npu_hidden_layer.m](npu_hidden_layer.m) | 대역 특징 4개를 은닉 뉴런 4개의 정수값으로 변환한다. | 0 |
| [matlab/npu_int8.m](npu_int8.m) | 학습된 4 -> 4 ReLU -> 2 정수 신경망으로 추론한다. | 0 |
| [matlab/npu_layer_script.m](npu_layer_script.m) | 고정 학습 계수를 갖는 Simulink MATLAB Function 코드를 만든다. | 0 |
| [matlab/npu_output_layer.m](npu_output_layer.m) | 은닉값 4개로 정상·주입 이상 점수 2개를 계산한다. | 0 |
| [matlab/research/animate_vibration_3d.m](research/animate_vibration_3d.m) | 궤적 확인·장면 구성·프레임 갱신·영상 저장 | 19 |
| [matlab/research/build_research_model.m](research/build_research_model.m) | 외력·역학·센서·프레임·추론·정책 블록 연결 | 12 |
| [matlab/research/vib3d_analyze.m](research/vib3d_analyze.m) | 축 통계·주파수 응답·모드 표·해석 그림 | 10 |
| [matlab/research/vib3d_classify.m](research/vib3d_classify.m) | 완성 프레임 추론·판정 유지·정책 관측 | 2 |
| [matlab/research/vib3d_excitation.m](research/vib3d_excitation.m) | 회전 속도·위상·조건별 힘과 토크 | 0 |
| [matlab/research/vib3d_frequency_response.m](research/vib3d_frequency_response.m) | 단위 힘에서 센서 가속도까지 모델 FRF | 0 |
| [matlab/research/vib3d_parameters.m](research/vib3d_parameters.m) | 단위가 명시된 물리·센서·분석 설정 | 0 |
| [matlab/research/vib3d_pipeline_self_test.m](research/vib3d_pipeline_self_test.m) | TC1~TC3 Golden·정책 경계 검사 | 0 |
| [matlab/research/vib3d_plant_matrices.m](research/vib3d_plant_matrices.m) | 지지점 행렬 조립·이산화·모드 계산 | 3 |
| [matlab/research/vib3d_self_test.m](research/vib3d_self_test.m) | TC1~TC8 물리·스펙트럼·재현성 검사 | 1 |
| [matlab/research/vib3d_simulate.m](research/vib3d_simulate.m) | 상태 갱신·센서 응답·정수화·에너지 | 0 |
| [matlab/research/vib3d_spectral.m](research/vib3d_spectral.m) | 창·구간별 FFT·단측 PSD·Welch 평균 | 0 |
| [matlab/research/vib3d_supervisor_step.m](research/vib3d_supervisor_step.m) | 명명된 상태 위치로 경고·제한·래치·watchdog 갱신 | 0 |
| [matlab/source_digest.m](source_digest.m) | 소스 경로와 바이트의 SHA-256 | 0 |
| [tests/matlab/verify_matlab_modules.m](../tests/matlab/verify_matlab_modules.m) | TC1~TC7 모듈·경계·생성 코드 전후 비교 | 8 |
| [tests/matlab/verify_readable_math.m](../tests/matlab/verify_readable_math.m) | FFT·NPU 중간값과 통계 전후 비교 | 1 |
| [docs/demo/plot_disturbance_overlay.m](../docs/demo/plot_disturbance_overlay.m) | 원본 외란 기록과 저장된 식별 모델 표시 | 0 |

VHDL에서 파일별 모듈과 이름 붙인 프로세스로 역할을 구분했던 것처럼, 여기서는 함수와 `%%` 처리 단계로 구분한다.
일반 MATLAB 함수 호출은 작성한 순서대로 실행된다. 그래프·파일 저장·Simulink 생성은 각 담당 함수에 둔다.

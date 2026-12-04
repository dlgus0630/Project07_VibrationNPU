# Vivado VHDL 블록 디자인 배치 검증

2026-12-04 Vivado 2024.2에서 `TARGET_LANGUAGE=VHDL`로 생성된 Zybo Z7-20 프로젝트를 복사해 열었습니다. `accelerator`와 `motor`를 `vibration_and_motor` 계층에 넣고 상위 캔버스 배치와 라우팅을 갱신했습니다. SVG는 Vivado에서 직접 내보냈으며 PNG는 상위 SVG를 2,400 × 898 픽셀로 렌더링했습니다.

| 자료 | 내용 |
|---|---|
| [상위 BD SVG](../../images/vivado_vhdl_bd_top.svg) | PS·SmartConnect·BRAM Controller·듀얼 포트 BRAM과 진동·모터 계층 |
| [계층 내부 SVG](../../images/vivado_vhdl_bd_internal.svg) | 가속기와 모터 제어 핀, 분류·게인·telemetry 신호의 실제 배선 |
| [원본 BD](../ila_pwm_2026-12-03/baseline_system.bd) · [계층화 BD](system_grouped.bd) | 비교한 두 Vivado BD |
| [검증 결과](validation.json) | 9개 모듈의 설정, 신호 포트 13개, 외부 인터페이스 2개, 기능 net 47개, 인터페이스 net 7개 및 AXI 주소 맵 일치 |

Vivado의 `validate_bd_design`을 통과했습니다. 계층 경계에서 이어지는 net을 다시 연결해 최하위 포트 단위로 비교했습니다. 최상위에서 표시하는 신호 net은 47개에서 20개로 줄었습니다. 기존 XSim·계측 근거는 [화면·그래프·검증 자료의 출처](../../SCREENSHOT_PROVENANCE.md)에 있습니다.

복사한 VHDL 프로젝트에서 `system.bd`를 연 뒤 Vivado Tcl Console에서 실행합니다.

```tcl
group_bd_cells vibration_and_motor [get_bd_cells {accelerator motor}]
validate_bd_design
regenerate_bd_layout
regenerate_bd_layout -routing
write_bd_layout -format svg -orientation portrait grouped_top.svg
write_bd_layout -format svg -orientation portrait \
    -hierarchy [get_bd_cells vibration_and_motor] grouped_inside.svg
```

[AMD Vivado 배치·라우팅 문서](https://docs.amd.com/r/en-US/ug994-vivado-ip-subsystems/Re-Arranging-the-Design-Canvas) · [Vivado 레이아웃 내보내기](https://docs.amd.com/r/2025.1-English/ug835-vivado-tcl-commands/write_bd_layout)

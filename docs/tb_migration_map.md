# 시험 코드 이전 대응표

VHDL 단독 TB와 기존 SystemVerilog TB(`fourier/tb_vhdl/`)의 검사 항목을 새 SystemVerilog TB의 어디로 옮겼는지 적습니다. 대응되지 않은 항목이 하나라도 남으면 그 TB의 이전은 끝나지 않은 것입니다.

| 원래 TB | 새 위치 | 상태 |
|---|---|---|
| `fourier/tb_vhdl/tb_reset_sync_vhdl.vhd` | `ip/reset_sync/tb/tb_reset_sync.sv` | 완료, 미대응 0 |
| `fourier/tb_vhdl/tb_mac_pe_vhdl.vhd` | `fourier/tb/unit/tb_mac.sv` | 다음 모듈(mac_pe)에서 |
| `fourier/tb_vhdl/tb_mac.sv` | `fourier/tb/unit/tb_mac.sv` | 다음 모듈(mac_pe)에서 |
| `fourier/tb_vhdl/tb_fft_npu_native_vhdl.vhd` | `tb_fft_npu_vhdl.sv`를 옮긴 TB에 빠진 검사만 합침 | 시작 전 |
| `fourier/tb_vhdl/tb_pwm_scope_vhdl.vhd` | 새로 작성 (PWM HIGH 클럭 수 SVA) | 시작 전 |

## tb_reset_sync_vhdl.vhd → ip/reset_sync/tb/tb_reset_sync.sv

| 원래 검사 (실패 문구) | 내용 | 새 위치 |
|---|---|---|
| TC1 power-on reset missing | 시작 1 ps 뒤 `sync_reset` = 1 | TC1 (같은 문구) |
| TC1 asynchronous assertion | 인가 1 ps 뒤 1 | TC1, SVA A1 |
| TC2 released on first clock | 해제 뒤 첫 상승 에지에서 아직 1 | TC2, SVA A2 |
| TC2 not released on second clock | 두 번째 상승 에지에서 0 | TC2, SVA A2 |
| TC3 reassertion was not asynchronous | 해제된 뒤 재인가 즉시 1 | TC3 |
| TC3 first release clock | 재인가 해제 뒤 첫 에지에서 1 | TC3, SVA A2 |
| TC3 release did not restart | 해제 도중 1 ps 펄스 뒤 해제가 처음부터 다시 시작 | TC3, SVA A2 |
| TC3 restarted release incomplete | 다시 시작한 해제가 두 번째 에지에서 끝남 | TC3, SVA A2 |
| (추가) | 여러 클럭에 걸친 인가 뒤 해제 | TC4 |
| (추가) | 인가 없는 전원 투입 해제 (두 번째 에지 15 ns) | 동등성 TB 1단계 (기대값 확인) |
| (추가) | Verilog 참조·VHDL과 1 ns마다 비교 | `fourier/tb/equivalence/tb_reset_sync_equivalence.sv` |

검사 시각은 원래 TB와 같습니다(클럭 10 ns, 첫 상승 에지 5 ns, 확인은 에지 1 ps 뒤). 미대응 항목 : 없음.

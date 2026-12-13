# v2 ASIC 흐름 (0-2)

상태 : 설치 완료 (2026-12-13). ORFS 기본 예제 `sky130hd/gcd`가 GDS까지 끝났고, 지표가 ORFS 공식 기준값 안에 들었다.

## 1. 선택

| 항목 | 선택 | 까닭 |
|---|---|---|
| 흐름 | OpenROAD-flow-scripts(ORFS) + SKY130 HD | 0-2 계획의 추천 흐름. 막히면 OpenLane 2로 바꾼다 |
| 설치 방식 | 사전 빌드 OpenROAD를 사용자 폴더에 풀기, sudo·Docker 없음 | 이 PC에는 Docker가 없다. 시스템 패키지를 바꾸지 않는다 |
| SV 앞단 | OSS CAD Suite의 Yosys + slang | ORFS 문서가 Yosys 0.58 이상과 `slang_version` 확인을 요구한다. 0-1 결정 C와 같다 |
| GDS·DRC·LVS | KLayout 앱 0.30.7 | 고른 ORFS 커밋은 GDS 병합에 KLayout 앱(`KLAYOUT_CMD`)을 쓴다. 최신 ORFS 문서의 "Python 모듈" 안내는 그 뒤 바뀐 것이다 |
| ORFS 커밋 | `16b0cb56055c630ea08b8a93913f0b5410398352` (2026-05-13) | 사전 빌드 OpenROAD(2026-05-12 커밋)와 맞춘다. 아래 2절 |

## 2. 설치한 것

경로의 `<도구 폴더>`는 저장소 밖 사용자 도구 폴더다. 실제 위치는 그 폴더의 설치 기록에 있다.

### OpenROAD

| 항목 | 값 |
|---|---|
| 배포처 | Precision Innovations의 OpenROAD VaultLink (ORFS 문서의 사전 빌드 안내) |
| 버전 | `26Q2-1164-g08f67ee5ec` (배포처의 최신, 2026-05-14 게시) |
| 파일 | `openroad_26Q2-1164-g08f67ee5ec_amd64-ubuntu-24.04.deb` (63,800,256 B) |
| MD5 | 배포처 목록의 값 `+1hKUJeH+uFmJ24UjnUk3g==`(base64)과 일치 |
| SHA-256 | `f3f1eeaa18f327503f72cc45dcef5b1514ec2e89726ec53b4553bf4f951168a3` (받은 파일에서 계산) |
| 푼 위치 | `<도구 폴더>/openroad-26Q2-1164/root` (`dpkg-deb -x`, 설치 스크립트는 실행하지 않음) |

패키지가 요구하는 시스템 라이브러리 가운데 Qt5(Core, Gui, Widgets, Charts, DBus)와 tclreadline이 이 PC에 없다. Ubuntu 24.04 저장소에서 `apt-get download`로 받아 `<도구 폴더>/openroad-26Q2-1164/deps`에 풀었다. 나머지(libtcl8.6, libyaml-cpp0.8, libpython3.12 등)는 시스템에 있다.

| 파일 | SHA-256 |
|---|---|
| `libqt5core5t64_5.15.13+dfsg-1ubuntu1_amd64.deb` | `8fb5c6a51ae436fefc41e0c9ad7a363ba8ab6b35db727eff5a469de2ee9f52bc` |
| `libqt5gui5t64_5.15.13+dfsg-1ubuntu1_amd64.deb` | `e2c8a969c3566bdad2b692c611ec0e6bbeaeed88db55e71bbd4f61a414b89252` |
| `libqt5widgets5t64_5.15.13+dfsg-1ubuntu1_amd64.deb` | `bdcb4395194d5062fcbda9ba70ae6d4deef75671d70140543d58ef34728dff53` |
| `libqt5charts5_5.15.13-1_amd64.deb` | `ecbe66ccf9ad309f0874c12c0cb15a888b4de61933ea175543753a03b5209fd5` |
| `libqt5dbus5t64_5.15.13+dfsg-1ubuntu1_amd64.deb` | `c40a1469d41339bb8888f35d7dc6327d4bdd634b69974eaaaabe1b03f8924344` |
| `tcl-tclreadline_2.3.8-2build2_amd64.deb` | `7f61dca1a7f55c445babfd2c718ff5359de8a61288125089c1c8a9e788c11f00` |

실행 파일의 RUNPATH는 `/opt/or-tools/lib`로 고정돼 있다. 그래서 `<도구 폴더>/openroad-26Q2-1164/bin/openroad`와 `bin/sta` 감싸개 스크립트가 `LD_LIBRARY_PATH`에 푼 위치의 `opt/or-tools/lib`와 `deps/usr/lib/x86_64-linux-gnu`를 넣고 실행한다. GUI 없이 쓰도록 `QT_QPA_PLATFORM=offscreen`을 기본으로 둔다.

실행 확인 (2026-12-13) :

| 명령 | 출력 |
|---|---|
| `openroad -version` | `26Q2-1164-g08f67ee5ec` |
| `openroad -no_init -no_splash -exit t.tcl` (`puts "tcl ok [info patchlevel]"`) | `tcl ok 8.6.14` |
| `sta -version` | `3.1.0` |

### ORFS

- `git clone --depth 1` 뒤 `git fetch --shallow-since=2026-04-20`로 이력을 받아, `tools/OpenROAD` 서브모듈 고정점을 커밋마다 비교했다. 서브모듈은 받지 않는다(OpenROAD·Yosys를 빌드하지 않음).
- 최신 master(`26f18dd`, 2026-12-12)는 OpenROAD `93e80ff`를 고정한다. 사전 빌드판 `08f67ee5ec`(2026-05-12)보다 7개월 뒤라 그대로 쓰지 않는다.
- `08f67ee5ec`를 조상으로 갖는 첫 고정점은 OpenROAD `3958383`(41커밋 뒤)이고, 그것을 고정한 ORFS 커밋이 `16b0cb5`다. 바로 앞 고정점 `570a36c`는 `08f67ee5ec`와 갈라진 가지에 있다.
- 크기 약 1.6 GB (`<도구 폴더>/OpenROAD-flow-scripts`).

### KLayout

| 항목 | 값 |
|---|---|
| 파일 | `klayout_0.30.7-1_amd64.deb` (Ubuntu-24, 65,627,854 B). 고른 ORFS 커밋의 설치 스크립트가 요구하는 버전 |
| MD5 | `145adaa044101bb41179aa63ec6d7f86` (klayout.de 목록과 일치) |
| SHA-256 | `5d4f9dc7d8a56f074e58c4c7247979a3674e9a8a5703b1be8c26c32179c5f10e` |
| 의존 | Qt5 모듈 10개, libgit2 1.7, libruby 3.2, libhttp-parser 2.9, libssh2를 `apt-get download`로 받아 `<도구 폴더>/klayout-0.30.7/deps`에 풀었다 |
| 실행 | `bin/klayout` 감싸개(`LD_LIBRARY_PATH`, `RUBYLIB`, `QT_PLUGIN_PATH`, offscreen). `klayout -v` = `KLayout 0.30.7`, Python 매크로 실행 확인 |

OpenROAD 감싸개에도 `QT_PLUGIN_PATH`를 넣었다. 빠지면 마지막 보고서 단계(그림 저장)가 `GUI-0077 no Qt platform plugin`으로 멈춘다(2026-12-13 첫 실행).

## 3. 기본 예제 확인 (sky130hd/gcd, 2026-12-13)

실행 : `flow/`에서 `OPENROAD_EXE`, `OPENSTA_EXE`, `YOSYS_EXE`(OSS CAD Suite), `KLAYOUT_CMD`를 지정하고 `make DESIGN_CONFIG=./designs/sky130hd/gcd/config.mk`. 첫 실행은 위 Qt 문제로 마지막 단계에서 멈췄고, 고친 뒤 이어서 끝났다. 앞단은 기본 `read_verilog`라 slang 경로는 이 예제로 확인되지 않는다.

| 지표 | 결과 | ORFS 기준 (`rules-base.json`) |
|---|---|---|
| 최종 WNS (클럭 1.1 ns) | −1.78 ns | ≥ −1.86 |
| 최종 TNS | −74.93 ns | ≥ −79.8 |
| 상세 배선 DRC 오류 | 0 | ≤ 0 |
| 면적 | 5,116 µm² | ≤ 5,797 |
| 전력 | 8.76 mW | — |
| 단계 시간 합계 / 최대 메모리 | 119 s / 839 MB | — |
| GDS | `6_final.gds` 951,124 B | — |

음수 WNS는 이 예제가 일부러 빡빡한 클럭(1.1 ns)을 쓰기 때문이고, ORFS 기준도 음수다. 이 표는 "설치한 도구 조합이 ORFS의 기대 결과를 재현한다"는 확인이다.

## 4. slang 앞단 확인 (0-1 R15 사례, 2026-12-13)

저장소 밖 설계 설정으로 `v2/flow/sv_matrix/cases/r15_signed_mac.sv`(signed 8 × 8 곱, 26비트 누산, 파이프라인 없음)를 넣었다. `SYNTH_HDL_FRONTEND = slang`, `SLANG_PLUGIN_PATH = <OSS CAD Suite>/share/yosys/plugins/slang.so`, `CORE_UTILIZATION = 40`, SDC는 10 ns 클럭과 입출력 지연 2 ns.

| 지표 | 결과 |
|---|---|
| 앞단 | 합성 로그 `3. Executing SLANG frontend.` |
| 합성 면적 (Yosys) | 4,754.56 µm² |
| 최종 면적 | 5,507 µm², 이용률 48 % |
| 최종 WNS·TNS (10 ns) | 0, 0 (최악 여유 +1.63 ns) |
| 최소 주기 | 8.37 ns (119.46 MHz) |
| 상세 배선 | 위반 182 → 0, 반복 끝에 해소. 단계 시간 535 s (전체 562 s 가운데) |
| GDS | `6_final.gds` |

- 작은 다이(이용률 40 %로 정한 면적)에 입출력 핀이 60개라 핀 주변이 붐벼 상세 배선이 오래 걸린 것으로 본다 [판단]. mac_pipe도 핀 수가 비슷하므로 다이 크기나 핀 배치를 따로 정할 수 있다.
- 최소 주기 8.37 ns에는 입력 지연 2 ns가 들어 있다. 입력 포트 → 곱셈 → 덧셈 → 누산 레지스터 경로다.

## 5. DRC·LVS 확인 (sky130hd/gcd, 2026-12-13)

| 검사 | 방법 | 결과 |
|---|---|---|
| DRC | `make … drc` (KLayout, `platforms/sky130hd/drc/sky130hd.lydrc`) | `6_drc_count.rpt` = 0 |
| LVS (그대로) | `make … lvs` | 실패 : `Can't find a value for a R, C or L device in … 6_final_concat.cdl, line 5721`. sky130hd CDL의 `conb_1`에 값 없는 저항 `rI12 VGND LO short`가 있다 |
| LVS (고친 규칙) | 아래 로컬 보정 | `INFO : Congratulations! Netlists match.` |

로컬 보정 : ORFS가 2026-09-05 커밋 `5eebdc0d`("Updates to fix sky130hd LVS issues")에서 이 문제를 고쳤다. 고른 커밋 `16b0cb5`의 작업 사본은 고치지 않고, 그 커밋의 두 파일만 `git show`로 꺼내 `<도구 폴더>/orfs-local-patches/sky130hd-lvs-5eebdc0d/`에 두었다.

| 파일 | SHA-256 | 바뀐 점 |
|---|---|---|
| `sky130hd.cdl` | `7fe13f045cdab9574e977a7c7cb02c3a4fb3f1db39cbd6ff11047fc8e0542107` | `conb_1`의 `short` 저항을 `0`으로 |
| `sky130hd.lylvs` | `d2d231d7cd00a8261d6653c5f3757badefb1dc0aba29441d8406272e75cd8b90` | 0옴 tie 저항을 net 합치기로 바꾸고, 최상위 셀의 VNB·VSS를 합친다(`$top_cell` 사용) |

실행 순서 :
1. `make DESIGN_CONFIG=… CDL_FILE=<보정 폴더>/sky130hd.cdl objects/<플랫폼>/<설계>/base/6_final_concat.cdl` (결합 CDL을 다시 만든다)
2. `klayout -b -rd in_gds=<6_final.gds> -rd cdl_file=<6_final_concat.cdl> -rd top_cell=<DESIGN_NAME> -rd report_file=<6_lvs.lvsdb> -r <보정 폴더>/sky130hd.lylvs`

`top_cell`은 고친 커밋의 Makefile이 넘기는 값이라, 고른 커밋의 `make lvs`로는 줄 수 없어 KLayout을 직접 부른다.

## 6. 남은 일

1. 게이트 수준 시뮬레이션용 SKY130 셀 모델 준비(ORFS 사본에는 셀 Verilog 모델이 없다)
2. mac_pipe와 async_fifo의 설계 설정(`config.mk`, SDC)을 이 폴더에 둔다

## 7. 시간 제한

ASIC 흐름이 1주 안에 끝나지 않으면 OpenLane 2로 바꾼다. 2주를 넘기면 "Yosys 합성 + 정적 타이밍"까지만 하고 그렇게 적는다. 시작일은 3번(기본 예제)을 처음 돌린 날로 한다.

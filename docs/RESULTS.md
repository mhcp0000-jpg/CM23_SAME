# 검증 결과

## Cortex-M23 처리량 목표

Arm의 공개 비교표는 Cortex-M23의 CoreMark/MHz를 2.64로 제시합니다. 이 구현은 무대기 I/D RAM 모델에서 2회 반복으로 **3.073627 CoreMark/MHz**를 측정했습니다. 반복당 평균 325,348.5 cycle과 측정 구간 IPC 0.885896입니다. GCC 15.2.0, `-O2 -march=rv32imc_zicsr_zifencei -mabi=ilp32`를 사용했습니다. [Arm Cortex-M IP 비교](https://developer.arm.com/Additional%20Resources/Compare%20IP%20for%20Cortex-A%20premium%20CPUs)

| 시뮬레이터 | 반복 | mcycle | minstret | 예상 CoreMark/MHz |
| --- | ---: | ---: | ---: | ---: |
| Verilator 5.050 | 2 | 650,697 | 576,450 | 3.073627 |
| Icarus Verilog 12.0 | 2 | 650,697 | 576,450 | 3.073627 |
| Verilator 5.050 | 32 | 10,411,233 | 9,222,912 | 3.073603 |

seed/list/matrix/state CRC는 `e9f5/e714/1fd7/8e3a`였습니다. final CRC는 2회 실행에서 `72be`, 32회에서 `8799`였습니다. 두 실행 길이 모두 10초 실행 조건 미충족으로 상태 `0x09`를 보고했습니다. 3,200회 실행은 호스트 시뮬레이션 제한 240초에 도달했습니다. 이 수치는 RTL cycle 모델의 처리량 추정치입니다. SRAM과 주변장치를 포함한 실측 클록, 면적, 소비 전력은 별도 평가가 필요합니다.

## 기능 검증 및 합성

| 검증 | 결과 |
| --- | --- |
| 공개 riscv-tests | Verilator와 Icarus에서 각각 50 PASS, 1 XFAIL. RV32UI/UM/UC 전체와 선택한 RV32MI 6종. 비정렬 접근을 허용하는 `rv32ui-ma_data` 1건은 예외 원인을 확인한 XFAIL |
| Directed assembly | zero wait 308 cycle, wait states 454 cycle. 동기 예외, 경계 fetch fault와 mtval, IRQ 우선순위와 WFI, vectored IRQ, MRET, 카운터 정지 |
| Python 정수 참조 | 3,186건. RV32I ALU와 M의 18개 명령에 경곗값, 무작위 입력, 목적/소스 레지스터 공유를 적용 |
| Sail RISC-V 0.16 | 정수 참조 테스트와 동일한 ELF에서 21,082개 retirement의 PC·명령·정수 목적 레지스터·값 일치. 종료용 tohost 상위 word 기록 한 건은 Sail 측에서 추가 실행 |
| Yosys + slang + ABC | generic 합성 20,291개 셀. Nangate45 typical 매핑 19,621개 표준셀, 면적 27,982.136 µm². 두 구조 검사 모두 문제 0건 |
| Yosys SAT | 리셋 이후 10단계 bounded proof 통과. 주소 정렬, retire/trap 배타성, 데이터 대기 중 요청 안정성, trap 이후 실행 슬롯 무효화 확인 |

Nangate45의 ABC 조합 지연은 3,286.97 ps였습니다. INV_X1 구동, 5 fF 부하, wireload 없이 CPU top만 매핑했습니다. 이 수치에는 배선, 클록 트리, sign-off 타이밍 제약이 포함되지 않습니다.

이 검증에서 ACT4 인증, Spike 비교, Dhrystone, FPGA 및 ASIC 물리 검증은 수행하지 않았습니다.

## 외부 소스 버전

- riscv-tests `3df703cd52d5f0d8224e3c50bf03c6cb70efff98`, env `6de71edb142be36319e380ce782c3d1830c65d68`.
- EEMBC CoreMark `1f483d5b8316753a742cbf5590caf5bd0a4e4777`.
- Sail RISC-V 0.16 `e5acebb04ff573e93203596486b831a5974117c3`과 RV32 설정. `--sail`은 `--config`, `--commit-csv`, `--inst-limit`을 받는 CSV 드라이버를 사용합니다. CSV 헤더는 `pc,instruction,rd_write,rd_fp,rd,wdata,trap,cause`입니다.
- `rv_c_expander.sv`와 CoreMark 포트는 기존 My_core 소스를 복사해 이 저장소에서 독립 실행할 수 있게 했습니다. upstream CoreMark 소스는 외부 체크아웃에서 컴파일합니다.

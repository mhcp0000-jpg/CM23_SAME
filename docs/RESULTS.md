# 검증 결과

## 최신 프로토타입

`mcu_soc`에 M/U-mode, PMP, CLINT, PLIC을 연결했습니다. PMP는 16개 CSR 슬롯 중 하위 8개를 프로그래밍할 수 있으며 나머지는 WARL 0입니다. 명령어 fetch 권한은 실제 사용하는 halfword마다 검사합니다. 데이터 접근은 바이트, 정렬 halfword 또는 정렬 word 단위로 검사합니다.

| 검증 | 결과 |
| --- | --- |
| Icarus·Verilator 지향성 | MSIP, 64-bit MTIME/MTIMECMP 롤오버, WFI, PLIC 우선순위·동률·claim·complete, U-mode 접근, MPRV, 잠긴 TOR 및 fetch 경계 통과 |
| riscv-tests | Verilator I/D 대기 상태와 Icarus 무대기 각각 **57 PASS / 1 XFAIL**. `rv32ui-ma_data`는 비정렬 접근 성공을 요구하며 이 구현은 해당 주소에 trap을 발생시킴 |
| ACT 서명 검증 | RV32I/M/Zca/Zifencei **74/74 PASS**, 적용 가능한 PMPSm/PMPU/PMPZca **56/56 PASS**. 모두 Sail 서명을 사용해 대기 상태가 있는 RTL에서 실행 |
| 차등·참조 검증 | 정수 테스트 3,186건에서 동일 ELF의 Sail retirement 21,082건 일치. 독립 Python의 PMP 주소·경계·권한 판정 벡터 120,000건 통과 |
| 형식 검증 | CLINT와 PLIC에서 각 12단계 제한 검사 통과. 코어의 PMP 잠금 및 bus/trap 안정성은 `formal/core.ys`로 검사 |
| CoreMark | 최신 SoC 32회에서 CRC 일치, 10,411,233 cycle, 9,222,912 retire, 3.073603 CoreMark/MHz. 100 MHz 모델에서 32회 실행 길이는 10초 조건 미충족 |

PMP ACT 확대 시험에서 권한 경계를 걸친 32-bit 명령 세 건에 대해 동작 차이를 확인했습니다. 하나의 전체 접근으로 보던 구현을 halfword 검사로 변경해 56건을 재실행했습니다. 한 halfword에 실행 권한이 없을 때 fault와 `mtval` 주소가 정확한지도 펌웨어에서 별도로 확인했습니다. 두 형태의 fetch 구현 가능성과 PMP 우선순위는 RISC-V privileged specification을 따릅니다. [RISC-V Privileged Architecture](https://docs.riscv.org/reference/isa/v20250508/_attachments/riscv-privileged.pdf#page=77)

## Verilator 커버리지

최신 SoC에서 193개 실행 데이터를 합산했습니다. 집계 기준은 각 RTL 포인트에서 한 번 이상 실행입니다. RTL line 포인트 195/200, branch 포인트 179/188이고 `mcu_core` 자체는 line 97/97과 branch 108/108입니다. 잔여 line 포인트는 공용 압축 확장기의 RV64 전용 경로와 전체 case의 default에 있습니다. 토글·기능 커버리지의 마감 여부는 [인수 기준](SIGNOFF.md)에서 별도로 다룹니다.

## 이전 CPU 단독 기준

SoC 확장 전 CPU는 100 MHz 모델에서 3,200회와 1,041,079,591 cycle을 기록했습니다. 10.4108 모델 초에서 상태 `0x01`, CRC `e9f5/e714/1fd7/8e3a/d340`, 3.073732 CoreMark/MHz였습니다. Arm의 Cortex-M23 2.64 CoreMark/MHz는 처리량 목표에 사용했습니다. 이 수치는 시뮬레이션 사이클 기준이며 실제 Fmax나 전력을 나타내지 않습니다. [Arm Cortex-M IP 비교](https://developer.arm.com/Additional%20Resources/Compare%20IP%20for%20Cortex-A%20premium%20CPUs)

## 외부 소스 버전

- riscv-tests `3df703cd52d5f0d8224e3c50bf03c6cb70efff98`, env `6de71edb142be36319e380ce782c3d1830c65d68`.
- riscv-arch-test `6e8a45123f14cebfb3df151a0e7b849b4389b33b`. 테스트 원본과 Sail 서명 기반 self-check를 사용했습니다. 이 실행은 ACT 인증 절차의 일부로 등록되지 않았습니다.
- EEMBC CoreMark `1f483d5b8316753a742cbf5590caf5bd0a4e4777`, xPack GCC 15.2.0, `-O2 -march=rv32imc_zicsr_zifencei -mabi=ilp32`.
- Sail RISC-V 0.16 `e5acebb04ff573e93203596486b831a5974117c3`, Verilator 5.050, Icarus 12.0, Yosys 0.69+77.
- 기존 My_core의 압축 확장기·PMP 범위 판정 로직과 CoreMark 포트를 새 저장소에서 독립 빌드할 수 있게 재사용했습니다.

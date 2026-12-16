# MCU 코어 구현 계획

기존 OoO 코어와 별도로 단일 발행 순차 실행 RV32IMC 코어를 구현한다. 펌웨어는 RISC-V GCC를 사용한다. Arm의 Cortex-M23 공개 비교표에 있는 2.64 CoreMark/MHz를 처리량 목표로 잡는다. 공정, SRAM, 컴파일러의 차이는 결과와 함께 기록한다.

1. RV32IMC와 Zicsr/Zifencei, M-mode trap, 소프트웨어/타이머/외부 인터럽트를 구현한다. 기존 압축 명령 확장기를 재사용한다.
2. instruction/data 포트와 retire trace를 정의한다. 로컬 메모리에서 단일 사이클 ALU 실행을 목표로 하며, 메모리 또는 나눗셈 대기 시 명령을 유지한다.
3. 명령 및 trap 테스트를 두 RTL 시뮬레이터에서 실행한다. 확보한 공개 ISA 테스트 및 ISS를 연동하고, 합성과 formal 검사도 수행한다.
4. 동일한 RTL에서 CoreMark CRC와 cycle을 측정한다. 2.64 CoreMark/MHz 도달에는 iteration당 378,787 cycle 이하가 필요하다. 면적과 Fmax는 별도의 합성 및 STA 결과로 다룬다.

출처 [Arm Cortex-M23 데이터시트](https://documentation-service.arm.com/static/620547cd0ca305732a3a5c29), [Arm Cortex-M IP 비교](https://developer.arm.com/Additional%20Resources/Compare%20IP%20for%20Cortex-A%20premium%20CPUs).

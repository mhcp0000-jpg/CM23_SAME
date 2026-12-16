# 프로토타입 검증과 최종 공정 인수 기준

## 판정

RV32 MCU SoC 프로토타입을 대상으로 기능 검증을 수행했습니다. 시스템 ROM/SRAM, 클록·리셋 생성기, 패드, 양산 테스트 구조가 결정되면 해당 RTL과 라이브러리로 검증을 다시 실행해야 합니다. 공개 라이브러리 결과는 공정과 메모리 제약을 정하기 전의 기준점입니다.

| 분야 | 최종 모델에서 필요한 증거 |
| --- | --- |
| ISA·펌웨어 | RISC-V ISA 설정을 최종 top에 고정. ACT 대상 확장과 privileged 정책 전체를 검증하고, Sail/Spike와 장기 차등 및 인터럽트 스케줄 비교 실행 |
| PMP·MMIO | SRAM 경계와 최종 버스 응답을 사용해 PMP 허용/거절, 쓰기 부작용, I/D 코드 가시성, CLINT/PLIC 이벤트와 reset 중 접근 검증 |
| 검증 종료 | RTL line/branch/toggle 및 기능 커버리지 목표 합의. 제외·미커버 조건을 검토하고, 최종 소스와 툴 버전을 고정한 뒤 regression 결과 보관 |
| CDC·RDC | 모든 클록과 reset 도메인 정의. 외부 IRQ 동기화 배치, 툴 CDC/RDC 결과, SRAM·버스 비동기 경계 검증 |
| DFT | scan, ATPG, SRAM BIST, 테스트 클록·reset, 패턴 커버리지 확인 |
| 합성·등가성 | 최종 Liberty·SRAM 매크로와 SDC 적용. 구현 전후 논리 등가성, X 전파와 reset 시퀀스 검증 |
| 배치·배선·STA | 목표 주파수, 입출력 지연, OCV/코너, SRAM 타이밍과 CTS 기준 설정. RC 추출 후 setup/hold, 전기적 제약 및 필요 시 SDF 재검증 |
| 전력·물리 | 전력 의도와 패드/ESD, IR drop/EM, DRC/LVS/ERC, 공정 sign-off 보고서 검토 |

최종 공정 작업자가 넘겨받을 항목은 [SoC 인터페이스](INTEGRATION.md)와 [검증 재현 명령](../README.md)에 있습니다.

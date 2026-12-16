# 코어 통합 인터페이스

합성 top은 `mcu_core`입니다. 기본 리셋 벡터는 `0x80000000`이며 동기식 active-low 리셋을 사용합니다. x0은 항상 0입니다. 다른 정수 레지스터의 리셋값은 미정입니다.

## 명령어 포트

`if_addr_o`는 halfword 정렬 주소입니다. `if_valid_o && if_ready_i`인 상승 에지에 낮은 halfword에는 해당 주소의 명령어 조각, 높은 halfword에는 그다음 주소의 조각을 제공해야 합니다. 각 fault bit는 대응하는 halfword에 적용됩니다. 압축 명령은 첫 halfword만 검사합니다.

이 포트는 에지에서만 응답을 샘플하는 조회 인터페이스입니다. 외부가 ready를 내린 사이 코어가 trap으로 요청을 철회할 수 있습니다. 분기·점프의 redirect는 한 cycle 재충전을 사용합니다. `FENCE.I`는 다음 명령을 새로 조회합니다. 명령어 캐시나 write buffer를 외부에 추가한다면 외부에서 I/D 가시성도 보장해야 합니다.

## 데이터 포트

`d_valid_o && d_ready_i`가 상승 에지에서 전송을 완료합니다. 대기 중에는 주소, 방향, byte enable과 쓰기 데이터가 유지됩니다. 읽기 데이터는 `d_addr_o & ~3`의 32-bit little-endian word입니다. 쓰기는 같은 word에서 `d_strb_o`가 선택한 byte lane에 `d_wdata_o`를 기록합니다. `d_fault_i`가 응답과 함께 올라가면 load/store access fault를 발생시킵니다. store fault 응답 시 외부 메모리는 쓰기를 적용하지 않아야 합니다. 비정렬 halfword·word 접근은 버스 요청 전에 예외를 발생시킵니다.

## 예외, 인터럽트 및 retire

M-mode 전용 설계입니다. `mtvec` direct/vectored 모드, `mepc`, `mcause`, `mtval`, `mscratch`, `mstatus.MIE/MPIE`, `mie/mip`, 64-bit machine cycle/instret, `mcountinhibit`를 제공합니다. IRQ 입력은 동기화된 레벨이어야 합니다. 우선순위는 외부, 소프트웨어, 타이머 순서입니다. 미완료 데이터 요청이나 나눗셈이 끝난 뒤 인터럽트를 수용합니다. `WFI`는 로컬에서 활성화된 IRQ로 깨고, 전역 MIE가 활성화된 경우 trap을 발생시킵니다.

`retire_valid_o`는 성공적으로 완료된 명령 한 개를 표시합니다. 압축 명령 인코딩은 상위 16비트를 0으로 채우고, GPR 기록이 없는 경우 목적 레지스터와 기록값은 0입니다. `trap_valid_o`는 별도의 완료 사건이며 `trap_cause_o`는 비트 31에 interrupt flag를 담습니다.

RTL에는 CPU와 I/D 포트만 포함합니다. RAM, 인터럽트 발생기 및 MMIO는 테스트벤치에서 모델링합니다. U/S-mode, PMP, debug module, Arm TrustZone 및 Arm 바이너리 호환성은 구현 범위 밖입니다.

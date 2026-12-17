# SoC 통합 인터페이스

합성 top은 `mcu_soc`입니다. CPU 단독 통합에는 `mcu_core`를 사용할 수 있습니다. SoC는 RV32IMC CPU, 8개 설정 가능한 PMP 엔트리, 1-hart CLINT와 1-context PLIC을 포함합니다. 시스템 ROM, SRAM, 외부 버스 어댑터는 top 포트에 연결합니다.

내장 ROM과 SRAM까지 포함하는 top은 `mcu_platform`입니다. [MCU 플랫폼 주소 맵과 부팅 방법](PLATFORM.md)

## 메모리와 리셋

기본 리셋 주소는 `0x80000000`입니다. `rst_ni`는 동기식 active-low이며 코어 클록에 맞춰 입력해야 합니다. x0은 항상 0이고 다른 GPR의 초기값은 미정입니다.

`if_addr_o`는 halfword 정렬 주소입니다. `if_valid_o && if_ready_i`인 에지에 낮은 halfword에는 해당 주소, 높은 halfword에는 해당 주소 + 2의 데이터를 제공합니다. `if_fault_i` 두 비트는 각각 대응하는 halfword의 fault입니다. fetch 포트는 부작용 없는 실행용 RAM·ROM 조회입니다. 클록마다 요청을 철회할 수 있고, 외부가 두 halfword를 한 번에 제공한 경우 코어가 실제 명령에 필요한 각 halfword의 PMP 실행 권한을 확인합니다. `FENCE.I` 이후에는 다음 명령을 새로 조회합니다. I/D 경계에서 코드 수정의 가시성을 유지해야 합니다.

`d_valid_o && d_ready_i`가 상승 에지에서 한 건을 완료합니다. 대기 중 주소, 방향, 크기, byte enable과 쓰기 데이터가 유지됩니다. `d_size_o`는 byte/halfword/word에 대해 0/1/2입니다. 읽기는 `d_addr_o & ~3`의 little-endian 32-bit word를 반환하고, 쓰기는 `d_strb_o`가 선택한 lane에 기록합니다. fault 응답에는 쓰기 부작용을 적용하지 않습니다. 비정렬 halfword·word 접근과 PMP 실패는 데이터 전송 전에 예외 처리합니다.

## PMP와 권한 모드

M/U 두 권한 모드입니다. `pmpcfg0/1`과 `pmpaddr0..7`을 쓰기 가능하게 제공하며, 16개 슬롯 프로파일의 나머지 엔트리는 WARL 0입니다. OFF/TOR/NA4/NAPOT, 4-byte granularity, R/W/X와 잠금을 제공합니다. 32-bit 물리 주소 공간이며 `pmpaddr[31:30]`은 0으로 읽힙니다. 첫 겹치는 엔트리가 우선하고, 해당 엔트리가 그 접근의 모든 바이트를 포함해야 합니다. 명령어 fetch를 halfword 접근으로 나누므로 인접한 두 엔트리가 각각 실행을 허용하면 경계를 걸친 32-bit 명령도 실행됩니다. U-mode에 매칭 엔트리가 없으면 접근을 거절합니다. M-mode 기본 접근은 허용하며 잠긴 엔트리는 M-mode에도 적용됩니다. 잠긴 TOR의 하한이 되는 이전 엔트리 주소도 잠깁니다. MPRV는 M-mode의 데이터 권한에 MPP를 적용합니다. MRET에서 권한을 바꾸면 fetch를 새로 시작합니다.

## 주변장치

| 주소 | 기능 |
| --- | --- |
| `0x02000000` | CLINT MSIP bit 0 |
| `0x02004000/04` | CLINT MTIMECMP low/high |
| `0x0200bff8/fc` | CLINT MTIME low/high |
| `0x0c000000 + 4 × ID` | PLIC priority. ID 0은 예약, priority는 3 bit |
| `0x0c001000` | PLIC pending 비트 |
| `0x0c002000` | PLIC hart 0 M-context enable |
| `0x0c200000/04` | PLIC threshold 및 claim/complete |

CLINT 창 64 KiB와 PLIC 창 4 MiB는 저 레벨에서 SoC가 소비합니다. 창 안에서 정의되지 않은 주소 또는 word 이외의 접근에는 access fault를 반환합니다. CLINT는 `TIMER_TICK_CYCLES`마다 MTIME을 증가시키며, MTIME ≥ MTIMECMP일 때 MTIP를 올립니다. RV32 펌웨어에서 MTIMECMP를 두 word로 갱신할 때는 privileged specification의 안전한 쓰기 순서를 사용합니다.

외부 IRQ 기본 개수는 8개이며 `IRQ_SOURCES`로 1–31개를 설정할 수 있습니다. 각 입력은 2단 동기화되는 레벨 신호입니다. 외부 발생원은 서비스될 때까지 레벨을 유지해야 합니다. PLIC은 가장 높은 priority, 동률이면 가장 낮은 ID를 선택합니다. priority가 threshold보다 높을 때 MEIP가 활성화되며, claim은 threshold와 독립적으로 수행됩니다. 읽기 claim은 pending을 지우고, 완료 시 여전히 올라가 있는 레벨은 다시 pending이 됩니다.

`retire_valid_o`는 완료 명령의 PC·인코딩·GPR 기록을 표시합니다. `trap_valid_o`는 별도의 사건이고 `trap_cause_o[31]`은 interrupt flag입니다. SoC의 `DEBUG=1`에서 JTAG 디버그와 트레이스 버퍼를 선택할 수 있습니다. [디버그 통합 안내](DEBUG.md)

사양 [RISC-V Privileged Architecture](https://docs.riscv.org/reference/isa/_attachments/riscv-privileged.pdf) · [RISC-V PLIC](https://docs.riscv.org/reference/plic/introduction.html)

## 3단계 프로파일의 분리 읽기

`mcu_soc` 또는 `mcu_core`의 `PIPELINED=1`은 IF/Predecode → EX/Request → MEM/WB를 선택합니다.

IF/Predecode에서 레지스터 의존성을 미리 비교해 EX와 함께 등록합니다. EX는 이 결과로 등록된 ALU값을 전달하거나 LOAD-use를 정지시킵니다. SRAM 응답 데이터는 MEM/WB에서 GPR로 기록합니다.

- `d_valid_o && !d_write_o && sram_accept_i`인 에지에 SRAM 읽기 주소가 수락됩니다. 응답은 `sram_rsp_valid_i`, `sram_rsp_data_i`, `sram_rsp_fault_i`로 반환합니다. 데이터는 기존 D 포트와 같은 정렬 word입니다.
- 코어는 한 읽기를 대기시킬 수 있고, 정상 응답과 다음 독립 읽기를 같은 에지에 처리할 수 있습니다. 응답에는 별도 backpressure가 없습니다. 수락한 요청에 순서대로 한 번씩 응답해야 합니다.
- SRAM이 요청에 backpressure를 걸 때는 해당 읽기에 대해 기존 `d_ready_i`도 낮아야 합니다. SRAM 읽기가 수락될 때는 분리 응답이 결과를 제공하며, store와 MMIO는 기존 완료 핸드셰이크를 사용합니다.
- LOAD 직후 의존성은 1사이클 응답 SRAM에서 한 사이클 정지합니다. 정렬·PMP 검사를 통과한 요청만 발행하며, 오래된 응답이 fault이면 후속 메모리 요청을 차단하고 원래 PC와 주소로 trap을 전달합니다.
- 분리 읽기 미사용 구성에서는 `sram_accept_i`, `sram_rsp_valid_i`, `sram_rsp_fault_i`, `sram_rsp_data_i`를 0으로 연결합니다.

![3단계 블록 다이어그램](diagrams/pipeline3.png)

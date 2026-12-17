# ROM·SRAM을 포함한 MCU 플랫폼

`mcu_platform`은 기존 `mcu_soc`의 RV32IMC·PMP·CLINT·PLIC·JTAG에 부트 ROM과 SRAM을 연결한 합성 top입니다. 외부 메모리 또는 상위 버스에 연결하는 경우에는 기존 `mcu_soc` 인터페이스를 사용할 수 있습니다.

![mcu_platform의 명령어 경로, 데이터 버스 및 인터럽트 연결](diagrams/platform_connections.png)

```mermaid
flowchart LR
    CORE["RV32IMC · PMP"]
    IF["명령어 포트"]
    DATA["데이터 버스 · 주소 디코더"]
    ROM["부트 ROM"]
    RAM["2뱅크 SRAM"]
    CLINT["CLINT"]
    PLIC["PLIC"]
    JTAG["JTAG · RISC-V Debug Module"]
    CORE --> IF
    CORE <--> DATA
    IF --> ROM
    IF --> RAM
    DATA <--> RAM
    DATA --> ROM
    DATA <--> CLINT
    DATA <--> PLIC
    CLINT -->|MSIP · MTIP| CORE
    PLIC -->|MEIP| CORE
    JTAG <--> CORE
    JTAG -->|정지 중 SRAM 접근| DATA
```

데이터 버스는 단일 발행 valid/ready 인터페이스입니다. 주소에 따라 ROM·SRAM·CLINT·PLIC를 선택하고, fault 응답을 코어 예외로 전달합니다. 3단계 프로파일의 SRAM 읽기는 수락된 다음 사이클에 데이터를 반환합니다. 2단계 프로파일과 정지 중 디버거의 SRAM 접근에는 일반 ready 응답을 사용합니다. 외부 AHB-Lite에 연결하려면 어댑터가 필요합니다.

명령어 포트는 ROM과 SRAM만 조회합니다. SRAM은 짝수·홀수 word 두 뱅크로 나눠 32비트 명령어가 word 경계를 걸쳐도 한 조회로 두 halfword를 읽습니다. 등록된 응답 주소가 현재 fetch 주소와 일치할 때 응답을 사용합니다. SRAM 쓰기와 겹치는 조회는 폐기합니다.

| 기본 주소 범위 | 용도 |
| --- | --- |
| `0x0001_0000–0x0001_0fff` | 4 KiB 부트 ROM과 리셋 벡터 |
| `0x0200_0000–0x0200_ffff` | CLINT 소프트웨어·타이머 인터럽트 |
| `0x0c00_0000–0x0c3f_ffff` | PLIC 외부 인터럽트 |
| `0x8000_0000–0x8000_ffff` | 64 KiB 실행·데이터 SRAM |

ROM 쓰기와 미매핑 주소는 access fault를 반환합니다. `ROM_BYTES`와 `RAM_BYTES`는 베이스와 정렬되는 2의 거듭제곱으로 지정합니다. `ROM_INIT`은 32비트 word를 주소 오름차순으로 적은 `$readmemh` 이미지입니다. 초기화 이미지가 없으면 ROM은 제자리 분기 명령으로 채워집니다. SRAM 초기값은 미정이며 디버그 리셋 후에도 쓰인 내용을 유지합니다. `DEBUG=1`에서 JTAG를 사용합니다. [JTAG 통합 안내](DEBUG.md)

## 재현

```sh
python sim/platform_smoke.py
yosys -m slang -s synth/ecp5_platform.ys
nextpnr-ecp5 --85k --package CABGA756 --speed 8 --json build/mcu_platform_ecp5.json --textcfg build/platform-ecp5.config --lpf-allow-unconstrained --freq 30 --report build/platform-route.json
```

테스트는 같은 ROM 펌웨어를 2단계·3단계에서 부팅합니다. SRAM byte/halfword/word 접근, 경계를 걸친 SRAM 명령 실행, ROM 쓰기 보호, 미매핑 접근, CLINT 소프트웨어·타이머 IRQ, PLIC claim/complete, JTAG의 내장 SRAM 읽기·쓰기를 검사합니다. RTL 테스트는 ROM과 SRAM을 각각 1 KiB로 설정합니다. 합성 스크립트는 기본 용량과 검증용 부트 이미지를 사용합니다.

별도의 메모리 포트 테스트는 쓰기와 겹친 fetch 응답 폐기, 연속 1사이클 SRAM 읽기, ROM 마지막 halfword에서 상위 halfword fault를 검사합니다.

ECP5-85K CABGA756 speed grade 8에서 **3단계, 디버그 활성, 4 KiB ROM 및 64 KiB SRAM**을 포함한 최종 top은 post-route 내부 Fmax **35.78 MHz**로 30 MHz 목표를 통과했습니다. ROM과 SRAM은 합계 36개 `DP16KD`에 매핑됐습니다. 자동 핀 배치 결과이며 실제 보드 I/O 및 ASIC 매크로 타이밍은 별도 측정이 필요합니다.

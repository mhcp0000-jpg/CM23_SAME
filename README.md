# CM23_SAME

[JTAG 디버그와 온칩 트레이스](docs/DEBUG.md)

[부트 ROM·SRAM·CLINT·PLIC를 포함한 MCU 플랫폼](docs/PLATFORM.md)

[2단계 공용 버스 ASIC 합성 가이드](docs/ASIC_SYNTHESIS.md)

[최신 2.5 ns 최적화 및 성능 결과](docs/OPTIMIZATION_2P5NS.md)

[검증 종합 점수 및 code coverage](docs/VERIFICATION_SCORE.md)

[추가 검증 및 형식 검증 증명 결과](docs/VERIFICATION_ENHANCED.md)

[이전 ASIC 통합 검증 결과](docs/ASIC_VERIFICATION.md)

Cortex-M23급 정수 처리량을 목표로 구현한 RV32IMC 마이크로컨트롤러 SoC 프로토타입입니다. 최종 ASIC 합성 top은 `mcu_asic_top`입니다. 단일 발행 2단 코어, M/U-mode, Zicsr/Zifencei, 8-entry PMP, CLINT, PLIC, 부트 ROM, 64 KiB SRAM 및 선택형 JTAG 디버그를 포함합니다. 펌웨어 대상은 RISC-V ILP32입니다. `mcu_soc`는 외부 메모리 인터페이스용 통합 top입니다.

| 경로 | 내용 |
| --- | --- |
| `rtl/` | CPU, PMP, CLINT, PLIC, SoC top과 filelist |
| `sim/` | RTL·넷리스트 실행기, Sail/ACT 비교, 커버리지 집계 |
| `tests/` | 지향성 펌웨어와 독립 Python 참조 테스트 |
| `sw/` | bare-metal 링커, 기동 코드, CoreMark 포트 |
| `formal/`, `synth/` | Yosys 형식 검사, 표준셀·FPGA 합성 |
| `docs/` | 구현 계획, 통합 계약, 검증 결과 및 최종 공정 인수 기준 |

## 기능·형식·합성 검증

Python 3.10+, RV32 multilib GCC, Verilator 5.x 또는 Icarus Verilog가 필요합니다. 컴파일러 이름이 다르면 `--gcc`와 `--nm`을 지정합니다. [riscv-tests](https://github.com/riscv-software-src/riscv-tests)는 env 서브모듈까지 체크아웃하고, [CoreMark](https://github.com/eembc/coremark)와 [riscv-arch-test](https://github.com/riscv/riscv-arch-test)는 별도 디렉터리에 둡니다.

```sh
python sim/regress.py --soc --riscv-tests ../riscv-tests --upstream-waitstates
python sim/regress.py --sim iverilog --soc --riscv-tests ../riscv-tests
python sim/regress.py --soc --skip-build --coremark-only --coremark ../coremark --iterations 32
python sim/regress.py --soc --skip-build --coremark-only --coremark ../coremark --iterations 640 --coremark-clock-hz 20000000 --sim-timeout 900

mkdir -p build
yosys -m slang -s formal/core.ys
yosys -m slang -s formal/peripherals.ys
yosys -m slang -s formal/pmp_equivalence.ys
yosys -m slang -s synth/soc.ys
python sim/regress.py --sim iverilog --soc --directed-only --gate-netlist build/mcu_soc_gate.v
```

Sail 드라이버는 [별도 빌드 안내](sim/sail/README.md)를 사용합니다.

```sh
python sim/run_act.py --arch-test ../riscv-arch-test --sail build/mcu_sail --sail-config path/to/rv32-sail.json --waitstates
python sim/run_act.py --arch-test ../riscv-arch-test --sail build/mcu_sail --sail-config path/to/rv32-sail.json --waitstates --pmp

python sim/regress.py --soc --coverage --build-dir build/prototype --riscv-tests ../riscv-tests --upstream-waitstates
python sim/run_act.py --arch-test ../riscv-arch-test --sail build/mcu_sail --sail-config path/to/rv32-sail.json --model-dir build/prototype/model --coverage-dir build/prototype/coverage --waitstates
python sim/run_act.py --arch-test ../riscv-arch-test --sail build/mcu_sail --sail-config path/to/rv32-sail.json --model-dir build/prototype/model --coverage-dir build/prototype/coverage --waitstates --pmp
python sim/coverage_summary.py build/prototype/coverage
```

Nangate45 typical Liberty는 `build/nangate45.lib`에 둡니다. 매핑 결과는 `build/mcu_soc_mapped.v`에 생성됩니다. ECP5 배치·배선 예시는 자동 핀 배치의 내부 클록 스크리닝입니다.

```sh
yosys -m slang -s synth/nangate45_soc.ys
yosys -m slang -s synth/ecp5.ys
nextpnr-ecp5 --85k --package CABGA756 --speed 8 --json build/mcu_soc_ecp5.json --textcfg build/prototype-ecp5.config --lpf-allow-unconstrained --freq 20 --report build/prototype-ecp5-report.json
```

Windows용 Verilator 패키지가 `/usr/bin/g++`를 지정하면 MinGW 도구를 PATH에 넣고 `VERILATOR_ROOT`를 슬래시 경로로 설정한 뒤 `MAKEFLAGS=CXX=g++ CC=gcc LINK=g++`를 환경 변수로 지정합니다. Windows Yosys ABC가 비ASCII 임시 경로에서 실패하면 ASCII 작업 경로와 TEMP/TMP를 사용합니다.

- [구현 계획](docs/PLAN.md)
- [SoC 통합 인터페이스](docs/INTEGRATION.md)
- [검증 결과](docs/RESULTS.md)
- [최종 공정 인수 기준](docs/SIGNOFF.md)
- [SRAM 1-cycle and clock architecture study](docs/SRAM_CLOCK_STUDY.md)

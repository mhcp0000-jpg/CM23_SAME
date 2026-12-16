# CM23_SAME

Cortex-M23급 정수 처리량을 목표로 하는 독립 RV32IMC 마이크로컨트롤러 코어입니다. 단일 발행 순차 실행, 2단 fetch/execute, M-mode, Zicsr/Zifencei와 소프트웨어·타이머·외부 인터럽트를 제공합니다. 펌웨어 대상은 RISC-V ILP32입니다.

| 경로 | 내용 |
| --- | --- |
| `rtl/` | 합성 가능한 코어, 압축 명령 확장기, 정수 나눗셈기와 filelist |
| `sim/` | ELF 로더, RAM·MMIO 테스트벤치와 회귀 실행기 |
| `tests/` | 예외·인터럽트 어셈블리와 Python 정수 참조 테스트 |
| `sw/` | bare-metal 링커, 기동 코드, CoreMark 포트 |
| `formal/`, `synth/` | Yosys bounded safety proof 및 합성 스크립트 |
| `docs/` | 계획, 통합 인터페이스, 검증 결과 |

## 실행

Python 3.10+, RV32 multilib GCC, Verilator 5.x 또는 Icarus Verilog를 PATH에 넣습니다. toolchain prefix가 다르면 `--gcc`와 `--nm`으로 지정합니다.

```sh
python sim/regress.py
python sim/regress.py --sim iverilog
```

외부 소스까지 실행할 때는 [riscv-tests](https://github.com/riscv-software-src/riscv-tests)를 서브모듈까지 체크아웃하고 [CoreMark](https://github.com/eembc/coremark)를 별도로 체크아웃합니다. 측정에 사용한 revision은 결과 문서에 있습니다.

```sh
python sim/regress.py --riscv-tests ../riscv-tests --coremark ../coremark
yosys -m slang -s formal/core.ys
yosys -m slang -s synth/core.ys
```

합성 JSON은 `build/mcu_core.json`에 생성됩니다. 합성만 실행할 때는 먼저 `build/`를 생성하세요. 설치된 Windows용 Verilator 패키지가 `/usr/bin/g++` 경로를 사용하면 MinGW 도구를 PATH에 넣고 `VERILATOR_ROOT`를 슬래시 경로로 설정한 뒤 `MAKEFLAGS=CXX=g++ CC=gcc LINK=g++`를 환경 변수로 지정합니다.

- [구현 계획](docs/PLAN.md)
- [통합 인터페이스](docs/INTEGRATION.md)
- [검증 결과](docs/RESULTS.md)

Nangate45 매핑은 typical Liberty를 `build/nangate45.lib`에 둔 뒤 `yosys -m slang -s synth/nangate45.ys`로 실행합니다. 결과는 `build/mcu_core_mapped.v`에 생성됩니다. [Sail retire 비교 재현](sim/sail/README.md)

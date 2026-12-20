"""Calculate a reproducible prototype verification score from recorded results."""

import argparse
import json
from pathlib import Path


FUNCTIONAL_WEIGHTS = {
    "isa_act": (20, "ISA 및 ACT"),
    "differential": (15, "독립 참조 및 Sail 차등"),
    "memory_pmp": (10, "메모리/PMP 무작위 검증"),
    "platform_debug": (15, "시스템 및 디버그"),
    "formal": (15, "Formal 속성"),
}
COVERAGE_WEIGHTS = {"line": 10, "branch": 8, "toggle": 7}


def calculate(manifest):
    rows = []
    for category, (weight, title) in FUNCTIONAL_WEIGHTS.items():
        checks = manifest["checks"][category]
        if not checks:
            raise ValueError(f"Empty verification category {category}")
        for check in checks:
            if not 0 <= check["passed"] <= check["total"] or check["total"] == 0:
                raise ValueError(f"Invalid count for {check['name']}")
        ratio = sum(check["passed"] / check["total"] for check in checks) / len(checks)
        rows.append(dict(category=category, title=title, weight=weight,
                         ratio=ratio, points=weight * ratio, checks=checks))

    coverage = manifest["coverage_source_union"]
    if not coverage.get("source_union"):
        raise ValueError("Score coverage must be the declared source-point union")
    for kind, weight in COVERAGE_WEIGHTS.items():
        hit = sum(module.get(kind, {}).get("hit", 0) for module in coverage["modules"].values())
        total = sum(module.get(kind, {}).get("points", 0) for module in coverage["modules"].values())
        if not 0 <= hit <= total or total == 0:
            raise ValueError(f"Invalid {kind} coverage")
        rows.append(dict(category=kind, title=f"Code coverage ({kind})", weight=weight,
                         ratio=hit / total, points=weight * hit / total, hit=hit, total=total))
    return dict(total_points=sum(row["points"] for row in rows), max_points=100, categories=rows)


def markdown(score, manifest):
    lines = ["# ASIC 검증 종합 점수", "",
             f"**{score['total_points']:.2f} / 100점**", "",
             "공개 도구 기반 RTL 프로토타입 검증 점수입니다. PDK, SRAM macro, 물리 sign-off 결과는 별도 평가합니다.", "",
             "| 검증 분야 | 달성률 | 배점 | 획득 점수 |",
             "| --- | ---: | ---: | ---: |"]
    for row in score["categories"]:
        lines.append(f"| {row['title']} | {100*row['ratio']:.2f}% | {row['weight']} | {row['points']:.2f} |")
    lines += [f"| **총점** | | **100** | **{score['total_points']:.2f}** |", "",
              "## 테스트별 통과율", "",
              "| 검증 | 통과 | 대상 | 결과 |", "| --- | ---: | ---: | --- |"]
    for row in score["categories"]:
        for check in row.get("checks", []):
            result = "PASS" if check["passed"] == check["total"] else check.get("status", "미완료")
            lines.append(f"| {check['name']} | {check['passed']:,} | {check['total']:,} | {result} |")
    lines += ["", "## RTL source coverage", "",
              "| RTL | Line | Branch | Toggle |", "| --- | ---: | ---: | ---: |"]
    for module, by_kind in manifest["coverage_source_union"]["modules"].items():
        cells = []
        for kind in COVERAGE_WEIGHTS:
            counts = by_kind.get(kind)
            cells.append(f"{counts['hit']}/{counts['points']} ({100*counts['hit']/counts['points']:.1f}%)" if counts else "—")
        lines.append(f"| `{module}` | " + " | ".join(cells) + " |")
    lines += ["", "## 산정 기준", "",
              "- 테스트 분야는 각 하위 검사의 통과율을 동일 비중으로 평균합니다. 대량의 vectors가 다른 검증을 압도하지 않도록 분야별 가중치를 고정했습니다.",
              "- Code coverage는 동일한 RTL source point를 ASIC ISA/ACT, mixed instruction stream, 실제 JTAG platform 및 SRAM/PMP/divider/주변장치/DM 단위 모델에서 합쳐 계산합니다. 인스턴스별 원본 통계와 미실행 줄 번호는 검증 증거 JSON에 별도로 보관합니다.",
              "- 의도된 misaligned trap 정책과 상충하는 upstream XFAIL은 별도로 기록합니다. Bounded 형식 검증에는 명시된 깊이가 적용되며 귀납 증명에는 명시된 초기 상태·프로토콜 가정이 적용됩니다. 종료되지 않은 증명은 미완료로 계산합니다.",
              "- 점수는 이 프로젝트의 검증 범위와 진행도를 비교하기 위한 지표입니다. 실제 silicon sign-off에는 별도의 물리 및 타이밍 검증이 필요합니다.", ""]
    return "\n".join(lines)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--markdown", type=Path)
    args = parser.parse_args()
    manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
    score = calculate(manifest)
    text = json.dumps(score, indent=2, ensure_ascii=False) + "\n"
    if args.output:
        args.output.write_text(text, encoding="utf-8")
    else:
        print(text, end="")
    if args.markdown:
        args.markdown.write_text(markdown(score, manifest), encoding="utf-8")

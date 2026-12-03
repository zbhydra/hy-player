#!/usr/bin/env python3
"""Check performance budget references in the five G-T6 research documents."""

import argparse
import re
import runpy
import sys
from decimal import Decimal
from pathlib import Path


DOMAINS = (
    "02-formats-codecs.md",
    "06-player-ui-gestures.md",
    "07-media-library-files.md",
    "09-cast-background-pip.md",
    "10-app-shell-adaptive.md",
)
PB_ID = r"PB-[A-Z]+-[0-9]{2}"
PB_REFERENCE = r"(?<![A-Za-z0-9_-])PB-[A-Z]+-[0-9]+(?![A-Za-z0-9_-])"
REFERENCE = re.compile(
    rf"(?P<ids>{PB_REFERENCE}(?:\s*/\s*{PB_REFERENCE})*)"
    r"(?:\s*[（(](?P<excerpt>[^（）()]*)[）)])?"
)
TIER_START = re.compile(r"[TGF]\s*(?=[<>=≤≥+\-0-9])")
TIER_IN_TEXT = re.compile(r"(?:^|\s)[TGF]\s*(?=[<>=≤≥+\-0-9])")
TIER_SPLIT = re.compile(r"\s*/\s*(?=[TGF]\s*[<>=≤≥+\-0-9])")
MEASURE_SPLIT = re.compile(r"\s*[/，、,]\s*(?=[<>=≤≥+\-0-9])")
MEASURE = re.compile(
    r"\s*(?P<operator><=|>=|[<>=≤≥])?\s*(?P<value>[+\-]?\d+(?:\.\d+)?)"
    r"\s*(?P<unit>ms/帧|MB/s|µs|μs|us|ms|min|s|MiB|MB|Mbps|fps|%|W)?\s*"
)
TIME_SCALE = {"µs": Decimal("0.001"), "μs": Decimal("0.001"), "us": Decimal("0.001"),
              "ms": Decimal(1), "s": Decimal(1000), "min": Decimal(60000)}
OPERATORS = {"≤": "<=", "≥": ">="}


def load_budgets(markdown, path):
    lines = markdown["read_lines"](path)
    table = list(markdown["rows"](markdown["section"](lines, "3.3", 3)))
    if not table or table[0][1] != ["ID", "场景", "指标", "T", "G", "F", "测量", "功能 ID"]:
        raise ValueError(f"{path.name} §3.3 缺少预算表头")
    budgets = {}
    for line, cells in table[2:]:
        budget_id = markdown["plain"](cells[0])
        if len(cells) != 8 or not re.fullmatch(PB_ID, budget_id) or budget_id in budgets:
            raise ValueError(f"{path.name}:{line} 预算 ID 重复或预算表行无效")
        budgets[budget_id] = (line, cells[2], dict(zip("TGF", map(markdown["plain"], cells[3:6]))))
    if not budgets:
        raise ValueError(f"{path.name} §3.3 未找到预算")
    return budgets


def quantity(measure, unit):
    value = Decimal(measure["value"])
    operator = OPERATORS.get(measure["operator"], measure["operator"])
    if unit in TIME_SCALE:
        return "ms", value * TIME_SCALE[unit], operator
    return unit, value, operator


def check_numbers(raw, budget_id, budget, location, errors):
    if not TIER_START.match(raw):
        return 0
    fields = TIER_SPLIT.split(raw)
    tiers = [field[0] for field in fields]
    measures = [MEASURE.fullmatch(field[1:]) for field in fields]
    if len(tiers) != len(set(tiers)) or any(measure is None for measure in measures):
        errors.append(f"{location} {budget_id} 的 T/G/F 数值写法无法核对")
        return 0
    default_unit = measures[-1]["unit"]
    comparisons = 0
    for tier, measure in zip(tiers, measures):
        unit = measure["unit"] or default_unit
        spec = budget[2][tier]
        candidates = [MEASURE.fullmatch(field) for field in MEASURE_SPLIT.split(spec)]
        expected = []
        if unit and all(candidate is not None and candidate["unit"] for candidate in candidates):
            actual = quantity(measure, unit)
            expected = [quantity(candidate, candidate["unit"]) for candidate in candidates]
            expected = [candidate for candidate in expected if candidate[0] == actual[0]]
        if len(expected) != 1:
            errors.append(f"{location} {budget_id} {tier} 无法对应 92-performance.md:{budget[0]} 的单一分量")
            continue
        comparisons += 1
        _, target, operator = expected[0]
        if actual[1] != target or actual[2] != operator:
            errors.append(
                f"{location} {budget_id} {tier} {measure[0].strip()} 与 92-performance.md:{budget[0]} 的 {spec} 不一致"
            )
    return comparisons


def check_domain(markdown, path, budgets, errors):
    references = comparisons = 0
    fence = None
    for line, raw in markdown["read_lines"](path):
        marker = re.match(r"^\s*(\x60{3,}|~{3,})", raw)
        if marker:
            if fence is None:
                fence = marker[1][0]
            elif fence == marker[1][0]:
                fence = None
            continue
        if fence is not None:
            continue
        for reference in REFERENCE.finditer(markdown["plain"](raw)):
            ids = re.findall(PB_REFERENCE, reference["ids"])
            location = f"{path.name}:{line}"
            references += len(ids)
            missing = [budget_id for budget_id in ids if budget_id not in budgets]
            errors.extend(f"{location} 未知预算 ID {budget_id}" for budget_id in missing)
            excerpt = reference["excerpt"]
            if missing or not excerpt:
                continue
            if len(ids) == 1:
                comparisons += check_numbers(excerpt.strip(), ids[0], budgets[ids[0]], location, errors)
                continue
            if not TIER_IN_TEXT.search(excerpt):
                continue
            # Match labels such as 关键帧 and 精确 to the adjacent IDs' metric names.
            parts = re.split(r"[；;]", excerpt)
            labels = [part.strip().partition(" ") for part in parts]
            if len(labels) != len(ids) or any(not separator or label not in budgets[budget_id][1]
                                            for budget_id, (label, separator, _) in zip(ids, labels)):
                errors.append(f"{location} 多个预算 ID 的 T/G/F 摘录缺少可对应的指标")
                continue
            for budget_id, (_, _, numbers) in zip(ids, labels):
                comparisons += check_numbers(numbers.strip(), budget_id, budgets[budget_id], location, errors)
    return references, comparisons


def main():
    parser = argparse.ArgumentParser(description="核对 G-T6 域文档的预算 ID 和明确摘录的 T/G/F 数值。")
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1],
                        help="仓库根目录。默认使用脚本所在仓库。")
    parser.add_argument("--research", type=Path, help="另行指定研究文档目录，可用于核对候选。")
    args = parser.parse_args()
    repo = args.repo.resolve()
    research = (args.research or repo / "docs/research").resolve()
    errors = []
    try:
        markdown = runpy.run_path(str(repo / "scripts/validate_evidence.py"))
        budgets = load_budgets(markdown, research / "92-performance.md")
        references = comparisons = 0
        for name in DOMAINS:
            count, compared = check_domain(markdown, research / name, budgets, errors)
            references += count
            comparisons += compared
        print(f"核对 {len(budgets)} 项权威预算、{references} 处引用、{comparisons} 个明确摘录的数值。")
    except (OSError, UnicodeError, ValueError) as error:
        errors.append(str(error))
    for error in errors:
        print(error, file=sys.stderr)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")
    sys.exit(main())

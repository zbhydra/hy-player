#!/usr/bin/env python3
"""Validate ROADMAP and test evidence with Python 3.11+.

Use --json for the generated feature and case catalog, and --m1-a to check
release readiness. Add --build-id to match evidence to a specific build.
Supply archived evidence via --evidence-dir. Device profiles use the
ROADMAP DEV aliases as deviceId or the parent directory name.

For TC-T14-001 through -003, --m1-a reads hash-verified result.json files.
Each file records caseId, buildId, deviceId, asset (id and sha256),
networkProfile, startedAt with a time zone, and samples with elapsedMs.
Soak samples record crashes, freezes, anrs and stable/end pssKiB.
Seek samples record mode, targetMs, confirmed, and observed positionMs,
frameDurationMs and latencyMs when confirmed. The run records its source.
Track samples record kind, beforeTrack, targetTrack, afterTrack, confirmed,
latencyMs when confirmed, audioGapMs and doubleAudio.
"""

import argparse
import hashlib
import json
import math
import re
import sys
from collections import Counter, defaultdict
from datetime import datetime, timezone
from decimal import Decimal, DecimalException
from itertools import combinations
from pathlib import Path
from urllib.parse import unquote


ROOT = Path(__file__).resolve().parents[1]
ROADMAP = ROOT / "docs/ROADMAP.md"
RESEARCH = ROOT / "docs/research"
INVENTORY = RESEARCH / "00-feature-inventory.md"
MATRIX = RESEARCH / "94-test-matrix.md"
GATES = ROOT / "docs/GATES.md"
REPORTS = ROOT / "docs/evidence"
LEVELS = "EDC"
FEATURE_ID = re.compile(r"\b[A-Z]-[0-9]{2}\b")
CASE_ID = re.compile(r"\bTC-(?:[A-Z][0-9]{2}|GRP-[A-Z0-9-]+)-[0-9]{3}(?:-?[EDC])?\b")
HEADING = re.compile(r"^(#{1,6})\s+(.*)")
DOMAIN_FIELD = re.compile(r"^\s*-\s+\*\*验收等级\*\*[:：]\s*(.+)")
LEVEL_TOKEN = re.compile(r"(?<![A-Za-z0-9_.-])[EDC](?![A-Za-z0-9_.-])")
D_PENDING = re.compile(r"\bD\b(?:/C)?\s*(?:子能力)?(?:[（(][^）)]*[）)])?\s*(?:未验收|未签收|NOT_ACCEPTED|OPEN)")
REPORT_NAME = re.compile(r"\b[\w-]+\.md\b")
REPORT_PATH = re.compile(r"(?<![\w./])(?:docs/)?evidence/[\w./-]+\.md\b")
LINK = re.compile(r"\]\(([^)\s]+)\)")
SHA256 = re.compile(r"[a-fA-F0-9]{64}")
DEVICE_ID = re.compile(r"DEV-[0-9]{2}")
RAW_DEVICE_ARTIFACTS = {"log", "trace", "perfdata", "video", "report"}
T14_MEASURED_CASES = {"TC-T14-001", "TC-T14-002", "TC-T14-003"}
T14_SEEK_SOURCES = {"SRC-01": "local", "SRC-22": "http", "SRC-20": "hls"}
T14_SWITCH_ASSETS = {"SRC-27": {"audio": 2, "subtitle": 2},
                     "SRC-07": {"subtitle": 1}, "SRC-08": {"audio": 2}}
MINUTE_US = 60 * 1_000_000
HALF_HOUR_US = 30 * MINUTE_US
SOAK_SAMPLE_WINDOW_US = HALF_HOUR_US + MINUTE_US

# 94 §11.5 requires local devices for measurements or physical interactions.
# The C part of an HDR case may still cover capability probing and fallback.
LOCAL_DEVICE_CASES = {
    "TC-K22-001": "D", "TC-K23-001": "D", "TC-K34-001": "D",
    "TC-K17-001": "C", "TC-N03-001C": "DC",
    "TC-K05-001": "D", "TC-K06-001": "D", "TC-K16-001": "D", "TC-K33-001": "D",
    "TC-N09-003": "D", "TC-N13-001": "D",
    "TC-A05-001": "D", "TC-A05-002": "D", "TC-A05-003": "D",
    "TC-A06-001": "D", "TC-A08-001": "D", "TC-A10-001": "D",
    "TC-A11-001": "DC", "TC-A13-001D": "D", "TC-P04-001": "D",
    "TC-C03-001D": "D", "TC-C05-001": "D", "TC-C06-001": "D",
    "TC-C07-001": "D", "TC-C08-001D": "D", "TC-C11-001D": "D", "TC-C13-001": "DC",
    "TC-G22-002": "D", "TC-G23-001": "D", "TC-C17-001": "D", "TC-C18-001": "D",
}


def source(path, line=None):
    path = path.resolve()
    name = path.relative_to(ROOT).as_posix() if path.is_relative_to(ROOT) else path.as_posix()
    return name if line is None else f"{name}:{line}"


def read_lines(path):
    return list(enumerate(path.read_text(encoding="utf-8-sig").splitlines(), 1))


def section(lines, number, heading_level):
    selected = []
    for line, raw in lines:
        heading = HEADING.match(raw)
        if heading and len(heading[1]) <= heading_level:
            if selected:
                break
            if len(heading[1]) == heading_level and heading[2].startswith(number + " "):
                selected.append((line, raw))
        elif selected:
            selected.append((line, raw))
    return selected


def rows(lines):
    fenced = False
    for line, raw in lines:
        raw = raw.strip()
        if raw.startswith("```") or raw.startswith("~~~"):
            fenced = not fenced
        if not fenced and raw.startswith("|") and raw.endswith("|"):
            yield line, [cell.strip() for cell in re.split(r"(?<!\\)\|", raw[1:-1])]


def plain(markdown):
    return markdown.replace("`", "").replace("**", "").strip()


def milestone_bucket(milestone):
    override = re.search(r"统计计入\s*(M[\w./-]+)", milestone)
    if override:
        return override[1]
    return re.split(r"[（(\s]", milestone, maxsplit=1)[0]


def feature_table(path, lines, roadmap, errors):
    features = {}
    for line, cells in rows(lines):
        if cells[0] == "ID" or cells[0].startswith(("---", "OUT-")):
            continue
        if not FEATURE_ID.fullmatch(cells[0]) or len(cells) != (8 if roadmap else 7):
            if roadmap or cells[0].startswith(tuple(prefix + "-" for prefix in "KPSAGLNCVXT")):
                errors.append(f"{source(path, line)} 功能 ID 或列数无效（{cells[0]}）")
            continue
        feature_id, name, priority, milestone, level = cells[:5]
        location = source(path, line)
        primary = re.fullmatch(r"([EDC])(?:[（(].+[）)])?", plain(level))
        domain = re.search(r"\(research/([^)/]+\.md)(?:#[^)]*)?\)", cells[6]) if roadmap else None
        if not primary or priority not in {"P0", "P1", "P2"}:
            errors.append(f"{location} {feature_id} 的主等级或优先级无效")
        if feature_id in features:
            errors.append(f"{location} 功能 ID {feature_id} 重复定义，首条见 {features[feature_id]['source']}")
            continue
        features[feature_id] = {
            "id": feature_id,
            "name": name,
            "priority": priority,
            "milestone": milestone,
            "primaryLevel": primary[1] if primary else None,
            "source": location,
            "domain": (domain[1] if domain else None) if roadmap else cells[5],
            "notes": cells[-1],
        }
        if roadmap:
            status = plain(cells[5])
            features[feature_id]["roadmapStatus"] = status
            if status not in {"[ ]", "[~]", "[x]", "[!]", "[-]"} or (status == "[-]" and priority == "P0"):
                errors.append(f"{location} {feature_id} 的进度标记 {status} 无效")
    return features


def domain_levels(path, errors):
    grades = {}
    feature_id = None
    heading_depth = 0
    for line, raw in read_lines(path):
        heading = HEADING.match(raw)
        if heading and len(heading[1]) <= heading_depth:
            feature_id = None
        if heading:
            name = re.match(r"(?:[0-9]+(?:\.[0-9]+)*\.?\s+)?([A-Z]-[0-9]{2})\b", heading[2])
            if name:
                feature_id = name[1]
                heading_depth = len(heading[1])
        grade = DOMAIN_FIELD.match(raw)
        if not (feature_id and grade):
            continue
        location = source(path, line)
        if feature_id in grades:
            errors.append(f"{location} {feature_id} 有多个验收等级字段，首条见 {grades[feature_id][1]}")
            continue
        # A level attached to a different feature ID describes that feature.
        field = re.sub(r"\b[A-Z]-[0-9]{2}\s*[（(][EDC]\b[^）)]*[）)]", "", plain(grade[1]))
        levels = LEVEL_TOKEN.findall(field)
        if not re.match(r"^[EDC](?![A-Za-z0-9_.-])", field):
            errors.append(f"{location} {feature_id} 的验收等级缺主等级")
        grades[feature_id] = (list(dict.fromkeys(levels)), location)
    return grades


def load_features(roadmap, errors):
    scope = section(roadmap, "4.", 2)
    scope = scope[:next((index for index, (_, line) in enumerate(scope)
                        if line.startswith("### 4.20 ")), len(scope))]
    features = feature_table(ROADMAP, scope, True, errors)
    inventory = feature_table(INVENTORY, read_lines(INVENTORY), False, errors)
    for feature_id in sorted(features.keys() ^ inventory.keys()):
        existing = features.get(feature_id) or inventory[feature_id]
        missing = INVENTORY if feature_id in features else ROADMAP
        errors.append(f"{existing['source']} {feature_id} 缺少 {source(missing)} 对应行")
    for feature_id, feature in features.items():
        original = inventory.get(feature_id)
        if original:
            for field in ("priority", "milestone", "primaryLevel", "domain"):
                if feature[field] != original[field]:
                    errors.append(f"{feature['source']} {feature_id} 的 {field} 与 {original['source']} 不一致")
    stats = {cells[0]: cells[1] for _, cells in rows(section(roadmap, "4.21", 3))}
    actual_counts = {
        "优先级": Counter(item["priority"] for item in features.values()),
        "验收等级": Counter(item["primaryLevel"] for item in features.values()),
        "目标里程碑": Counter(milestone_bucket(item["milestone"]) for item in features.values()),
        "域计数": Counter(key[0] for key in features),
    }
    if stats.get("功能总数") != str(len(features)):
        errors.append(f"{source(ROADMAP)} §4.21 的功能总数与功能表不一致（{len(features)}）")
    for label, actual in actual_counts.items():
        declared = dict((key, int(count)) for key, count in re.findall(r"([\w./-]+)\s+([0-9]+)", stats.get(label, "")))
        if actual != declared:
            errors.append(f"{source(ROADMAP)} §4.21 的{label}与功能表不一致（{dict(actual)}）")
    for prefix, count in actual_counts["域计数"].items():
        expected = {f"{prefix}-{number:02d}" for number in range(1, count + 1)}
        actual = {feature_id for feature_id in features if feature_id.startswith(prefix + "-")}
        if expected != actual:
            errors.append(f"{source(ROADMAP)} {prefix} 类功能 ID 不连续（缺 {'、'.join(sorted(expected - actual))}）")
    return features


def expected_text(value):
    return " ".join(plain(value).split()) if isinstance(value, str) else ""


def load_cases(matrix, features, errors):
    cases = {}
    inside_case_table = False
    previous_line = 0
    for line, cells in rows(matrix):
        if line != previous_line + 1:
            inside_case_table = False
        previous_line = line
        if cells[:2] == ["用例", "功能 ID"]:
            inside_case_table = True
            continue
        if not inside_case_table or cells[0].startswith("---"):
            continue
        case_id = plain(cells[0])
        location = source(MATRIX, line)
        if not CASE_ID.fullmatch(case_id) or len(cells) not in {4, 5}:
            errors.append(f"{location} 用例 ID 或列数无效（{case_id}）")
            continue
        feature_ids = plain(cells[1]).split("/")
        unknown = set(feature_ids) - features.keys()
        if unknown or len(feature_ids) != len(set(feature_ids)):
            errors.append(f"{location} {case_id} 的功能 ID 无效或重复（{cells[1]}）")
        implied = re.match(r"TC-([A-Z])([0-9]{2})-", case_id)
        if implied and f"{implied[1]}-{implied[2]}" not in feature_ids:
            errors.append(f"{location} {case_id} 缺少编号对应的功能 ID")
        level_field = plain(cells[-1]).removesuffix(" 未验收")
        levels = level_field.split("/")
        if not all(len(level) == 1 and level in LEVELS for level in levels) or len(set(levels)) != len(levels):
            errors.append(f"{location} {case_id} 的验收等级无效（{cells[-1]}）")
        if case_id[-1] in LEVELS and case_id[-1] not in levels:
            errors.append(f"{location} {case_id} 的后缀与验收等级不一致")
        expected = cells[-2]
        if expected_text(expected).lower() in {"", "—", "-", "tbd", "n/a", "待补", "待填写"}:
            errors.append(f"{location} {case_id} 缺少 expected")
        if case_id in cases:
            earlier = cases[case_id]
            conflict = expected_text(expected) != expected_text(earlier["expected"])
            detail = "，expected 冲突" if conflict else ""
            errors.append(f"{location} 用例 ID {case_id} 重复定义{detail}，首条见 {earlier['source']}")
            continue
        local_levels = LOCAL_DEVICE_CASES.get(case_id, "")
        if {"T-13", "T-14"}.intersection(feature_ids):
            local_levels += "D"
        cases[case_id] = {
            "caseId": case_id,
            "featureIds": feature_ids,
            "levels": levels,
            "localDeviceLevels": [level for level in levels if level and level in local_levels],
            "expected": expected,
            "steps": cells[2] if len(cells) == 5 else None,
            "source": location,
        }
    for feature_id in sorted(features.keys() - {key for case in cases.values() for key in case["featureIds"]}):
        errors.append(f"{features[feature_id]['source']} {feature_id} 缺少测试矩阵用例")
    return cases


def attach_domain_levels(features, cases, errors):
    domain_names = {feature["domain"] for feature in features.values()} | {"13-testing-accessibility-i18n.md"}
    domains = {}
    for name in sorted(name for name in domain_names if name):
        path = RESEARCH / name
        if path.is_file():
            domains[name] = domain_levels(path, errors)
        else:
            errors.append(f"{source(path)} 缺少域文档")
    for feature_id, feature in features.items():
        domain = feature["domain"]
        grade = domains.get(domain, {}).get(feature_id)
        if not grade and domain == MATRIX.name:
            # 94 defines execution cases for T-14/T-15, whose grading fields are in 13.
            grade = domains.get("13-testing-accessibility-i18n.md", {}).get(feature_id)
        if not grade and domain == "93-security-threat-model.md":
            # 93's levels for X-13/X-14 are applied in 94 §10.7.
            case = cases.get("TC-" + feature_id.replace("-", "") + "-001")
            if case:
                grade = (case["levels"], case["source"])
        if not grade or not grade[0]:
            errors.append(f"{feature['source']} {feature_id} 缺少域文档的验收等级")
            feature["levels"] = []
            continue
        feature["levels"], feature["levelSource"] = grade
        if feature["levels"][0] != feature["primaryLevel"]:
            errors.append(f"{feature['source']} {feature_id} 的主等级与 {feature['levelSource']} 不一致")


def evidence_references(roadmap, features, errors):
    reports = {path.name: path for path in sorted(REPORTS.glob("*.md"))}
    short_reports = defaultdict(set)
    for name, path in reports.items():
        short_name = name.split("-", 1)[0]
        if re.fullmatch(r"F[0-9]+(?:F[0-9]+)?[a-z]?", short_name):
            short_reports[short_name].add(source(path))

    def references(text, location):
        found = set()
        for ref in REPORT_PATH.findall(text):
            path = ROOT / "docs" / ref.removeprefix("docs/")
            if path.is_file() and path.resolve().is_relative_to(REPORTS):
                found.add(source(path))
            else:
                errors.append(f"{location} 证据报告不存在（{ref}）")
        found.update(source(reports[name]) for name in REPORT_NAME.findall(text) if name in reports)
        for short_name in re.findall(r"\bF[0-9]+(?:F[0-9]+)?[a-z]?", text):
            found.update(short_reports.get(short_name, ()))
        return found

    history = defaultdict(set)
    for line, cells in rows(section(roadmap, "7.", 2)):
        if len(cells) != 5 or not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", cells[0]):
            continue
        refs = references(cells[-1], source(ROADMAP, line))
        for feature_id in FEATURE_ID.findall(cells[1]):
            history[feature_id].update(refs)
    for path in reports.values():
        lines = read_lines(path)
        for feature_id in FEATURE_ID.findall(lines[0][1]) if lines else []:
            history[feature_id].add(source(path))
        for line, text in lines:
            for ref in LINK.findall(text):
                target = unquote(ref.split("#", 1)[0])
                if target.startswith(("artifacts/", "screenshots/", "logs/")):
                    if not (path.parent / target).exists():
                        errors.append(f"{source(path, line)} 附件不存在（{target}）")
    for feature in features.values():
        refs = references(feature["notes"], feature["source"])
        if feature["roadmapStatus"] != "[ ]":
            refs.update(history[feature["id"]])
        feature["reports"] = sorted(refs)
        feature["reviewedScope"] = feature["roadmapStatus"] == "[~]" and bool(
            refs or re.search(r"复核|PASS(?:_WITH_NOTES)?|E\s*通过", feature["notes"])
        )
    return references


def load_groups(roadmap, matrix, features, references, errors):
    definitions = {}
    for line, cells in rows(section(roadmap, "5.", 2)):
        if len(cells) == 6 and cells[0].isdigit():
            group_id = int(cells[0])
            identifiers = FEATURE_ID.findall(cells[2])
            if group_id in definitions or not identifiers or len(identifiers) != len(set(identifiers)):
                errors.append(f"{source(ROADMAP, line)} 验收组 {group_id} 重复或功能 ID 有误")
            definitions[group_id] = (identifiers, LEVEL_TOKEN.findall(cells[3]))
    p0 = {item["id"] for item in features.values() if item["priority"] == "P0"}
    covered = {feature_id for ids, _ in definitions.values() for feature_id in ids}
    if covered != p0:
        for difference, label in ((p0 - covered, "缺少 P0"), (covered - p0, "含非 P0")):
            if difference:
                errors.append(f"{source(ROADMAP)} §5 验收组{label}功能 ID（{'、'.join(sorted(difference))}）")
    statuses = section(roadmap, "5.1", 3)
    section_reports = set()
    for line, raw in statuses:
        if raw.startswith(">"):
            section_reports.update(references(raw, source(ROADMAP, line)))
    suites = {}
    for line, cells in rows(section(matrix, "12.4", 3)):
        if len(cells) == 4 and cells[0].isdigit():
            group_id = int(cells[0])
            if group_id in suites:
                errors.append(f"{source(MATRIX, line)} 验收组 {group_id} 重复映射")
            suites[group_id] = cells[3]
    groups = {}
    for line, cells in rows(statuses):
        if len(cells) != 4 or not cells[0].isdigit():
            continue
        group_id = int(cells[0])
        location = source(ROADMAP, line)
        if group_id in groups or group_id not in definitions:
            errors.append(f"{location} 验收组 {group_id} 重复或缺少定义")
            continue
        identifiers, levels = definitions[group_id]
        levels = set(levels) | {level for key in identifiers for level in features.get(key, {}).get("levels", [])
                               if level != "E"}
        state = plain(cells[2])
        if state == "[x]" and levels != {"E"}:
            errors.append(f"{location} 第 {group_id} 组含 D/C，M1-C 标记须为 E 子范围")
        groups[group_id] = {
            "groupId": group_id,
            "name": cells[1],
            "featureIds": identifiers,
            "levels": [level for level in LEVELS if level in levels],
            "reportedEStatus": state,
            "notes": cells[3],
            "suite": suites.get(group_id),
            "sectionReports": sorted(section_reports),
            "source": location,
        }
    if definitions.keys() != groups.keys() or definitions.keys() != suites.keys():
        errors.append("ROADMAP §5、§5.1 与 94 §12.4 的验收组 ID 不一致")
    if sorted(definitions) != list(range(1, len(definitions) + 1)) or not definitions:
        errors.append("ROADMAP §5 的验收组 ID 不连续")
    return groups


def nonempty_text(value):
    return isinstance(value, str) and value.strip().lower() not in {"", "…", "...", "tbd", "unknown", "未定"}


def read_object(path, errors):
    try:
        value = json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, UnicodeError, json.JSONDecodeError) as error:
        errors.append(f"{source(path)} 读取 JSON 失败（{error}）")
        return None
    if not isinstance(value, dict):
        errors.append(f"{source(path)} JSON 根节点须为对象")
        return None
    return value


def object_field(record, field):
    value = record.get(field)
    return value if isinstance(value, dict) else {}


def valid_sha256(value):
    return isinstance(value, str) and bool(SHA256.fullmatch(value))


def verify_artifacts(artifacts, manifest, evidence_dir, missing):
    local = []
    external = False
    if not isinstance(artifacts, list) or not artifacts:
        missing.append("缺少 artifacts")
        return local, external
    for artifact in artifacts:
        if not isinstance(artifact, dict) or not valid_sha256(artifact.get("sha256")):
            missing.append("附件缺少有效的 SHA-256")
            continue
        artifact_type = artifact.get("type")
        if not nonempty_text(artifact_type):
            missing.append("附件缺少 type")
            continue
        name = artifact.get("path") or artifact.get("uri")
        if not nonempty_text(name):
            missing.append("附件缺少 path 或 URI")
            continue
        if re.match(r"^[a-z][a-z0-9+.-]+://", name, flags=re.I):
            external = True
            continue
        path = Path(name)
        candidates = ((manifest.parent / path, evidence_dir), (ROOT / path, ROOT))
        resolved = next((item.resolve() for item, base in candidates
                         if not path.is_absolute() and not path.drive and item.resolve().is_relative_to(base)
                         and item.is_file()), None)
        if not resolved:
            missing.append(f"附件路径无效或文件不存在（{name}）")
            continue
        try:
            with resolved.open("rb") as handle:
                digest = hashlib.file_digest(handle, "sha256").hexdigest()
        except OSError as error:
            missing.append(f"附件读取失败（{source(resolved)}，{error.strerror}）")
            continue
        if digest != artifact["sha256"].lower():
            missing.append(f"附件 SHA-256 不一致（{source(resolved)}）")
            continue
        local.append((resolved, artifact_type, digest))
    return local, external


def contains_e_claim(value):
    if isinstance(value, dict):
        return any((key in {"hardwareDecode", "hdr", "powerPass"} and item is True)
                   or contains_e_claim(item) for key, item in value.items())
    if isinstance(value, list):
        return any(contains_e_claim(item) for item in value)
    return False


def observed_assertions(assertions):
    if not isinstance(assertions, list) or not assertions:
        return False
    for item in assertions:
        if not isinstance(item, dict) or item.get("passed") is not True:
            return False
        if item.get("status") in ("FAIL", "BLOCKED", "NOT_VERIFIED", "NOT_ACCEPTED"):
            return False
    return True


def device_sources(matrix, errors):
    aliases = {}
    for _, cells in rows(section(matrix, "2.1", 3)):
        if len(cells) >= 3 and DEVICE_ID.fullmatch(cells[0]):
            aliases[cells[0]] = "emulator" if "模拟器" in cells[1] else "physical"
    if "emulator" not in aliases.values():
        errors.append(f"{source(MATRIX)} §2.1 缺少模拟器设备档")
    return aliases


def check_device_alias(path, record, device, known_sources, problems):
    capture_dir = path.parent.name.upper()
    captured = re.match(r"[0-9]{8}-(DEV-[0-9]{2})-", capture_dir)
    values = (device.get("deviceId"), record.get("deviceId"), captured[1] if captured else capture_dir)
    aliases = {value.strip().upper() for value in values
               if isinstance(value, str) and DEVICE_ID.fullmatch(value.strip().upper())}
    if len(aliases) > 1:
        problems.append(f"设备档别名冲突（{'、'.join(sorted(aliases))}）")
        return None
    alias = next(iter(aliases), None)
    source_kind = device.get("source")
    expected = known_sources.get(alias)
    if expected == "emulator" and source_kind != "emulator":
        problems.append(f"{alias} 是模拟器设备档，device.source 须为 emulator")
    if expected == "physical" and is_emulator(device):
        problems.append(f"{alias} 是真机设备档，device.source 须匹配真机")
    return alias


def is_emulator(device):
    model = device.get("productModel")
    return device.get("source") == "emulator" or bool(
        isinstance(model, str) and re.search(r"\b(?:emulator|simulator|AVD)\b", model, flags=re.I)
    )


def device_identity(device):
    fields = ("source", "deviceType", "productModel", "sdkApiVersion", "chipset")
    return {field: device.get(field) for field in fields
            if isinstance(device.get(field), str) or type(device.get(field)) is int}


def performance_data(value):
    observed = set()
    if isinstance(value, dict):
        for key, item in value.items():
            key = key.lower().replace("_", "")
            if type(item) in (int, float) and item >= 0:
                observed.update(percentile for percentile in ("p50", "p95") if percentile in key)
            if (key in ("samples", "samplecount") and type(item) is int and item >= 5) or (
                key == "samples" and isinstance(item, list) and len(item) >= 5
            ):
                observed.add("samples")
            observed.update(performance_data(item))
    elif isinstance(value, list):
        for item in value:
            observed.update(performance_data(item))
    return observed


def measured_number(value):
    try:
        return type(value) in (int, float, Decimal) and math.isfinite(value) and value >= 0
    except OverflowError:
        return False


def measured_count(value):
    return type(value) is int and value >= 0


def p95(values):
    return sorted(values)[(95 * len(values) + 99) // 100 - 1]


def elapsed_microseconds(value):
    # Normalize clock offsets to microseconds after trimming nanosecond noise.
    nanoseconds = round(Decimal(value) * 1_000_000)
    return (nanoseconds + 500) // 1000


def t14_soak(data, samples, elapsed):
    start = elapsed[0]
    end = len(samples) - 1
    if "soakEndElapsedMs" in data:
        marker = data["soakEndElapsedMs"]
        when = elapsed_microseconds(marker) if measured_number(marker) else None
        if when not in elapsed:
            raise ValueError("soakEndElapsedMs 须对应实际结束样本")
        end = elapsed.index(when)
    duration = elapsed[end] - start
    if duration < 16 * HALF_HOUR_US:
        raise ValueError("需要连续 8 小时的原始长稳样本")
    # 94 §6.2 uses 30-minute checkpoints. 92 §13.1 samples a soak every 60 seconds.
    if any(elapsed[index + 1] - elapsed[index] > SOAK_SAMPLE_WINDOW_US for index in range(end)):
        raise ValueError("长稳相邻原始样本间隔须 ≤31 分钟")
    if any(not measured_count(sample.get(key)) or sample[key] != 0
           for sample in samples for key in ("crashes", "freezes", "anrs")):
        raise ValueError("每个长稳样本须记录崩溃、冻屏和 ANR 次数，且均为 0")
    baseline = next((index for index, when in enumerate(elapsed)
                     if HALF_HOUR_US <= when - start <= SOAK_SAMPLE_WINDOW_US), None)
    if baseline is None:
        raise ValueError("缺少 30 分钟稳定基线。请在第 30 至 31 分钟采样")
    for key, label in (("pssKiB", "PSS"), ("fdCount", "文件句柄"), ("threadCount", "线程")):
        if any(not measured_count(sample.get(key)) or sample[key] == 0 for sample in samples):
            raise ValueError(f"每个长稳样本须包含正数的{label}实测值")
    before, after = samples[baseline]["pssKiB"], samples[end]["pssKiB"]
    growth = max(0, after - before)
    if growth * 10 > before or growth > 50 * 1024:
        raise ValueError("PSS 增长须同时满足 ≤10% 和 ≤50 MiB")
    for key, label in (("fdCount", "文件句柄"), ("threadCount", "线程")):
        counts = [sample[key] for sample in samples[baseline:end + 1]]
        base_count = counts[0]
        if counts[-1] > base_count and all(right >= left for left, right in zip(counts, counts[1:])):
            raise ValueError(f"{label}计数在长稳期间持续增加")
        if not any(when - elapsed[end] <= 10 * MINUTE_US and sample[key] <= base_count
                   for when, sample in zip(elapsed[end:], samples[end:])):
            raise ValueError(f"{label}计数须在结束后 10 分钟内回到稳定基线")
    fields = ("elapsedMs", "crashes", "freezes", "anrs", "pssKiB", "fdCount", "threadCount")
    return {"durationMs": duration / 1000, "pssGrowthKiB": growth}, fields, end


def t14_seek(data, samples):
    source_kind = data.get("source")
    asset_id = data["asset"]["id"]
    if asset_id not in T14_SEEK_SOURCES or source_kind != T14_SEEK_SOURCES[asset_id]:
        raise ValueError("定位须使用与片源匹配的来源。SRC-01 为 local，SRC-22 为 http，SRC-20 为 hls")
    if data.get("engine") != "A":
        raise ValueError("M1-A 定位须记录实际播放引擎 engine=A")
    if len(samples) != 1000:
        raise ValueError("每轮需要 1000 次原始定位记录")
    modes = {"keyframe": [], "precise": []}
    for index, sample in enumerate(samples, 1):
        mode = sample.get("mode")
        if mode not in ("keyframe", "precise") or not measured_number(sample.get("targetMs")):
            raise ValueError(f"第 {index} 次定位缺少模式或有效目标时间")
        position, frame = sample.get("positionMs"), sample.get("frameDurationMs")
        if ((position is not None and not measured_number(position)) or
                (frame is not None and (not measured_number(frame) or frame == 0))):
            raise ValueError(f"第 {index} 次定位的呈现位置或帧时长无效")
        if sample["confirmed"]:
            if position is None or frame is None:
                raise ValueError(f"第 {index} 次定位缺少呈现位置或实测帧时长")
            if abs(position - sample["targetMs"]) <= frame:
                modes[mode].append(sample["latencyMs"])
    latencies = modes["keyframe"] + modes["precise"]
    if len(latencies) < 995:
        raise ValueError(f"定位成功 {len(latencies)}/1000，要求至少 995 次")
    if not all(modes.values()):
        raise ValueError("每种来源均须实测关键帧和精确定位")
    local = source_kind == "local"
    limit = 500 if local else 1500
    percentile = p95(latencies)
    if percentile > limit:
        raise ValueError(f"定位 P95 为 {percentile:g} ms，要求 ≤{limit} ms")
    # 92 §13.2 uses PB-SEEK-01/02 guardrails for the local subgroups.
    if local and (p95(modes["keyframe"]) > 200 or p95(modes["precise"]) > 350):
        raise ValueError("本地关键帧与精确定位须各有实测，P95 分别 ≤200 ms 和 ≤350 ms")
    fields = ("elapsedMs", "confirmed", "mode", "targetMs", "positionMs", "frameDurationMs", "latencyMs")
    return {"sampleCount": 1000, "successCount": len(latencies), "p95Ms": float(percentile)}, fields


def track_id(value):
    return measured_count(value) or nonempty_text(value)


def t14_switch(data, samples):
    asset_id = data["asset"]["id"]
    if asset_id not in T14_SWITCH_ASSETS:
        raise ValueError("切轨须使用 SRC-27、SRC-07 或 SRC-08")
    counts = object_field(data, "trackCounts")
    kinds = {"audio": [], "subtitle": [], "video": []}
    if any(not measured_count(counts.get(kind)) for kind in kinds):
        raise ValueError("trackCounts 须记录实测音轨、字幕轨和视频轨的数量")
    minimum = T14_SWITCH_ASSETS[asset_id]
    if any(counts[kind] < count for kind, count in minimum.items()):
        required = "、".join(f"{kind} ≥{count}" for kind, count in minimum.items())
        raise ValueError(f"{asset_id} 的实测轨道数须满足 {required}")
    switchable = {kind for kind in kinds if counts[kind] >= (1 if kind == "subtitle" else 2)}
    covered = set()
    if len(samples) != 100:
        raise ValueError("每轮需要 100 次原始切轨记录")
    for index, sample in enumerate(samples, 1):
        kind = sample.get("kind")
        before, target = sample.get("beforeTrack"), sample.get("targetTrack")
        if not isinstance(kind, str) or kind not in switchable:
            raise ValueError(f"第 {index} 次切轨须对应片源可切换的轨道类型")
        if (not all(map(track_id, (before, target))) or before == target or
                (kind != "subtitle" and "off" in (before, target))):
            raise ValueError(f"第 {index} 次切轨缺少轨道类型、原轨道或不同的目标轨道")
        if not measured_number(sample.get("audioGapMs")) or sample["audioGapMs"] > 300:
            raise ValueError(f"第 {index} 次切轨缺少音频断音实测值或超过 300 ms")
        if sample.get("doubleAudio") is not False:
            raise ValueError(f"第 {index} 次切轨须实测无双重音轨")
        after = sample.get("afterTrack")
        if after is not None and not track_id(after):
            raise ValueError(f"第 {index} 次切轨的实际轨道无效")
        if sample["confirmed"] and after == target:
            kinds[kind].append(sample["latencyMs"])
            if kind != "subtitle" or counts[kind] == 1 or "off" not in (before, target):
                covered.add(kind)
    if switchable - covered:
        absent = "、".join(sorted(switchable - covered))
        raise ValueError(f"{asset_id} 缺少已成功确认的切轨类型（{absent}）")
    latencies = [time for values in kinds.values() for time in values]
    if len(latencies) < 99:
        raise ValueError(f"切轨成功 {len(latencies)}/100，要求至少 99 次")
    percentile = p95(latencies)
    if percentile > 2000:
        raise ValueError(f"切轨 P95 为 {percentile:g} ms，要求 ≤2000 ms（PB-SOAK-03）")
    for kind, limit in (("audio", 300), ("subtitle", 100), ("video", 1500)):
        if kinds[kind] and p95(kinds[kind]) > limit:
            raise ValueError(f"{kind} 切轨 P95 为 {p95(kinds[kind]):g} ms，要求 ≤{limit} ms")
    fields = ("elapsedMs", "confirmed", "kind", "beforeTrack", "targetTrack", "afterTrack",
              "latencyMs", "audioGapMs", "doubleAudio")
    return {"sampleCount": 100, "successCount": len(latencies), "p95Ms": float(percentile)}, fields


def t14_measurements(artifact, digest, manifest, alias):
    raw = artifact.read_bytes()
    if hashlib.sha256(raw).hexdigest() != digest:
        raise ValueError("附件 SHA-256 在读取原始测量时不一致")
    try:
        data = json.loads(raw.decode("utf-8-sig"), parse_float=Decimal)
    except DecimalException as error:
        raise ValueError("result.json 含有超出记录范围的数字") from error
    if not isinstance(data, dict):
        raise ValueError("result.json 须为测量记录对象")
    for field in ("caseId", "buildId", "networkProfile"):
        if data.get(field) != manifest.get(field):
            raise ValueError(f"result.json 的 {field} 与 manifest 不一致")
    asset = object_field(data, "asset")
    expected_asset = manifest["asset"]
    if (asset.get("id") != expected_asset["id"] or not valid_sha256(asset.get("sha256")) or
            asset["sha256"].lower() != expected_asset["sha256"].lower()):
        raise ValueError("result.json 的片源 ID 或 SHA-256 与 manifest 不一致")
    device_id = data.get("deviceId")
    if not isinstance(device_id, str) or not DEVICE_ID.fullmatch(device_id) or (alias and device_id != alias):
        raise ValueError("result.json 的 deviceId 须匹配项目真机别名")
    try:
        started = datetime.fromisoformat(data["startedAt"].replace("Z", "+00:00"))
        if started.tzinfo is None:
            raise ValueError
        since_epoch = started - datetime(1970, 1, 1, tzinfo=timezone.utc)
        started_us = (since_epoch.days * 86400 + since_epoch.seconds) * 1_000_000 + since_epoch.microseconds
    except (AttributeError, KeyError, OverflowError, OSError, ValueError):
        raise ValueError("result.json 的 startedAt 须为含时区的 ISO 8601 时间") from None
    samples = data.get("samples")
    if not isinstance(samples, list) or not samples:
        raise ValueError("缺少原始 samples 列表")
    case_id = manifest["caseId"]
    elapsed = []
    for index, sample in enumerate(samples, 1):
        clock = sample.get("elapsedMs") if isinstance(sample, dict) else None
        if not measured_number(clock):
            raise ValueError(f"第 {index} 个样本缺少有效且递增的 elapsedMs")
        when = elapsed_microseconds(clock)
        if elapsed and when <= elapsed[-1]:
            raise ValueError(f"第 {index} 个样本缺少有效且递增的 elapsedMs")
        elapsed.append(when)
        if case_id != "TC-T14-001":
            if type(sample.get("confirmed")) is not bool:
                raise ValueError(f"第 {index} 个样本须记录布尔确认结果")
            latency = sample.get("latencyMs")
            if (sample["confirmed"] or latency is not None) and not measured_number(latency):
                raise ValueError(f"第 {index} 个样本缺少有效的实测 latencyMs")
            if latency is not None and latency > sample["elapsedMs"]:
                raise ValueError(f"第 {index} 个样本的 latencyMs 超过本轮已执行时长")
    digest_samples = samples
    if case_id == "TC-T14-001":
        metrics, fields, soak_end_index = t14_soak(data, samples, elapsed)
        digest_samples = samples[:soak_end_index + 1]
    elif case_id == "TC-T14-002":
        metrics, fields = t14_seek(data, samples)
    else:
        metrics, fields = t14_switch(data, samples)

    measurements = [[sample.get(field) for field in fields] for sample in digest_samples]
    start_offset = measurements[0][0]
    for row in measurements:
        row[0] = elapsed_microseconds(row[0] - start_offset)
    normalized = json.dumps(measurements, separators=(",", ":"),
                            default=lambda value: int(value) if value == int(value) else float(value))
    signature = hashlib.sha256(normalized.encode()).hexdigest()
    return {
        "artifact": source(artifact), "deviceId": device_id, "assetId": asset["id"], "sampleDigest": signature,
        "startedAtUs": started_us, "endedAtUs": started_us + elapsed[-1], **metrics,
    }


def check_manifest(path, directory, record, cases, feature_ids, build_id, errors, known_sources=None, check_t14=False):
    problems = []
    case_id, level, status = (record.get(field) for field in ("caseId", "level", "status"))
    case = cases.get(case_id) if isinstance(case_id, str) else None
    device = object_field(record, "device")
    if known_sources is None:
        known_sources = device_sources(read_lines(MATRIX), errors)
    alias = check_device_alias(path, record, device, known_sources, problems)
    result = object_field(record, "result")
    asset = object_field(record, "asset")
    case_record = object_field(record, "case")
    linked = record.get("featureIds")
    if not (isinstance(linked, list) and linked and all(isinstance(item, str) for item in linked)):
        linked = []
        problems.append("featureIds 须为非空功能 ID 列表")
    if len(set(linked)) != len(linked) or set(linked) - feature_ids:
        problems.append("featureIds 含未知或重复功能 ID")
    if record.get("schema") != "hyplayer-evidence/v1":
        problems.append("schema 须为 hyplayer-evidence/v1")
    if not case:
        problems.append("caseId 在 94 用例表中无定义")
    else:
        if case["featureIds"][0] not in linked or level not in case["levels"]:
            problems.append(f"featureIds 或 level 与 {case['source']} 不一致")
        if status == "PASS" or "expected" in case_record:
            if expected_text(case_record.get("expected")) != expected_text(case["expected"]):
                problems.append(f"case.expected 与 {case['source']} 冲突或缺失")
    if status not in ("PASS", "FAIL", "BLOCKED", "NOT_VERIFIED", "NOT_ACCEPTED"):
        problems.append("status 须为 PASS、FAIL、BLOCKED 或未验收")
    if level in ("D", "C") and is_emulator(device):
        problems.append("D/C 级证据须来自真机")
    if level == "E" and contains_e_claim(record):
        problems.append("E 级证据包含硬解、HDR 或功耗达标结论")
    artifacts, external = [], False
    if status == "PASS" or "artifacts" in record:
        artifacts, external = verify_artifacts(record.get("artifacts"), path, directory, problems)
    artifact_types = {kind for _, kind, _ in artifacts}
    performance = set()
    if status == "PASS":
        if case and device.get("source") == "cloud" and level in case["localDeviceLevels"]:
            problems.append(f"{case_id} 的 {level} 级验收需本地真机，见 94 §11.5")
        for field in ("buildId", "bundleVersion", "networkProfile", "executor", "reviewer", "date", "redactionVersion"):
            if not nonempty_text(record.get(field)):
                problems.append(f"PASS 缺少 {field}")
        if nonempty_text(record.get("date")):
            try:
                datetime.fromisoformat(record["date"].replace("Z", "+00:00"))
            except ValueError:
                problems.append("date 须为 ISO 8601 日期")
        if (device.get("source") not in ("emulator", "local", "cloud")
                or type(device.get("sdkApiVersion")) is not int
                or device["sdkApiVersion"] <= 0 or not nonempty_text(device.get("productModel"))):
            problems.append("device 缺少来源、型号或 API")
        if not nonempty_text(asset.get("id")) or not valid_sha256(asset.get("sha256")):
            problems.append("PASS 缺少片源 ID 或 SHA-256")
        if not observed_assertions(result.get("assertions")):
            problems.append("PASS 的每条实际断言须记录布尔值 passed=true")
        if level in ("D", "C"):
            if (device.get("source") not in ("local", "cloud") or not nonempty_text(device.get("chipset"))
                    or device.get("deviceType") not in ("phone", "tablet", "foldable", "2in1", "tv")):
                problems.append("D/C 级证据缺少真机来源、设备类型或芯片")
        if level == "D" and not external and not artifact_types.intersection(RAW_DEVICE_ARTIFACTS):
            problems.append("D 级证据缺少日志、录屏或原始报告")
        probe = record.get("probe")
        if level == "C" and not (nonempty_text(probe) or (isinstance(probe, (dict, list)) and probe)):
            problems.append("C 级证据缺少 probe 探测输出")
        if level == "D" and case and "T-13" in case["featureIds"]:
            performance.update(performance_data(record.get("metrics")))
            for artifact, _, _ in artifacts:
                if artifact.name == "result.json":
                    data = read_object(artifact, problems)
                    performance.update(performance_data(data))
    elif status == "FAIL" and not nonempty_text(record.get("buildId")):
        problems.append("FAIL 缺少 buildId")
    location = source(path)
    errors.extend(f"{location} {problem}" for problem in problems)
    verification = status
    if problems:
        verification = "INVALID"
    elif status == "PASS":
        if external:
            verification = "ARTIFACTS_UNVERIFIED"
        elif not build_id:
            verification = "BUILD_UNSPECIFIED"
        elif record["buildId"] != build_id:
            verification = "HISTORICAL"
    checked = {
        "source": location,
        "caseId": case_id if isinstance(case_id, str) else None,
        "featureIds": linked,
        "level": level if isinstance(level, str) else None,
        "recordedStatus": status if isinstance(status, str) else None,
        "verification": verification,
        "buildId": record.get("buildId") if isinstance(record.get("buildId"), str) else None,
        "device": device_identity(device),
        "deviceId": alias,
        "artifactTypes": sorted(artifact_types),
        "rawArtifactDigests": sorted({digest for _, kind, digest in artifacts if kind in RAW_DEVICE_ARTIFACTS}),
        "performanceFields": sorted(performance),
    }
    if check_t14 and verification == "PASS" and case_id in T14_MEASURED_CASES:
        runs = []
        issues = []
        for artifact, kind, digest in artifacts:
            if artifact.name == "result.json" and kind in RAW_DEVICE_ARTIFACTS:
                try:
                    runs.append(t14_measurements(artifact, digest, record, alias))
                except (OSError, UnicodeError, ValueError) as error:
                    issues.append(f"{source(artifact)} {error}")
        checked["t14Runs"] = runs
        checked["t14Issues"] = issues
        if not runs:
            checked["verification"] = "MEASUREMENTS_UNVERIFIED"
            if not issues:
                issues.append(f"{location} 缺少可校验的本地 result.json 原始样本")
    return checked


def evidence_manifests(directories, cases, features, build_id, errors, known_sources, check_t14=False):
    results = []
    seen = set()
    for directory in directories:
        for path in sorted(directory.rglob("manifest.json")):
            key = path.resolve()
            if key in seen:
                continue
            seen.add(key)
            record = read_object(path, errors)
            if record is not None:
                results.append(check_manifest(path, directory, record, cases, features.keys(), build_id,
                                              errors, known_sources, check_t14))
    return results


def collect_coverage(features, cases, manifests, errors):
    passed = defaultdict(list)
    for result in manifests:
        if result["verification"] == "PASS":
            passed[(result["caseId"], result["level"])].append(result)
    by_feature = defaultdict(list)
    for case in cases.values():
        case["verifiedLevels"] = [level for level in LEVELS if (case["caseId"], level) in passed]
        for key in case["featureIds"]:
            by_feature[key].append(case)
    for feature in features.values():
        feature_id = feature["id"]
        attached = by_feature[feature_id]
        declared = set(feature["levels"])
        declared.update(level for case in attached if case["featureIds"][0] == feature_id for level in case["levels"])
        required = [level for level in LEVELS if level in declared]
        feature["caseLevels"] = required
        feature["caseIds"] = [case["caseId"] for case in attached]
        feature["verifiedLevels"] = []
        feature["levelsWithoutCases"] = []
        for level in required:
            cases_at_level = [case for case in attached if level in case["levels"]]
            if not cases_at_level:
                feature["levelsWithoutCases"].append(level)
            elif all(any(feature_id in record["featureIds"] for record in passed[(case["caseId"], level)])
                     for case in cases_at_level):
                feature["verifiedLevels"].append(level)
        grade_passed = bool(required) and set(required) == set(feature["verifiedLevels"])
        feature["evidenceStatus"] = (
            "PASS" if grade_passed else "REVIEWED_SCOPE" if feature["reviewedScope"] else "NOT_PROVIDED"
        )
        if feature["roadmapStatus"] == "[x]" and not grade_passed:
            errors.append(f"{feature['source']} {feature_id} 标为 [x]，给定清单未提供对应等级和构建的可核对结果")
        if (feature["primaryLevel"] == "E" and "D" in feature["levels"] and "D" not in feature["verifiedLevels"]
                and not D_PENDING.search(plain(feature["notes"]))):
            errors.append(f"{feature['source']} {feature_id} 缺少 D 子能力未验收备注，等级见 {feature['levelSource']}")
    return passed


def device_profiles(roadmap, directories, errors, known_sources=None):
    if known_sources is None:
        known_sources = device_sources(read_lines(MATRIX), errors)
    expected = {}
    for _, cells in rows(section(roadmap, "3.6", 3)):
        if len(cells) >= 2 and re.match(r"DEV-[0-9]{2}\s", cells[0]):
            alias = cells[0].split()[0]
            expected_type = next((kind for name, kind in (("phone", "phone"), ("tablet", "tablet"),
                                  ("折叠", "foldable"), ("2in1", "2in1")) if name in cells[0]), None)
            api = re.search(r"\bAPI\s*([0-9]+(?:/[0-9]+)*)", cells[1])
            apis = [int(value) for value in api[1].split("/")] if api else []
            expected[alias] = (f"{cells[0]}（{cells[1]}）", expected_type, apis)
    accepted = defaultdict(list)
    for directory in directories:
        for path in sorted(directory.rglob("device.json")):
            record = read_object(path, errors)
            if record is None:
                continue
            device = {**record, **object_field(record, "deviceInfo")}
            alias_problems = []
            alias = check_device_alias(path, record, device, known_sources, alias_problems)
            if alias_problems:
                errors.extend(f"{source(path)} {problem}" for problem in alias_problems)
            if alias_problems or alias not in expected or is_emulator(device):
                continue
            display = object_field(device, "display")
            incomplete = [field for field in ("marketName", "productModel", "chipset", "abi")
                          if not nonempty_text(device.get(field))]
            _, expected_type, apis = expected[alias]
            if not nonempty_text(device.get("deviceType")) or (expected_type and device["deviceType"] != expected_type):
                incomplete.append(f"deviceType={expected_type}" if expected_type else "deviceType")
            if type(device.get("sdkApiVersion")) is not int or device["sdkApiVersion"] <= 0:
                incomplete.append("sdkApiVersion")
            elif apis and device["sdkApiVersion"] not in apis:
                incomplete.append("sdkApiVersion=" + "/".join(map(str, apis)))
            if type(device.get("ramGB")) not in (int, float) or device["ramGB"] <= 0:
                incomplete.append("ramGB")
            for field in ("width", "height", "refreshRate"):
                if type(display.get(field)) not in (int, float) or display[field] <= 0:
                    incomplete.append(f"display.{field}")
            if not isinstance(display.get("hdrFormats"), list):
                incomplete.append("display.hdrFormats")
            if not isinstance(device.get("decoderCapabilities"), (list, dict)):
                incomplete.append("decoderCapabilities")
            if device.get("source") != "local":
                incomplete.append("source=local")
            if incomplete:
                errors.append(f"{source(path)} {alias} 真机资料缺少 {'、'.join(incomplete)}")
            else:
                accepted[alias].append(device_identity(device))
    missing = [{"deviceId": alias, "requirement": requirement} for alias, (requirement, _, _) in expected.items()
               if alias not in accepted]
    return expected.keys(), accepted, missing


def profile_alias(result, devices):
    reported_alias = result["deviceId"]
    if reported_alias:
        return reported_alias if result["device"] in devices.get(reported_alias, ()) else None
    candidates = [alias for alias, profiles in devices.items() if result["device"] in profiles]
    return candidates[0] if len(candidates) == 1 else None


def independent_t14_rounds(case_id, runs):
    for left, right in combinations(runs, 2):
        if left["sampleDigest"] == right["sampleDigest"]:
            continue
        if left["deviceId"] != right["deviceId"]:
            return True
        if case_id != "TC-T14-001" and (left["endedAtUs"] <= right["startedAtUs"] or
                                      right["endedAtUs"] <= left["startedAtUs"]):
            return True
    return False


def missing_performance(cases, passed, expected_devices, devices, manifests=()):
    missing = []
    for case_id, case in cases.items():
        if "D" not in case["levels"] or not {"T-13", "T-14"}.intersection(case["featureIds"]):
            continue
        records = [(alias, result) for result in passed.get((case_id, "D"), ())
                   if (alias := profile_alias(result, devices)) and RAW_DEVICE_ARTIFACTS.intersection(result["artifactTypes"])]
        if "T-13" in case["featureIds"]:
            tested = {alias for alias, result in records if {"samples", "p50", "p95"} <= set(result["performanceFields"])
                      and {"trace", "perfdata"}.intersection(result["artifactTypes"])}
            untested = sorted(expected_devices - tested)
            if untested:
                missing.append({"caseId": case_id, "requirement": "每台至少 5 次、P50/P95 和原始 trace",
                                "missingDeviceIds": untested})
        elif case_id in T14_MEASURED_CASES:
            required_assets = {"TC-T14-002": T14_SEEK_SOURCES, "TC-T14-003": T14_SWITCH_ASSETS}.get(case_id, (None,))
            runs = [run for alias, result in records for run in result.get("t14Runs", ()) if run["deviceId"] == alias]
            pending = [asset_id for asset_id in required_assets if not independent_t14_rounds(
                case_id, [run for run in runs if asset_id is None or run["assetId"] == asset_id])]
            if pending:
                requirements = {
                    "TC-T14-001": "两台真机各 8 小时的长稳测量",
                    "TC-T14-002": "引擎 A 每个片源两轮真机测量，每轮 1000 次定位",
                    "TC-T14-003": "每个片源两轮真机测量，每轮 100 次切轨",
                }
                issues = [issue for result in manifests if result["caseId"] == case_id
                          for issue in result.get("t14Issues", ())]
                item = {"caseId": case_id, "requirement": requirements[case_id], "measurementIssues": issues}
                if pending != [None]:
                    item["missingAssetIds"] = pending
                missing.append(item)
        elif not records:
            missing.append({"caseId": case_id, "requirement": "真机原始结果"})
    return missing


def m1a_readiness(roadmap, gate_lines, directories, features, groups, cases, manifests, passed,
                  errors, build_id, known_sources):
    expected_devices, devices, missing_devices = device_profiles(roadmap, directories, errors, known_sources)
    covered = {key for group in groups.values() for key in group["featureIds"]}
    unresolved = {level: [] for level in LEVELS}
    missing_cases = {level: [] for level in LEVELS}
    for feature_id in sorted(covered.intersection(features)):
        feature = features[feature_id]
        for level in feature["caseLevels"]:
            if level not in feature["verifiedLevels"]:
                unresolved[level].append(feature_id)
            if level in feature["levelsWithoutCases"]:
                missing_cases[level].append(feature_id)
    checklist = []
    for number in ("3.5", "3.6", "3.7"):
        for line, raw in section(roadmap, number, 3):
            if raw.startswith("- [ ] "):
                checklist.append({"source": source(ROADMAP, line), "requirement": raw[6:]})
    gates = {}
    for line, cells in rows(gate_lines):
        if re.fullmatch(r"G-[ET][0-9]+", cells[0]) and len(cells) == 6 and "M1" in cells[4]:
            if plain(cells[-1]) != "CLOSED":
                gates[cells[0]] = source(GATES, line)
    pending_results = missing_performance(cases, passed, expected_devices, devices, manifests)
    failures = [record["source"] for record in manifests if build_id and record["buildId"] == build_id
                and record["verification"] == "FAIL" and covered.intersection(record["featureIds"])]
    blocked = (not build_id or missing_devices or any(unresolved.values()) or checklist or gates
               or pending_results or failures or errors)
    return {
        "status": "BLOCKED" if blocked else "READY",
        "needsBuildId": not build_id,
        "missingDeviceProfiles": missing_devices,
        "missingFeatureEvidence": unresolved,
        "missingCaseDefinitions": missing_cases,
        "missingPerformanceResults": pending_results,
        "pendingChecklist": checklist,
        "openGates": gates,
        "failedResults": failures,
    }


def count_notices(gates, matrix, summary, references_only):
    notices = []
    for line, cells in rows(gates):
        if cells[0] == "G-E8" and len(cells) > 1:
            recorded = re.search(r"([0-9]+)\s*个\s*E\+D", cells[1])
            if recorded and int(recorded[1]) not in (summary["mixedEAndD"], summary["mixedEAndDP0"]):
                notices.append(f"{source(GATES, line)} 记载 {recorded[1]} 个 E+D 行，域字段的当前计数见功能清单")
    for line, cells in rows(section(matrix, "14.1", 3)):
        if cells[0] == "用例 ID 唯一性" and len(cells) == 3:
            recorded = re.search(r"([0-9]+)\s*条独立用例行", cells[2])
            if recorded and int(recorded[1]) != summary["cases"]:
                notices.append(f"{source(MATRIX, line)} 记载 {recorded[1]} 条独立用例，当前 {summary['cases']} 条"
                               f"并有 {len(references_only)} 个仅引用或示例 ID")
    return notices


def print_summary(summary, notices, errors, readiness):
    if readiness is not None:
        print(f"M1-A {readiness['status']}")
    counts = " / ".join(f"{level} {summary['primaryLevels'].get(level, 0)}" for level in LEVELS)
    print(f"{summary['features']} 个功能（{counts}），{summary['cases']} 个用例，{summary['groups']} 个验收组")
    print(f"E 主等级含 D 子能力 {summary['mixedEAndD']} 项，其中 P0 {summary['mixedEAndDP0']} 项")
    print(f"ROADMAP 记载 {summary['reviewedFeatureScopes']} 个功能子范围和 {summary['reportedGroupScopes']} 个组的 E 进展")
    print(f"给定清单含 {summary['manifests']} 份 manifest，{summary['verifiedResults']} 条结果通过构建和附件校验")
    if not summary["manifests"]:
        print("给定清单未提供可核对结果。报告链接可在 --json 输出中查阅。")
    for notice in notices:
        print(notice)
    if readiness is not None:
        print_readiness(readiness)
    for problem in errors:
        print(problem)


def print_readiness(readiness):
    if readiness["needsBuildId"]:
        print("缺少待验收构建号。使用 --build-id 指定本次构建。")
    for device in readiness["missingDeviceProfiles"]:
        print(f"缺少真机 device.json（{device['requirement']}）")
    for result in readiness["missingPerformanceResults"]:
        identifiers = result.get("missingDeviceIds") or result.get("missingAssetIds", ())
        missing_ids = "（" + "、".join(identifiers) + "）" if identifiers else ""
        print(f"{result['caseId']} 待提交{result['requirement']}{missing_ids}")
        for issue in result.get("measurementIssues", ()):
            print(issue)
    for level, identifiers in readiness["missingFeatureEvidence"].items():
        if identifiers:
            print(f"{level} 级待补可核对结果（{'、'.join(identifiers)}）")
    for level, identifiers in readiness["missingCaseDefinitions"].items():
        if identifiers:
            print(f"缺少 {level} 级测试矩阵用例（{'、'.join(identifiers)}）")
    for gate_id, location in readiness["openGates"].items():
        print(f"{location} {gate_id} 开放")
    for item in readiness["pendingChecklist"]:
        print(f"{item['source']} 待签收 {item['requirement']}")
    for path in readiness["failedResults"]:
        print(f"{path} 当前构建有未通过结果")


def main():
    parser = argparse.ArgumentParser(
        description="核对路线图、测试矩阵和验收证据。需要 Python 3.11 或更新版本。",
        epilog="退出码 0 表示校验通过，1 表示校验有误，2 表示 M1-A 待签收。",
    )
    parser.add_argument("--json", action="store_true", help="输出功能清单、CI 用例清单和证据结果")
    parser.add_argument("--m1-a", action="store_true", help="核对 M1-A 门禁并列出待签收项")
    parser.add_argument("--build-id", help="当前待验收构建，按 manifest 的 buildId 精确匹配")
    parser.add_argument("--evidence-dir", type=Path, action="append",
                        help="另行指定 manifest.json 和 device.json 所在目录，可多次指定。默认扫描 docs/evidence 和 evidence")
    args = parser.parse_args()
    directories = list(dict.fromkeys(path.resolve() for path in args.evidence_dir or (REPORTS, ROOT / "evidence")))
    errors = []
    if args.evidence_dir:
        errors.extend(f"{source(path)} 证据目录不存在" for path in directories if not path.is_dir())
    try:
        roadmap, matrix = read_lines(ROADMAP), read_lines(MATRIX)
        gates = read_lines(GATES)
        features = load_features(roadmap, errors)
        cases = load_cases(matrix, features, errors)
        known_sources = device_sources(matrix, errors)
        attach_domain_levels(features, cases, errors)
        references = evidence_references(roadmap, features, errors)
        groups = load_groups(roadmap, matrix, features, references, errors)
        manifests = evidence_manifests(directories, cases, features, args.build_id, errors, known_sources, args.m1_a)
        passed = collect_coverage(features, cases, manifests, errors)
        readiness = m1a_readiness(roadmap, gates, directories, features, groups, cases, manifests,
                                  passed, errors, args.build_id, known_sources) if args.m1_a else None
    except (OSError, UnicodeError) as error:
        print(f"读取校验输入失败（{error}）", file=sys.stderr)
        return 1
    mixed = [item for item in features.values() if item["primaryLevel"] == "E" and "D" in item["levels"]]
    summary = {
        "features": len(features),
        "primaryLevels": dict(Counter(item["primaryLevel"] for item in features.values())),
        "mixedEAndD": len(mixed),
        "mixedEAndDP0": sum(item["priority"] == "P0" for item in mixed),
        "cases": len(cases),
        "groups": len(groups),
        "reviewedFeatureScopes": sum(item["reviewedScope"] for item in features.values()),
        "reportedGroupScopes": sum(group["reportedEStatus"] != "[ ]" for group in groups.values()),
        "manifests": len(manifests),
        "verifiedResults": sum(record["verification"] == "PASS" for record in manifests),
    }
    references_only = sorted({key for _, raw in matrix for key in CASE_ID.findall(raw)} - cases.keys())
    notices = count_notices(gates, matrix, summary, references_only)
    if args.json:
        json.dump({
            "summary": summary,
            "features": features,
            "cases": cases,
            "referenceOnlyCaseIds": references_only,
            "groups": groups,
            "manifests": manifests,
            "m1A": readiness,
            "notices": notices,
            "errors": errors,
        }, sys.stdout, ensure_ascii=False, indent=2)
        print()
    else:
        print_summary(summary, notices, errors, readiness)
    if errors:
        return 1
    if readiness and readiness["status"] == "BLOCKED":
        return 2
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.exit(main())

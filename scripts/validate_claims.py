#!/usr/bin/env python3
"""Check the local capability claims matrix and designated user copy."""

import argparse
import html
import json
import re
import runpy
import sys
import unicodedata
from collections import Counter
from pathlib import Path
from types import SimpleNamespace


SCHEMA = "hyplayer-claims/v1"
CORE_FIELDS = ("level", "scope", "evidenceId", "date", "build", "status", "visibility")
CONDITION = re.compile(
    r"(?:取决于|取決於)[^。]{0,36}(?:设备|設備|裝置|片源|系统|系統)"
    r"|depends on[^.!?]{0,36}(?:device|source|system)", re.I
)
PREVIEW = re.compile(r"功能预览|功能預覽|模拟器验证|模擬器驗證|\b(?:feature preview|emulator[- ]verified)\b", re.I)
SUPPORT = re.compile(r"(?<![不未])支持|(?<![不未])支援|\b(?:support|supports|supported)\b", re.I)
E_EXPERIENCE = re.compile(
    r"(?:硬解|HDR|4K\s*60|功耗|吞吐|投屏(?:播放)?|投放(?:播放)?"
    r"|(?:后台|後台|背景)(?:播放|音频|音訊)?)\s*(?:[:：]\s*)?(?:已?通过|已?通過|达标|達標)"
    r"|\b(?:hardware decoding|HDR|4K\s*60|power consumption|throughput|casting|cast playback"
    r"|background (?:audio )?playback)(?:\s*:\s*|\s+)(?:(?:is|was|has)\s+)?(?:passed|verified)\b", re.I
)

# ROADMAP §1.5 and test matrix §1.5.
ABSOLUTE = re.compile(
    r"全(?:格式|容器|编码|編碼|\s*HDR|音频|音訊|音頻|协议|協議|特效|支持|支援|设备硬解|設備硬解|裝置硬解)"
    r"|万能|萬能|电影级|電影級|空间美学顶级|空間美學頂級"
    r"|零卡顿|零卡頓|秒开|秒開|性能极致|效能極致|保[证證]硬解|4K\s*60\s*流[畅暢]|(?<![a-z0-9])8\s*K(?![a-z0-9])"
    r"|4K\s*60\s*(?:支持|支援)|(?<![未不])(?:支持|支援)\s*4K\s*60"
    r"|(?<!not )\bsupports?\s+4k\s*60\b"
    r"|任何[设設]备|任何設備|任何裝置|[绝絕]对安全|絕對安全|零[风風][险險]"
    r"|所有(?:语言|語言|协议|協議)|投屏帶字幕|投屏带字幕|投放(?:带|帶)字幕"
    r"|(?:投屏|投放|PiP|后台|背景)[^。！？.!?]{0,12}全(?:设备|設備|裝置)(?:支持|支援)"
    r"|(?:已通过|已通過)\s*(?:8\s*(?:h|小时|小時)\s*(?:稳|穩)定性|性能验收|效能驗收)"
    r"|个人使用所以(?:安全|合规豁免)|個人使用所以(?:安全|合規豁免)"
    r"|\b(?:(?:all|every) (?:(?:video )?formats?|containers?|codecs?|hdr formats?|audio formats?"
    r"|effects?|devices?|languages?|protocols?)"
    r"|full (?:format|container|codec|hdr|audio|effects) support"
    r"|zero[- ](?:lag|stutter|risk)|cinema[- ]grade|instant (?:open(?:ing)?|playback)"
    r"|ultimate performance|guaranteed hardware decoding|hardware decoding on (?:all|every) devices?"
    r"|any device|universal player"
    r"|smooth 4k\s*60|4k\s*60 support(?:s|ed)?|cast(?:ing)? with subtitles|absolutely safe)\b", re.I
)
HDR_FORMAT = r"(?:Dolby[\s-]+Vision|杜比[视視]界|HDR10\s*\+)"
HDR_PROMISE = re.compile(
    rf"{HDR_FORMAT}\s*(?:支持|支援|support(?:s|ed)?)"
    rf"|(?<![不未])(?:支持|支援)\s*{HDR_FORMAT}"
    rf"|\b(?:supports?|supported)\s+{HDR_FORMAT}", re.I
)
HDR_PROFILE_PROMISE = re.compile(
    rf"{HDR_FORMAT}[^。！？!?,，;；\n]{{0,40}}"
    r"(?:(?<!not )\b(?:all|every)\s+profiles?\b|全(?:部)?(?:\s*profiles?|設定檔|配置文件))", re.I
)
HDR_CONDITION = re.compile(
    r"选择性透传|選擇性透傳|選擇性直通|selective pass[- ]?through", re.I
)
SUPPORTED_DEVICE = re.compile(
    r"(?:支持|支援)(?:的)?(?:设备|設備|裝置)|supported devices?", re.I
)
INLINE_HTML = re.compile(r"</?(?:b|strong|em|i|u|span|mark|code)\b[^>]*>", re.I)
INLINE_MARKDOWN = re.compile(r"(\*{1,3}|_{1,3}|\x60{1,3})(?=\S)([^\r\n]+?)(?<=\S)\1")
PUBLIC_FILES = ("README.md", "CHANGELOG.md", "RELEASE_NOTES.md", "docs/RELEASE_NOTES.md")
ARK_TOKENS = re.compile(r'"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|\x60(?:\\.|[^\x60\\])*\x60|//[^\n]*|/\*[\s\S]*?\*/')
VISIBLE_LITERAL = re.compile(
    r"\b(?:Text|Button|accessibilityText|accessibilityDescription|summaryRow|summaryAvailabilityRow)\s*\("
    r"\s*(['\"\x60])((?:\\.|(?!\1)[^\\])*)\1"
    r"|\b(?:message|placeholder)\s*:\s*(['\"\x60])((?:\\.|(?!\3)[^\\])*)\3"
)


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"JSON 字段重复（{key}）")
        result[key] = value
    return result


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8-sig"), object_pairs_hook=unique_object)


def nonempty(value):
    return isinstance(value, str) and bool(value.strip())


def load_catalog(root, errors):
    evidence = SimpleNamespace(**runpy.run_path(str(root / "scripts/validate_evidence.py")))
    roadmap = evidence.read_lines(evidence.ROADMAP)
    matrix = evidence.read_lines(evidence.MATRIX)
    features = evidence.load_features(roadmap, errors)
    cases = evidence.load_cases(matrix, features, errors)
    evidence.attach_domain_levels(features, cases, errors)
    evidence.evidence_references(roadmap, features, errors)
    evidence.collect_coverage(features, cases, [], [])
    return evidence, features, cases, evidence.device_sources(matrix, errors)


def pending_rows(features, cases):
    rows = {}
    for feature, item in sorted(features.items()):
        if item["priority"] != "P0":
            continue
        for level in item["caseLevels"]:
            scope = {"cases": expected_cases(feature, level, item, cases)}
            if level == "C":
                scope.update(condition="取决于设备、片源或系统版本", probe=None, fallback=None,
                             gap="待核对该范围的运行时探测和降级")
            rows[f"{feature}/{level}"] = {
                "level": level, "scope": scope, "evidenceId": None, "date": None, "build": None,
                "status": "NOT_ACCEPTED", "visibility": "internal"
            }
    return rows


def expected_cases(feature, level, item, cases):
    return sorted(case_id for case_id in item["caseIds"]
                  if feature in cases[case_id]["featureIds"] and level in cases[case_id]["levels"])


def has_source(root, reference):
    if not nonempty(reference):
        return False
    name, separator, anchor = reference.partition("#")
    path = (root / name).resolve()
    return bool(separator and anchor and path.is_relative_to(root / "entry/src/main") and path.is_file()
                and anchor in path.read_text(encoding="utf-8-sig"))


def check_condition(root, scope, internal_pending, wording, problems):
    condition = scope.get("condition")
    if not isinstance(condition, str) or not CONDITION.search(condition):
        problems.append("C 声明须写明取决于设备、片源或系统版本")
    for field in ("probe", "fallback"):
        reference = scope.get(field)
        if reference is None and internal_pending and nonempty(scope.get("gap")):
            continue
        if not has_source(root, reference):
            problems.append(f"C 声明的 {field} 须指向实际运行时代码")
    if not internal_pending and (not nonempty(wording) or not CONDITION.search(wording)):
        problems.append("C 文案须写明实际适用条件")


def accepted_scope(record, checked):
    device = checked["device"].copy()
    if checked.get("deviceId"):
        device["deviceId"] = checked["deviceId"]
    if nonempty(record["device"].get("systemVersion")):
        device["systemVersion"] = record["device"]["systemVersion"]
    return {
        "caseId": record["caseId"], "device": device,
        "asset": {key: record["asset"][key] for key in ("id", "sha256")},
        "networkProfile": record["networkProfile"],
    }


def match_evidence(root, authority, feature, row, allowed_cases, build, problems):
    evidence, features, cases, sources = authority
    if not nonempty(build):
        problems.append("核对 PASS 声明须指定 --build-id")
    if any(not nonempty(row.get(field)) for field in ("evidenceId", "date", "build")):
        problems.append("PASS 须填写 evidenceId、date 和 build")
        return
    evidence_id = Path(row["evidenceId"])
    path = (root / evidence_id).resolve()
    directory = next((base for base in (root / "docs/evidence", root / "evidence")
                      if path.is_relative_to(base.resolve())), None)
    if evidence_id.is_absolute() or evidence_id.drive or directory is None or path.name != "manifest.json":
        problems.append("evidenceId 须引用仓库证据目录下的 manifest.json")
        return
    record = read_json(path)
    if not isinstance(record, dict):
        problems.append("证据清单须为 JSON 对象")
        return
    checked = evidence.check_manifest(path, directory.resolve(), record, cases, features.keys(), build, problems,
                                      sources, check_t14=True)
    if checked["verification"] != "PASS":
        problems.append(f"证据校验结果为 {checked['verification']}，须为当前构建的 PASS")
        return
    if row["build"] != build or row["build"] != record["buildId"] or row["date"] != record["date"]:
        problems.append("声明的构建或日期与实际 PASS 记录不一致")
    if checked["level"] != row["level"] or feature not in checked["featureIds"] or checked["caseId"] not in allowed_cases:
        problems.append("PASS 的等级、功能或用例与声明范围不一致")
    if row["scope"].get("tested") != accepted_scope(record, checked):
        problems.append("scope.tested 须与 PASS 的用例、设备、片源和网络一致")


def visible_text(value):
    value = unicodedata.normalize("NFKC", html.unescape(value))
    value = INLINE_HTML.sub("", value)
    value = INLINE_MARKDOWN.sub(r"\2", value)
    return re.sub(r"[^\S\r\n]+", " ", value)


def forbidden_terms(value):
    value = visible_text(value)
    matches = {match.group() for match in ABSOLUTE.finditer(value)}
    for clause in re.split(r"[。！？!?,，;；\n]", value):
        matches.update(match.group() for match in HDR_PROFILE_PROMISE.finditer(clause))
        if HDR_CONDITION.search(clause) and SUPPORTED_DEVICE.search(clause):
            continue
        matches.update(match.group() for match in HDR_PROMISE.finditer(clause)
                       if not clause[max(0, match.start() - 20):match.start()].lower().rstrip().endswith(
                           ("not", "does not", "never", "不", "未", "不代表")))
    return sorted(matches)


def check_matrix(root, authority, document, build, errors):
    _, features, cases, _ = authority
    if not isinstance(document, dict) or document.get("schema") != SCHEMA or not isinstance(document.get("claims"), dict):
        errors.append(f"能力声明须为 {SCHEMA} JSON，claims 须为对象")
        return {}
    rows = document["claims"]
    required = pending_rows(features, cases)
    for key in sorted(required.keys() - rows.keys()):
        errors.append(f"{key} 缺少 P0 声明范围")
    counts = Counter()
    for key, row in sorted(rows.items()):
        feature, _, level = key.partition("/")
        item = features.get(feature)
        if not item or level not in item["caseLevels"]:
            errors.append(f"{key} 功能 ID 或等级与路线图不一致")
            continue
        if not isinstance(row, dict) or any(field not in row for field in CORE_FIELDS):
            errors.append(f"{key} 缺少字段（{', '.join(CORE_FIELDS)}）")
            continue
        if row["level"] != level or not isinstance(row["scope"], dict):
            errors.append(f"{key} level 或 scope 无效")
            continue
        allowed_cases = expected_cases(feature, level, item, cases)
        scope = row["scope"]
        wording = row.get("wording")
        problems = []
        if scope.get("cases") != allowed_cases:
            problems.append("scope.cases 须与该功能和等级的用例清单一致")
        pending = row["status"] == "NOT_ACCEPTED" and row["visibility"] == "internal"
        if level == "C":
            check_condition(root, scope, pending, wording, problems)
        if pending:
            if any(row[field] is not None for field in ("evidenceId", "date", "build")) or wording is not None \
                    or "tested" in scope:
                problems.append("内部待验的范围保留空证据、日期、构建和对外文案")
        elif row["status"] == "PASS" and row["visibility"] in ("internal", "public"):
            try:
                match_evidence(root, authority, feature, row, allowed_cases, build, problems)
            except (OSError, UnicodeError, ValueError) as error:
                problems.append(f"读取证据失败（{error}）")
            if row["visibility"] == "public":
                if not nonempty(wording):
                    problems.append("对外声明须填写 wording")
                else:
                    problems.extend(f"对外文案含禁语“{term}”" for term in forbidden_terms(wording))
                    visible = visible_text(wording)
                    if level == "E" and (not PREVIEW.search(visible) or SUPPORT.search(visible)
                                         or E_EXPERIENCE.search(visible)):
                        problems.append("E 级对外文案只描述功能预览或模拟器验证")
        else:
            problems.append("待验范围须为 internal/NOT_ACCEPTED，对外范围须为 public/PASS")
        errors.extend(f"{key} {problem}" for problem in problems)
        if not problems:
            counts["pending" if pending else row["visibility"]] += 1
    return {"p0Features": len({key.split("/")[0] for key in required}), "p0Scopes": len(required),
            "rows": len(rows), "conditionalRows": sum(key.endswith("/C") for key in rows),
            "eligiblePublicRows": counts["public"], "internalPendingRows": counts["pending"]}


def scan_copy(root, extra):
    def findings(location, value):
        return [f"{location} 用户文案含禁语“{term}”" for term in forbidden_terms(value)]

    errors = []
    resources = []
    for directory in ("AppScope/resources", "entry/src/main/resources"):
        for pattern in ("*/element/string*.json", "*/element/strarray*.json"):
            resources.extend(sorted((root / directory).glob(pattern)))
    if not resources:
        errors.append("未找到应用用户文案资源")
    for path in resources:
        result = read_json(path)
        for kind, rows in result.items():
            if kind not in ("string", "strarray"):
                continue
            for row in rows:
                values = row["value"] if isinstance(row["value"], list) else [row["value"]]
                for value in values:
                    text = value.get("value") if isinstance(value, dict) else value
                    if isinstance(text, str):
                        errors.extend(findings(f"{path.relative_to(root)} [{row['name']}]", text))
    app_sources = sorted((root / "entry/src/main/ets").rglob("*.ets"))
    for path in app_sources:
        raw = path.read_text(encoding="utf-8-sig")
        source = ARK_TOKENS.sub(
            lambda match: re.sub(r"[^\n]", " ", match.group()) if match.group().startswith(("//", "/*"))
            else match.group(), raw)
        for match in VISIBLE_LITERAL.finditer(source):
            literal = match[2] if match[2] is not None else match[4]
            literal = re.sub(r"\\u([0-9a-fA-F]{4})", lambda char: chr(int(char[1], 16)), literal)
            location = f"{path.relative_to(root)}:{source.count(chr(10), 0, match.start()) + 1}"
            errors.extend(findings(location, literal))
    public_paths = list(dict.fromkeys(
        [root / name for name in PUBLIC_FILES if (root / name).is_file()] + [(root / path).resolve() for path in extra]
    ))
    for path in public_paths:
        for line, value in enumerate(path.read_text(encoding="utf-8-sig").splitlines(), 1):
            errors.extend(findings(f"{path}:{line}", value))
    return {"localizedResources": len(resources), "arktsSources": len(app_sources), "releaseCopyFiles": len(public_paths),
            "forbiddenMatches": len(errors)}, errors


def main():
    parser = argparse.ArgumentParser(description="核对能力声明矩阵和指定的用户文案。需要 Python 3.11 或更新版本。")
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--claims", type=Path, help="另行指定声明矩阵。默认读取 docs/claims.json")
    parser.add_argument("--build-id", help="对外声明对应的当前构建，按 buildId 精确匹配")
    parser.add_argument("--public-copy", action="append", default=[], type=Path,
                        help="再扫描一份对外文案，可多次指定")
    parser.add_argument("--json", action="store_true", help="输出可供 CI 读取的结果")
    args = parser.parse_args()
    root = args.repo.resolve()
    errors = []
    matrix = {}
    copy = {}
    try:
        authority = load_catalog(root, errors)
        document = read_json(args.claims.resolve() if args.claims else root / "docs/claims.json")
        matrix = check_matrix(root, authority, document, args.build_id, errors)
        copy, copy_errors = scan_copy(root, args.public_copy)
        errors.extend(copy_errors)
    except (OSError, UnicodeError, ValueError, AttributeError, KeyError, TypeError) as error:
        errors.append(f"读取声明检查输入失败（{error}）")
    if args.json:
        print(json.dumps({"matrix": matrix, "copyScan": copy, "errors": errors}, ensure_ascii=False, indent=2))
    else:
        if matrix:
            print(f"P0 {matrix['p0Features']} 项、{matrix['p0Scopes']} 个范围，内部待验 {matrix['internalPendingRows']}，"
                  f"符合结构化证据要求的对外声明 {matrix['eligiblePublicRows']}。")
        if copy:
            print(f"扫描 {copy['localizedResources']} 份资源、{copy['arktsSources']} 个 ArkTS 源文件中的可见字面量、"
                  f"{copy['releaseCopyFiles']} 份发布文案，命中 {copy['forbiddenMatches']}。")
        for error in errors:
            print(error, file=sys.stderr)
        print("声明本地校验有误。" if errors else "声明本地校验通过。发布文案仍需人工复核。")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")
    sys.exit(main())

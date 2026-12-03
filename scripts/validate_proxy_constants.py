#!/usr/bin/env python3
"""Check the documented G-T10 constants and the active Wi-Fi transfer TTL."""

import argparse
import re
import runpy
import sys
from math import prod
from pathlib import Path


ROUTE = r"(/[a-z]/<token>/<assetId>/<sanitized-name>)"
IDLE = r"空闲\s*(\d+)\s*s\b"
TTL = r"(?:硬(?:上限| TTL)|TTL(?:\s*硬上限)?)\s*≤?\s*(\d+)\s*h\b"
RANGE = r"Range\s*(?:最大块|限制单块)\s*≤?\s*(\d+)\s*MB"
PER_TOKEN = r"每 token\s*(\d+)"
ACTIVE = r"(?:全局活动\s*|并发\s*≤\s*)(\d+)"
SOCKETS = r"(?:socket 硬顶\s*|总连接\s*≤\s*)(\d+)"
CPU = r"CPU\s*(?:目标\s*)?(\d+)%\s*/\s*(?:护栏\s*)?(\d+)%\s*/\s*(?:失败\s*)?(\d+)%"
WIFI_TTL = r"Wi-Fi 传输\s*(\d+)\s*min\b"
LEGACY_PROXY = re.compile(r"/p/|(?<![\d.])4\s*(?:h\b|小时)", re.IGNORECASE)
LEGACY_CONCURRENCY = re.compile(r"全局(?:活动)?\s*8\b|8\s*仅为代码上限")
WIFI = "entry/src/main/ets/features/wifi/WifiTransferService.ets"
ARKTS_TOKEN = re.compile(
    r"(?P<comment>//[^\r\n]*|/\*[\s\S]*?\*/)|"
    r"""(?P<string>'(?:\\(?:\r\n|[\s\S])|[^'\\\r\n])*'|"(?:\\(?:\r\n|[\s\S])|[^"\\\r\n])*")|"""
    r"[A-Za-z_$][\w$]*|\S"
)
ARKTS_REGEX = re.compile(r"/(?:\\[^\r\n]|\[(?:\\[^\r\n]|[^\]\\\r\n])*\]|[^/\\[\r\n])+/[a-zA-Z]*")
REGEX_PREFIXES = {"", "(", "[", "{", "=", ":", ",", ";", "?", "!", "&", "|", ">", "return", "throw", "case"}


def one(values, where, field):
    matches = list(values)
    if len(matches) != 1:
        raise ValueError(f"{where} 应有一处可核对的 {field}，实际 {len(matches)} 处")
    return matches[0]


def match_value(match, field):
    parts = match.groups()
    if field in ("路径", "路径前缀"):
        return parts[0]
    numbers = tuple(map(int, parts))
    return numbers[0] if len(numbers) == 1 else numbers


def same(actual, expected, where, field):
    target, source = expected
    if actual != target:
        raise ValueError(f"{where} 的 {field}为 {actual}，{source} 规定为 {target}")


def check_line(where, text, fields, expected):
    for field, pattern in fields.items():
        matches = list(re.finditer(pattern, text))
        if not matches:
            raise ValueError(f"{where} 缺少可核对的 {field}")
        for match in matches:
            same(match_value(match, field), expected[field], where, field)


def details(markdown, file, section, depth):
    location = f"{file.name} §{section}"
    lines = markdown["section"](markdown["read_lines"](file), section, depth)
    if not lines:
        raise ValueError(f"{location} 缺少小节")
    return location, [(index, markdown["plain"](line)) for index, line in lines]


def labeled(section, prefix):
    location, lines = section
    line, text = one(((line, text) for line, text in lines if text.startswith(prefix)), location, prefix)
    return f"{location.split(' §')[0]}:{line}", text


def table_value(markdown, file, section, depth, key, cells=3):
    location, lines = details(markdown, file, section, depth)
    index, values = one(((index, values) for index, values in markdown["rows"](lines) if values[0] == key),
                        location, f"表格项 {key}")
    where = f"{file.name}:{index}"
    if len(values) != cells:
        raise ValueError(f"{where} 的 {key} 需要 {cells} 列")
    return where, values


def designated(markdown, research):
    threat = research / "93-security-threat-model.md"
    rules = (
        ("4.1.2", "传输", {"路径": ROUTE}),
        ("4.1.6", "Token TTL", {"投屏硬 TTL（h）": r"(\d+)\s*h\s*（cast）",
                               "Wi-Fi 有效期（min）": WIFI_TTL}),
        ("4.1.6", "空闲超时", {"会话空闲（s）": IDLE}),
        ("4.1.6", "单 Range 块上限", {"Range 块（MB）": r"^(\d+)\s*MB$"}),
        ("4.1.6", "并发", {"每 token": PER_TOKEN, "全局活动": ACTIVE, "socket 硬顶": SOCKETS}),
    )
    expected = {}
    for section, row, fields in rules:
        where, cells = table_value(markdown, threat, section, 4, row)
        reject_legacy(where, cells[1], LEGACY_PROXY)
        reject_legacy(where, cells[1], LEGACY_CONCURRENCY)
        for field, pattern in fields.items():
            match = one(re.finditer(pattern, cells[1]), where, field)
            expected[field] = match_value(match, field), where
    cpu_ref, cells = table_value(markdown, threat, "4.1.6", 4, "CPU")
    decision, decision_row = table_value(markdown, threat, "6.5", 3, "F-08", cells=6)
    for where, text in ((cpu_ref, cells[1]), (decision, decision_row[3])):
        if "PB-CAST-03" not in text or "92 §3.3" not in text or "%" in text:
            raise ValueError(f"{where} 的 CPU 预算应引用 92 §3.3 PB-CAST-03")
    where, budget = table_value(markdown, research / "92-performance.md", "3.3", 3, "PB-CAST-03", cells=8)
    cpu = []
    for tier, cell, operator in zip(("目标", "护栏", "失败"), budget[3:6], ("<", "", "")):
        match = one(re.finditer(rf"(?:^|、)\s*{operator}(\d+)%", cell), where, f"CPU {tier}")
        cpu.append(int(match[1]))
    expected["CPU（T/G/F）"] = tuple(cpu), where
    return expected


def reject_legacy(where, text, pattern):
    if match := pattern.search(text):
        raise ValueError(f"{where} 仍含旧投屏代理值 {match[0]}")


def check_arch_ttl(section, expected):
    where, line = labeled(section, "安全不变量")
    ttl = one(re.finditer(r"\bTTL\b", line), where, "投屏 TTL 条款")
    bound = re.match(r"\s*(?:≤|<=)\s*(\d+)\s*h\s*[（(]\s*硬上限\s*(\d+)\s*h\s*[）)]", line[ttl.end():])
    if bound is None:
        raise ValueError(f"{where} 的投屏 TTL 条款应使用 ≤ 或 <= 并列出括号内的硬上限")
    limit = expected["投屏硬 TTL（h）"]
    same(int(bound[1]), limit, where, "投屏 TTL 上界（h）")
    same(int(bound[2]), limit, where, "括号内的投屏硬上限（h）")
    check_line(where, line, {"会话空闲（s）": IDLE}, expected)


def check_docs(markdown, repo, expected):
    research = repo / "docs/research"
    cast = research / "09-cast-background-pip.md"
    security = research / "11-security-privacy.md"
    architecture = repo / "docs/ARCHITECTURE.md"
    threat = research / "93-security-threat-model.md"
    route = {"路径": ROUTE}
    ttl = {"投屏硬 TTL（h）": TTL, "会话空闲（s）": IDLE}
    connections = {"每 token": PER_TOKEN, "全局活动": ACTIVE, "socket 硬顶": SOCKETS}
    count_and_range = {"Range 块（MB）": RANGE, **connections}
    cpu = {"CPU（T/G/F）": CPU}
    for index, text in markdown["read_lines"](architecture):
        reject_legacy(f"{architecture.name}:{index}", text, LEGACY_PROXY)
    cast_intro = (cast.name, markdown["read_lines"](cast))
    where, text = labeled(cast_intro, "> 性能数值")
    path_template, path_source = expected["路径"]
    synopsis = {"投屏硬 TTL（h）": TTL, "每 token": PER_TOKEN, "全局活动": ACTIVE,
                "socket 硬顶": r"socket\s*(\d+)", "CPU（T/G/F）": r"CPU\s*(\d+)/(\d+)/(\d+)",
                "路径前缀": r"(/[a-z]/)\.\.\."}
    check_line(where, text, synopsis, expected | {"路径前缀": (path_template.split("<", 1)[0], path_source)})
    checks = (
        (cast, "C-05", 3, "- 实现方案", route),
        (cast, "C-05", 3, "- 最佳实践", route | ttl | count_and_range | cpu),
        (cast, "C-05", 3, "- 性能预算", cpu),
        (cast, "C-07", 3, "- 性能预算", cpu),
        (cast, "C-12", 3, "- 实现方案", route | ttl | connections),
        (cast, "C-12", 3, "- 最佳实践", {"Range 块（MB）": RANGE, "全局活动": ACTIVE,
                                         "socket 硬顶": SOCKETS, "会话空闲（s）": IDLE}),
        (cast, "C-12", 3, "- 性能预算", connections | cpu),
        (security, "X-08", 3, "- 实现方案", route | ttl | connections),
        (security, "X-08", 3, "- 性能预算", cpu),
        (architecture, "9.10", 3, "| Serving |", route),
        (threat, "4.1.1", 4, "- 自动停止", ttl),
    )
    for file, section, depth, prefix, fields in checks:
        where, line = labeled(details(markdown, file, section, depth), prefix)
        reject_legacy(where, line, LEGACY_PROXY)
        reject_legacy(where, line, LEGACY_CONCURRENCY)
        check_line(where, line, fields, expected)
    check_arch_ttl(details(markdown, architecture, "9.10", 3), expected)
    where, cells = table_value(markdown, threat, "4.1.2", 4, "TTL")
    check_line(where, cells[1], {"投屏硬 TTL（h）": r"硬上限\s*(\d+)\s*h\b", "会话空闲（s）": IDLE}, expected)
    decisions = (
        ("F-01", {"投屏硬 TTL（h）": r"统一\s*(\d+)\s*h\b", "会话空闲（s）": IDLE,
                  "Wi-Fi 有效期（min）": WIFI_TTL}),
        ("F-02", route),
    )
    for key, fields in decisions:
        where, cells = table_value(markdown, threat, "6.5", 3, key, cells=6)
        check_line(where, cells[3], fields, expected)
    where, cells = table_value(markdown, threat, "6.5", 3, "F-03", cells=6)
    if "§4.1.6" not in cells[3] or "并发" not in cells[3]:
        raise ValueError(f"{where} 的并发决议应引用 §4.1.6")
    reject_legacy(where, cells[3], LEGACY_CONCURRENCY)


def arkts_code(source):
    """Mask comments and literal text while keeping offsets and template expressions."""
    code = list(source)

    def mask(start, end):
        code[start:end] = re.sub(r"[^\r\n]", " ", source[start:end])

    def template(start):
        segment = start
        cursor = start + 1
        while cursor < len(source):
            if source[cursor] == "\\":
                cursor += 2
            elif source[cursor] == "\x60":
                mask(segment, cursor + 1)
                return cursor + 1
            elif source.startswith("${", cursor):
                mask(segment, cursor + 1)
                cursor = scan(cursor + 2, depth=1)
                segment = cursor
            else:
                cursor += 1
        raise ValueError(f"{WIFI} 含未结束的 ArkTS 模板字符串")

    def scan(cursor, depth=0):
        previous = ""
        while token := ARKTS_TOKEN.search(source, cursor):
            cursor = token.end()
            text = token[0]
            if token.lastgroup == "comment":
                mask(token.start(), cursor)
                continue
            if token.lastgroup == "string":
                mask(token.start(), cursor)
                previous = "literal"
                continue
            if text == "\x60":
                cursor = template(token.start())
                previous = "literal"
                continue
            if text == "/" and previous in REGEX_PREFIXES and (literal := ARKTS_REGEX.match(source, token.start())):
                cursor = literal.end()
                mask(token.start(), cursor)
                previous = "literal"
                continue
            if text in ("'", '"') or source.startswith("/*", token.start()):
                raise ValueError(f"{WIFI} 含未结束的 ArkTS 注释或字符串")
            if depth and text in ("{", "}"):
                depth += 1 if text == "{" else -1
                if depth == 0:
                    return cursor
            previous = text
        if depth:
            raise ValueError(f"{WIFI} 含未结束的 ArkTS 模板表达式")
        return cursor

    scan(0)
    return "".join(code)


def code_block(source, opening, name):
    depth = 0
    for mark in re.compile(r"[{}]").finditer(source, opening):
        depth += 1 if mark[0] == "{" else -1
        if depth == 0:
            return source[opening + 1:mark.start()], mark.end()
    raise ValueError(f"{WIFI} 的 {name} 缺少结束括号")


def check_wifi(repo, expected):
    source = arkts_code((repo / WIFI).read_text(encoding="utf-8"))
    binding = one(re.finditer(r"\b(?:const|let|var)\s+TOKEN_TTL_MS\b", source), WIFI, "TOKEN_TTL_MS 声明")
    declaration = re.match(r"\s*:\s*number\s*=\s*([0-9]+(?:\s*\*\s*[0-9]+)*)\s*;", source[binding.end():])
    if not binding[0].startswith("const") or declaration is None:
        raise ValueError(f"{WIFI} 缺少可核对的 TOKEN_TTL_MS 数值常量")
    milliseconds = prod(int(number) for number in declaration[1].split("*"))
    minutes, where = expected["Wi-Fi 有效期（min）"]
    same(milliseconds, (minutes * 60 * 1000, where), WIFI, "Wi-Fi 有效期（ms）")
    entry = one(re.finditer(r"\bprivate\s+async\s+doStart\s*\([^()]*\)\s*:\s*Promise<void>\s*\{", source),
                WIFI, "Wi-Fi 启动方法 doStart")
    start, _ = code_block(source, entry.end() - 1, "doStart")
    expiry = one(re.finditer(r"\bthis\.expiresAt\s*=(?!=)\s*", start), WIFI, "doStart 的 expiresAt 赋值")
    if not re.match(r"Date\.now\s*\(\s*\)\s*\+\s*TOKEN_TTL_MS\s*;", start[expiry.end():]):
        raise ValueError(f"{WIFI} 的 doStart 缺少使用 TOKEN_TTL_MS 的 expiresAt 赋值")
    timer = one(re.finditer(r"\bthis\.expiryTimer\s*=(?!=)\s*", start), WIFI, "doStart 的停服定时器赋值")
    callback = re.match(r"setTimeout\s*\(\s*\(\s*\)\s*:\s*void\s*=>\s*\{", start[timer.end():])
    if callback is None:
        raise ValueError(f"{WIFI} 的 doStart 缺少使用 TOKEN_TTL_MS 的停服定时器")
    stop, tail = code_block(start, timer.end() + callback.end() - 1, "停服回调")
    if not re.search(r"\bthis\.stop\s*\(\s*\)", stop) or not re.match(r"\s*,\s*TOKEN_TTL_MS\s*\)\s*;", start[tail:]):
        raise ValueError(f"{WIFI} 的 doStart 缺少使用 TOKEN_TTL_MS 的停服定时器")


def main():
    parser = argparse.ArgumentParser(description="核对投屏代理规约与生产 Wi-Fi 传输的 token 有效期。")
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1],
                        help="仓库根目录。默认使用脚本所在仓库。")
    parser.add_argument("--require-cast-runtime", action="store_true", help="另要求投屏代理运行时常量已经对账。")
    args = parser.parse_args()
    repo = args.repo.resolve()
    try:
        markdown = runpy.run_path(str(repo / "scripts/validate_evidence.py"))
        expected = designated(markdown, repo / "docs/research")
        check_docs(markdown, repo, expected)
        check_wifi(repo, expected)
    except (OSError, UnicodeError, ValueError) as error:
        print(error, file=sys.stderr)
        return 1

    print("投屏代理规约与生产 Wi-Fi 传输有效期通过本地一致性检查。")
    print("投屏代理运行时常量尚未对账，G-T10 保持 OPEN。")
    return 2 if args.require_cast_runtime else 0


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")
    sys.exit(main())

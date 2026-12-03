"""Replay four frozen OHOS Release links and verify their evidence."""

import argparse
import ctypes
from datetime import datetime
import gzip
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import tempfile
import zipfile


STAGE = Path(__file__).absolute().parent
ROOT = next(p for p in STAGE.parents if (p / "AppScope/app.json5").is_file())
SDK = Path("E:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/native")
DELIVERY = ROOT / "docs/evidence/artifacts/ge4-f303-delivery-materials-20261124/delivery-index.json"
DELIVERY_SHA = "d8c1f84a7bf21b892704a1244a63a5f279f13263a74629ac4b43198f2924f3b5"
HAP = ROOT / ".tmp/main-sample-import-commit-sdk-20261125/hyplayer-sample-import-commit-release-unsigned.hap"
HAP_SHA = "52a03ef730acf27d294afeba193e5e5b7741a100789252d677a3c4686249244f"
LINKER = SDK / "llvm/bin/ld.lld.exe"
STRIP = SDK / "llvm/bin/llvm-strip.exe"
PADDING = ROOT / "entry/src/main/cpp/subtitlepgs/relro-padding.ld"
PADDING_SHA = "eaf4f62277223469aba8dd4843cc9cbe8fd4737288fc2c04b836811e3fe20cd6"
ABIS = ("arm64-v8a", "x86_64")
TARGETS = ("libcapability.so", "libsubtitlepgs.so")
RECEIPT = STAGE / "replay-receipt.json"
MEMBERS = STAGE / "archive-members.json"
LONG_OPTIONS = {
    "--sysroot", "--fix-cortex-a53-843419", "--hash-style", "--enable-new-dtags",
    "--eh-frame-hdr", "--build-id", "--warn-shared-textrel", "--fatal-warnings", "--no-undefined",
}
SHORT_OPTIONS = {"-EL", "-z", "-m", "-shared", "-o", "-soname", "-T", "-rpath", "-Bstatic", "-Bdynamic"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def fingerprint(path):
    with path.open("rb") as source:
        return {"bytes": path.stat().st_size, "sha256": hashlib.file_digest(source, "sha256").hexdigest()}


def record(path, base=ROOT):
    return {"path": path.relative_to(base).as_posix(), **fingerprint(path)}


def resolve_record(row):
    name = row["path"]
    if name.startswith("$SDK_NATIVE/"):
        return SDK / name.removeprefix("$SDK_NATIVE/")
    return ROOT / name


def verify_record(row):
    path = resolve_record(row)
    require(fingerprint(path) == {"bytes": row["bytes"], "sha256": row["sha256"]}, f"Input changed at {path}")


def sdk_records(tree):
    for key, value in tree.items():
        if key == "path" and isinstance(value, str) and value.startswith("$SDK_NATIVE/"):
            yield value, {"path": value, "bytes": tree["bytes"], "sha256": tree["sha256"]}
        elif isinstance(value, dict):
            yield from sdk_records(value)
        elif isinstance(value, list):
            for row in value:
                yield from sdk_records(row)


def windows_argv(line):
    split = ctypes.windll.shell32.CommandLineToArgvW
    split.argtypes = (ctypes.c_wchar_p, ctypes.POINTER(ctypes.c_int))
    split.restype = ctypes.POINTER(ctypes.c_wchar_p)
    free = ctypes.windll.kernel32.LocalFree
    free.argtypes = (ctypes.c_void_p,)
    free.restype = ctypes.c_void_p
    count = ctypes.c_int()
    result = split(line, ctypes.byref(count))
    require(bool(result), "Could not parse the archived Clang argument list")
    try:
        # Clang -### escapes backslashes and dollars when printing an argument.
        return [re.sub(r"\\([\\$])", r"\1", result[i]) for i in range(count.value)]
    finally:
        free(result)


def validate_argv(args, row, cwd):
    require(Path(args[0] + ".exe") == LINKER, "Archived linker path differs from the pinned SDK")
    outputs = [i for i, arg in enumerate(args) if arg == "-o"]
    require(len(outputs) == 1 and outputs[0] + 1 < len(args), "Expected one linker output")
    require(Path(args[outputs[0] + 1]).resolve() == (ROOT / row["packageBinding"]["unstripped"]["path"]).resolve(),
            "Archived linker output differs from the delivery index")
    require(args.count("-shared") == 1, "Expected one shared ELF")
    for index, arg in enumerate(args[1:], 1):
        known_origin = arg == "$ORIGIN" and args[index - 1] == "-rpath"
        require(not arg.startswith("@") and not re.search(r"[\x00\r\n%\x60&|;<>!^]", arg)
                and ("$" not in arg or known_origin), f"Unexpected linker argument {arg!r}")
        if arg.startswith("--"):
            require(arg.split("=", 1)[0] in LONG_OPTIONS, f"Unexpected linker option {arg}")
        elif arg.startswith("-"):
            require(arg in SHORT_OPTIONS or re.fullmatch(r"-l[A-Za-z0-9_.:+-]+", arg)
                    or arg.startswith("-L"), f"Unexpected linker option {arg}")
    if "-T" in args:
        require(args.count("-T") == 1 and Path(args[args.index("-T") + 1]).resolve() == PADDING.resolve(),
                "Unexpected linker script")
    objects = [(cwd / arg).resolve() for arg in args[1:] if arg.endswith(".o") and not Path(arg).is_absolute()]
    require(objects == [(ROOT / item["path"]).resolve() for item in row["objects"]],
            "Application object order differs from the delivery index")


def preflight():
    index_bytes = DELIVERY.read_bytes()
    require(sha(index_bytes) == DELIVERY_SHA, f"Delivery index changed at {DELIVERY}")
    hap = record(HAP)
    require(hap["sha256"] == HAP_SHA, f"Release HAP changed at {HAP}")
    index = json.loads(index_bytes)
    package = json.loads((SDK / "oh-uni-package.json").read_bytes())
    require(package["version"] == index["sdkVersion"] == "26.0.0.105", "Expected Native SDK 26.0.0.105")
    for item in index["sdk"]:
        verify_record(item)
    require(fingerprint(PADDING)["sha256"] == PADDING_SHA, f"Linker script changed at {PADDING}")
    inputs = {
        "deliveryIndex": record(DELIVERY),
        "releaseHap": hap,
        "paddingScript": record(PADDING),
        "sdkVersion": package["version"],
        "sdkNotices": index["sdk"][:3],
        "sdkLinker": {"path": "$SDK_NATIVE/llvm/bin/ld.lld.exe", **fingerprint(LINKER)},
        "sdkStrip": next(item for item in index["sdk"] if item["path"].endswith("/llvm-strip.exe")),
        "graphs": {},
        "sdkInputs": {},
    }
    jobs = {}
    with zipfile.ZipFile(HAP) as zip_file:
        for abi in ABIS:
            group = index["appNativeBuild"]["release"][abi]
            inputs["graphs"][abi] = group["graph"]
            for item in group["graph"]:
                verify_record(item)
            sdk_items = {}
            for name in TARGETS:
                row = group["units"][name]
                sdk_items.update(sdk_records(row["sdkLinkInputs"]))
                for item in row["objects"]:
                    verify_record(item)
                cwd = ROOT / row["workingDirectory"]
                require(cwd.resolve(strict=True) == cwd and cwd.is_relative_to(ROOT / "entry/.cxx"),
                        f"Unexpected link working directory {cwd}")
                argv = windows_argv(row["sdkLinkInputs"]["driverDryRun"])
                validate_argv(argv, row, cwd)
                target = f"{abi}-{name}"
                member = f"libs/{abi}/{name}"
                expected = zip_file.read(member)
                require(sha(expected) == index["nativeHapEntries"][abi][name]["release"]["sha256"],
                        f"The source index and current Release disagree at {member}")
                jobs[target] = {
                    "cwd": cwd, "argv": argv, "objects": row["objects"], "member": member,
                    "expected": {"bytes": len(expected), "sha256": sha(expected)},
                    "oldUnstripped": row["packageBinding"]["unstripped"]["sha256"],
                }
                if name == "libsubtitlepgs.so":
                    require(b"\0$ORIGIN\0" in expected, f"The Release ELF lacks the expected RUNPATH at {member}")
                    require(argv[argv.index("-rpath") + 1] == "$ORIGIN", "Archived RUNPATH was not decoded")
                    dsos = [Path(arg).resolve(strict=True) for arg in argv if arg.endswith((".so.63", ".so.61", ".so.7"))]
                    require(len(dsos) == 4, f"Expected the four FFmpeg operands at {member}")
                    for path in dsos:
                        pinned = index["nativeHapEntries"][abi][path.name]["release"]["sha256"]
                        require(path.parent == ROOT / f"entry/src/main/cpp/thirdparty/{abi}/lib"
                                and fingerprint(path)["sha256"] == pinned, f"Shared link input changed at {path}")
            for item in sdk_items.values():
                verify_record(item)
            inputs["sdkInputs"][abi] = list(sdk_items.values())
    return inputs, jobs


def sdk_run(argv, executable, cwd, scratch):
    env = {"SystemRoot": os.environ["SystemRoot"], "TEMP": str(scratch), "TMP": str(scratch)}
    result = subprocess.run(argv, executable=executable, cwd=cwd, env=env, capture_output=True, timeout=40)
    if result.returncode:
        raise ValueError(f"{executable.name} exited {result.returncode}\n{result.stderr.decode(errors='replace')}")
    return result


def json_write(path, value):
    with path.open("xb") as out:
        out.write((json.dumps(value, ensure_ascii=False, indent=2) + "\n").encode("utf-8"))


def capture(inputs, jobs):
    require(STAGE == ROOT / ".tmp/ge4-release-app-linkmap-replay-20261125"
            and STAGE.resolve(strict=True) == STAGE and STAGE.parent.resolve(strict=True) == STAGE.parent,
            f"Unexpected capture folder {STAGE}")
    for path in (STAGE, STAGE.parent):
        require(not (path.lstat().st_file_attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT),
                f"Capture folder is a reparse point at {path}")
    artifacts = [RECEIPT, MEMBERS]
    for target in jobs:
        artifacts.extend((STAGE / f"{target}.map.gz", STAGE / f"{target}.why-extract.tsv"))
    require(not any(path.exists() or path.is_symlink() for path in artifacts), "Capture artifacts already exist")
    captured = {
        "kind": "release-link-replay",
        "capturedAt": datetime.now().astimezone().isoformat(timespec="seconds"),
        "inputs": inputs,
        "links": {},
    }
    with tempfile.TemporaryDirectory(prefix="native-replay-", dir=STAGE) as directory:
        scratch = Path(directory)
        require(scratch.resolve(strict=True).parent == STAGE
                and not (scratch.lstat().st_file_attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT),
                f"Unexpected temporary folder {scratch}")
        captured["linkerVersion"] = sdk_run([str(LINKER), "--version"], LINKER, scratch, scratch).stdout.decode().strip()
        captured["stripVersion"] = sdk_run([str(STRIP), "--version"], STRIP, scratch, scratch).stdout.decode().strip()
        for target, job in jobs.items():
            out = scratch / target
            raw_map = scratch / f"{target}.map"
            why = scratch / f"{target}.why-extract.tsv"
            command = job["argv"].copy()
            command[command.index("-o") + 1] = str(out)
            command.extend((f"--Map={raw_map}", f"--why-extract={why}"))
            link = sdk_run(command, LINKER, job["cwd"], scratch)
            stripped = sdk_run([str(STRIP), "--strip-all", "-o", "-", str(out)], STRIP, scratch, scratch)
            actual = {"bytes": len(stripped.stdout), "sha256": sha(stripped.stdout)}
            raw_output = fingerprint(out)
            map_bytes = raw_map.read_bytes()
            require(bool(map_bytes), f"The linker did not record a map for {target}")
            map_file = STAGE / f"{target}.map.gz"
            why_file = STAGE / why.name
            with map_file.open("xb") as saved:
                saved.write(gzip.compress(map_bytes, mtime=0))
            with why_file.open("xb") as saved:
                saved.write(why.read_bytes())
            captured["links"][target] = {
                "workingDirectory": job["cwd"].relative_to(ROOT).as_posix(),
                "member": job["member"],
                "objectsInLinkOrder": [item["path"] for item in job["objects"]],
                "argv": command,
                "linkStderr": link.stderr.decode(errors="replace"),
                "stripStderr": stripped.stderr.decode(errors="replace"),
                "replayUnstripped": raw_output,
                "matchesIndexedUnstripped": raw_output["sha256"] == job["oldUnstripped"],
                "stripSha": actual,
                "matchesReleaseHap": actual == job["expected"],
                "map": {**record(map_file, STAGE), "rawBytes": len(map_bytes), "rawSha256": sha(map_bytes)},
                "whyExtract": record(why_file, STAGE),
            }
            status = "matches" if actual == job["expected"] else "differs from"
            print(f"{target} {status} the Release HAP", flush=True)
        captured["scratchBytesRemoved"] = sum(path.stat().st_size for path in scratch.iterdir())
    require(not scratch.exists(), f"Temporary link outputs remain at {scratch}")
    json_write(RECEIPT, captured)


def read_archive(path, wanted):
    data = path.read_bytes()
    require(data.startswith(b"!<arch>\n"), f"Expected a regular archive at {path}")
    offset = 8
    long_names = b""
    found = {}
    order = 0
    while offset < len(data):
        header = data[offset:offset + 60]
        require(len(header) == 60 and header[-2:] == b"\x60\n", f"Invalid archive header at {path} offset {offset}")
        tag = header[:16].rstrip()
        size = int(header[48:58])
        start = offset + 60
        offset = start + size + size % 2
        require(start + size <= len(data), f"Truncated archive member at {path}")
        if tag == b"//":
            long_names = data[start:start + size]
            continue
        if tag in (b"/", b"/SYM64/"):
            continue
        if tag.startswith(b"/") and tag[1:].isdigit():
            name_start = int(tag[1:])
            name_end = long_names.find(b"/\n", name_start)
            require(name_end > name_start, f"Invalid long archive name at {path}")
            tag = long_names[name_start:name_end]
        elif tag.startswith(b"#1/"):
            name_size = int(tag[3:])
            tag = data[start:start + name_size].rstrip(b"\0")
            start += name_size
            size -= name_size
        order += 1
        name = tag.decode("utf-8").removesuffix("/")
        if name in wanted:
            require(name not in found, f"Ambiguous member {name} in {path}")
            found[name] = {"archiveOrder": order, "dataOffset": start, "bytes": size, "sha256": sha(data[start:start + size])}
    require(wanted == found.keys(), f"Missing members in {path} {sorted(wanted - found.keys())}")
    return {"bytes": len(data), "sha256": sha(data), "members": found}


def verify_links(inputs, jobs, capture_receipt):
    require(capture_receipt["kind"] == "release-link-replay" and capture_receipt["inputs"] == inputs,
            "Current inputs differ from the link replay receipt")
    links = capture_receipt["links"]
    require(links.keys() == jobs.keys(), "Expected all four link outputs")
    extractions = {}
    requested = {}
    for target, job in jobs.items():
        row = links[target]
        require(row["matchesReleaseHap"] and row["stripSha"] == job["expected"] and row["member"] == job["member"],
                f"Stripped replay differs from the Release HAP at {target}")
        require(row["workingDirectory"] == job["cwd"].relative_to(ROOT).as_posix()
                and row["objectsInLinkOrder"] == [item["path"] for item in job["objects"]],
                f"Frozen link operands differ at {target}")
        argv = row["argv"][:-2]
        argv[argv.index("-o") + 1] = job["argv"][job["argv"].index("-o") + 1]
        require(argv == job["argv"] and row["argv"][-2].startswith("--Map=")
                and row["argv"][-1].startswith("--why-extract="), f"Frozen argument list differs at {target}")
        map_file = STAGE / f"{target}.map.gz"
        why_file = STAGE / f"{target}.why-extract.tsv"
        map_info = row["map"]
        raw_map = gzip.decompress(map_file.read_bytes())
        require(map_info == {**record(map_file, STAGE), "rawBytes": len(raw_map), "rawSha256": sha(raw_map)},
                f"Linker map changed at {map_file}")
        require(row["whyExtract"] == record(why_file, STAGE), f"Linker extraction log changed at {why_file}")
        rows = why_file.read_text(encoding="utf-8").splitlines()
        require(rows and rows[0].split("\t") == ["reference", "extracted", "symbol"],
                f"Unexpected linker extraction header at {why_file}")
        ordered = []
        for ordinal, line in enumerate(rows[1:], 1):
            reference, extracted, symbol = line.split("\t")
            archive, separator, member = extracted.rpartition("(")
            require(separator and member.endswith(")") and archive.endswith(".a"), f"Unknown extraction {extracted}")
            path = Path(archive)
            require(path.is_absolute(), f"The linker reported a relative SDK archive {path}")
            path = path.resolve(strict=True)
            require(path.is_relative_to(SDK), f"Extracted archive is outside the pinned SDK at {path}")
            key = "$SDK_NATIVE/" + path.relative_to(SDK).as_posix()
            member = member[:-1]
            requested.setdefault(key, set()).add(member)
            ordered.append({"ordinal": ordinal, "reference": reference, "archive": key, "member": member, "symbol": symbol})
        require(ordered, f"No archive extractions were recorded for {target}")
        extractions[target] = ordered
    known = {item["path"]: item["sha256"] for rows in inputs["sdkInputs"].values() for item in rows}
    archives = {}
    for key, wanted in sorted(requested.items()):
        path = resolve_record({"path": key})
        archives[key] = read_archive(path, wanted)
        require(archives[key]["sha256"] == known.get(key), f"Extracted archive differs from the delivery index at {path}")
    return {"sdkVersion": inputs["sdkVersion"], "extractionOrder": extractions, "archives": archives}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group(required=True)
    modes.add_argument("--capture", action="store_true", help="Record four links in an empty capture folder")
    modes.add_argument("--check", action="store_true", help="Verify the retained evidence and its local inputs")
    options = parser.parse_args()
    try:
        inputs, jobs = preflight()
        if options.capture:
            capture(inputs, jobs)
        receipt = json.loads(RECEIPT.read_bytes())
        members = verify_links(inputs, jobs, receipt)
        if options.capture:
            json_write(MEMBERS, members)
        else:
            require(json.loads(MEMBERS.read_bytes()) == members, f"Archive attribution differs at {MEMBERS}")
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Release link verification stopped. {error}\n")
    total = sum(len(rows) for rows in members["extractionOrder"].values())
    print(f"Verified four Release ELF matches and {total} ordered SDK archive extractions.")


if __name__ == "__main__":
    main()

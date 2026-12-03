"""Read existing HAPs, build records, and source inputs. Emit the review index."""

import argparse
import ctypes
from datetime import datetime
import errno
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tarfile
import zipfile


STAGE = Path(__file__).resolve().parent
REPO = next(
    (parent for parent in STAGE.parents
     if (parent / "AppScope/app.json5").is_file() and (parent / "scripts/env.ps1").is_file()),
    None,
)
if REPO is None:
    raise SystemExit(f"HyPlayer repository markers were not found above {STAGE}")
F303 = REPO / ".tmp/s12-pixelmap-main-20261123"
SOURCE_MANIFEST = F303 / "source-after-build.sha256"
DELTA = REPO / "docs/evidence/artifacts/x11-native-delta-f303a4c9/native-delta.json"
VENDOR = REPO / "entry/src/main/cpp/thirdparty"
BASE = "ffmpeg-9.0.2"
SOURCE = VENDOR / f"sources/{BASE}.tar.xz"
SOURCE_SHA = "8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e"
FFMPEG_LIBS = ("libavcodec.so.63", "libavformat.so.63", "libavutil.so.61", "libswresample.so.7")
APP_LIBS = ("libcapability.so", "libsubtitlepgs.so")
ABIS = ("arm64-v8a", "x86_64")
PACKAGE_SHAS = {
    "debug": "f303a4c9309a998ecc4e5e6806e8dcbf5044e36160c8b3b81ebd70e7f8b38ea5",
    "release": "2e3b9c664f20490275c1ccf4719fe3cd10223fceb9c8992e4b92956158b18105",
}
WINDOWS = {
    "debug": ("2026-11-23T22:05:10.440+08:00", "2026-11-23T22:06:24.684+08:00"),
    "release": ("2026-11-23T22:06:36.173+08:00", "2026-11-23T22:07:44.220+08:00"),
}


def file_info(path, sdk=None):
    with path.open("rb") as file:
        digest = hashlib.file_digest(file, "sha256").hexdigest()
    path = path.resolve(strict=True)
    displayed = "$SDK_NATIVE/" + path.relative_to(sdk).as_posix() if sdk else path.relative_to(REPO).as_posix()
    return {"path": displayed, "bytes": path.stat().st_size, "sha256": digest}


def run(argv, cwd=REPO, **options):
    try:
        return subprocess.run(argv, cwd=cwd, check=True, capture_output=True, **options)
    except FileNotFoundError as error:
        raise FileNotFoundError(error.errno, error.strerror, argv[0]) from error


def windows_args(command):
    split = ctypes.windll.shell32.CommandLineToArgvW
    split.argtypes = [ctypes.c_wchar_p, ctypes.POINTER(ctypes.c_int)]
    split.restype = ctypes.POINTER(ctypes.c_wchar_p)
    free = ctypes.windll.kernel32.LocalFree
    free.argtypes = [ctypes.c_void_p]
    free.restype = ctypes.c_void_p
    count = ctypes.c_int()
    result = split(command, ctypes.byref(count))
    if not result:
        raise OSError("CommandLineToArgvW failed")
    try:
        return [result[i] for i in range(count.value)]
    finally:
        free(ctypes.cast(result, ctypes.c_void_p))


def package_index(delta):
    packages, native = {}, {}
    marks = ("license", "licence", "copying", "notice")
    for mode, package_sha in PACKAGE_SHAS.items():
        role = "sdk-debug-signed" if mode == "debug" else "unsigned-release"
        filename = delta["baselineAndCandidate"]["f303-debug-signed" if mode == "debug" else "f303-release-unsigned"]["path"]
        hap = REPO / filename
        packages[mode] = {**file_info(hap), "role": role}
        assert packages[mode]["sha256"] == package_sha
        with zipfile.ZipFile(hap) as archive:
            names = archive.namelist()
            packages[mode]["licenseNamedFiles"] = [
                name for name in names if Path(name).name.lower().startswith(marks)
            ]
            expected = {f"libs/{abi}/{name}" for abi in ABIS for name in FFMPEG_LIBS + APP_LIBS}
            assert {name for name in names if name.startswith("libs/") and not name.endswith("/")} == expected
            assert len([name for name in names if name in expected]) == len(expected)
            for abi in ABIS:
                for name in FFMPEG_LIBS + APP_LIBS:
                    member = f"libs/{abi}/{name}"
                    payload = archive.read(member)
                    row = delta["abis"][abi][f"{mode}Native"][name]
                    assert payload.startswith(b"\x7fELF")
                    assert (hashlib.sha256(payload).hexdigest(), len(payload)) == (row["sha256"], row["bytes"])
                    native.setdefault(abi, {}).setdefault(name, {})[mode] = {"member": member, **row}
    return packages, native


def sdk_archive(filename, search):
    path = next((folder / filename for folder in search if (folder / filename).is_file()), None)
    if path is None:
        raise FileNotFoundError(errno.ENOENT, "SDK archive absent from linker search paths", filename)
    return path


def sdk_link_inputs(argv, graph, sdk):
    dry_run = run([argv[0], "-###", *argv[1:]], cwd=graph, text=True).stderr
    linker_line, = (line.strip() for line in dry_run.splitlines() if "ld.lld" in line and '"-shared"' in line)
    linker = windows_args(linker_line)
    search = [Path(arg[2:]) for arg in linker if arg.startswith("-L")]
    requests = ["-lc++", "-lc++abi", "-l:libunwind.a"]
    resolved = {}
    for option in requests:
        assert option in linker
        if option == "-l:libunwind.a":
            filename = option.removeprefix("-l:")
        else:
            assert linker.index("-Bstatic") < linker.index(option) < linker.index("-Bdynamic")
            filename = "lib" + option.removeprefix("-l") + ".a"
        path = sdk_archive(filename, search)
        resolved[option] = file_info(path, sdk)
        with path.open("rb") as source:
            archive_magic = source.read(8)
        if archive_magic.startswith(b"INPUT("):
            script = path.read_text(encoding="ascii").strip()
            referenced = re.fullmatch(r"INPUT\(\s*-l([^\s)]+)\s+-l([^\s)]+)\s*\)", script)
            assert referenced, script
            resolved[option]["linkerScript"] = script
            resolved[option]["scriptInputs"] = [
                file_info(sdk_archive(f"lib{sub}.a", search), sdk)
                for sub in referenced.groups()
            ]
        else:
            assert archive_magic == b"!<arch>\n", path
    named_archives_and_crt = sorted({arg for arg in linker if Path(arg).is_absolute() and arg.endswith((".o", ".a"))})
    named_files = [file_info(Path(arg), sdk) for arg in named_archives_and_crt]
    return {"driverDryRun": linker_line, "archiveLookup": resolved, "explicitSdkObjectsAndArchives": named_files}


def app_link_index(mode, abi, native, sdk, frozen):
    graph = REPO / "entry/.cxx/default/default" / mode / abi
    cmake_output = REPO / "entry/build/default/intermediates"
    ninja = sdk / "build-tools/cmake/bin/ninja.exe"
    strip = sdk / "llvm/bin/llvm-strip.exe"
    ninja_log = (graph / ".ninja_log").read_text(encoding="utf-8").splitlines()[1:]
    logged = {row.split("\t")[3]: row.split("\t")[4] for row in ninja_log if len(row.split("\t")) == 5}
    first, last = (datetime.fromisoformat(x) for x in WINDOWS[mode])
    result = {
        "graph": [file_info(graph / name) for name in ("build.ninja", "CMakeFiles/rules.ninja", ".ninja_log")],
        "units": {},
    }
    for name in APP_LIBS:
        query = run([ninja, "-C", graph, "-t", "commands", name], text=True).stdout.splitlines()
        link, = [line for line in query if " -shared " in line and name in line]
        clang_command = link.split("&&", 1)[1].rsplit("&&", 1)[0].strip()
        argv = windows_args(clang_command)
        objects = [arg for arg in argv if arg.endswith(".o")]
        assert len(objects) == (2 if name == "libcapability.so" else 4)
        assert all(obj in logged for obj in objects)
        compiled = []
        for obj in objects:
            obj_path = graph / obj
            built = datetime.fromtimestamp(obj_path.stat().st_mtime, first.tzinfo)
            assert first <= built <= last, (obj_path, built)
            command, = (line for line in query if " -c " in line and obj in line)
            source = Path(windows_args(command)[-1])
            assert source.suffix == ".cpp", source
            source_record = file_info(source)
            assert frozen[source_record["path"]] == source_record["sha256"]
            compiled.append({
                **file_info(obj_path),
                "modified": built.isoformat(timespec="seconds"),
                "ninjaCommandHash": logged[obj],
                "compileCommand": command,
                "source": source_record,
            })
        output = Path(argv[argv.index("-o") + 1])
        unit = {
            "workingDirectory": graph.relative_to(REPO).as_posix(),
            "linkCommand": link,
            "ninjaCommandHash": logged[output.as_posix()],
            "objects": compiled,
            "sdkLinkInputs": sdk_link_inputs(argv, graph, sdk),
        }
        if mode == "release":
            assert first <= datetime.fromtimestamp(output.stat().st_mtime, first.tzinfo) <= last
            packaged = native[abi][name][mode]
            stripped = cmake_output / "stripped_native_libs/default" / abi / name
            assert file_info(stripped)["sha256"] == packaged["sha256"]
            stripped_stdout = run([strip, "--strip-all", "-o", "-", output]).stdout
            assert len(stripped_stdout) == packaged["bytes"]
            assert hashlib.sha256(stripped_stdout).hexdigest() == packaged["sha256"]
            unit["packageBinding"] = {
                "unstripped": file_info(output),
                "hvigorStripped": file_info(stripped),
                "stdoutStripFlag": "--strip-all",
                "stripMatchesHap": True,
            }
        else:
            unit["packageBinding"] = {
                "record": "Same-mode build window and logged Ninja inputs. Shared output path contains Release after the next build.",
                "debugUnstrippedRetained": False,
            }
        result["units"][name] = unit
    return result


def vendor_index(native):
    source = file_info(SOURCE)
    assert source["sha256"] == SOURCE_SHA
    source["officialUrl"] = f"https://ffmpeg.org/releases/{BASE}.tar.xz"
    licenses = []
    with tarfile.open(SOURCE, "r:xz") as archive:
        version = archive.extractfile(f"{BASE}/RELEASE").read().decode("ascii").strip()
        assert version == "9.0.2"
        for name in ("COPYING.LGPLv2.1", "COPYING.LGPLv3", "LICENSE.md"):
            license_copy = file_info(VENDOR / "licenses/ffmpeg" / name)
            member = f"{BASE}/{name}"
            assert hashlib.sha256(archive.extractfile(member).read()).hexdigest() == license_copy["sha256"]
            licenses.append({**license_copy, "sourceMember": member})
    scripts = [REPO / f"scripts/native/{name}" for name in ("build-ffmpeg.sh", "common.sh", "build-all.sh", "verify-elf.sh")]
    scripts.extend(sorted((REPO / "scripts/native/toolchain").glob("ohos-*.sh")))
    configurations = {}
    for abi in ABIS:
        base = VENDOR / abi / "build-info"
        configs = base / "ffmpeg"
        full_configure_line = (configs / "config.log").read_text(encoding="utf-8").splitlines()[0]
        config_header = (configs / "config.h").read_text(encoding="utf-8")
        flags = dict(re.findall(r"^#define (CONFIG_(?:GPL|NONFREE|VERSION3|NETWORK)) ([01])$", config_header, flags=re.MULTILINE))
        assert flags == dict.fromkeys(("CONFIG_GPL", "CONFIG_NONFREE", "CONFIG_VERSION3", "CONFIG_NETWORK"), "0")
        assert 'FFMPEG_LICENSE "LGPL version 2.1 or later"' in config_header
        for flag in ("--disable-gpl", "--disable-nonfree", "--disable-network", "--disable-autodetect", "--enable-shared", "--disable-static"):
            assert flag in full_configure_line.split()
        work = VENDOR / f"_work/src/{BASE}-{abi}"
        assert not work.exists()
        old_logs = REPO / "docs/evidence/s1-native/logs"
        build_log = old_logs / f"ffmpeg-{abi}-build.log"
        lines = build_log.read_text(encoding="utf-8").splitlines()
        vendor_libraries = {}
        for name in FFMPEG_LIBS:
            pinned = file_info(VENDOR / abi / "lib" / name)
            assert all(pinned["sha256"] == native[abi][name][mode]["sha256"] for mode in PACKAGE_SHAS)
            lib = name.split(".", 1)[0]
            ordinary_log = re.fullmatch(r"LD\s+" + re.escape(f"{lib}/{name}"), next(line for line in lines if line.startswith("LD\t") and line.endswith("/" + name)))
            assert ordinary_log
            observed = set()
            for line in lines:
                rule = re.fullmatch(r"(?:CC|AS|X86ASM)\s+(" + lib + r"/\S+\.o)", line)
                if rule:
                    observed.add(rule.group(1))
            assert observed
            vendor_libraries[name] = {
                "installedLibrary": pinned,
                "archivedLinkTargetLine": ordinary_log.group(),
                "objectOutputsInHistoricalBuildLog": sorted(observed),
                "productionObjectBytesRetained": False,
                "finalRelinkResponseFileRetained": False,
            }
        configurations[abi] = {
            "records": [file_info(base / "ffmpeg.txt"), *[file_info(configs / name) for name in ("config.h", "config_components.h", "config.mak", "config.log")]],
            "configureCommand": full_configure_line.removeprefix("# "),
            "configurationFlags": flags,
            "originalBuildLogs": [file_info(old_logs / f"ffmpeg-{abi}-configure.log"), file_info(build_log)],
            "missingProductionWorkDirectory": work.relative_to(REPO).as_posix(),
            "libraries": vendor_libraries,
        }
    return {"source": source, "licenses": licenses, "scripts": [file_info(path) for path in scripts], "abis": configurations}


def fixture_comparison(vendor):
    roots = {
        "arm64-v8a": (
            ".tmp/ge4-hap-relink-20261123/native-rebuild",
            ".tmp/ge4-relink-proof/ffmpeg",
            ".tmp/ge4-relink-recheck/ffmpeg",
        ),
        "x86_64": (".tmp/ge4-x86-runtime/ffmpeg",),
    }
    fixtures = []
    for abi, folders in roots.items():
        for folder in folders:
            work = REPO / folder / f"entry/src/main/cpp/thirdparty/_work/src/{BASE}-{abi}"
            config = work / "ffbuild/config.log"
            configure = config.read_text(encoding="utf-8").splitlines()[0]
            marker = re.search(r"--extra-version=[^\s]+", configure).group()
            comparison = {}
            for name, vendor_row in vendor["abis"][abi]["libraries"].items():
                output = file_info(work / name.split(".", 1)[0] / name)
                assert output["sha256"] != vendor_row["installedLibrary"]["sha256"]
                comparison[name] = output
            fixtures.append({
                "abi": abi,
                "configureRecord": file_info(config),
                "extraVersionArgument": marker,
                "outputsWithDifferentHashesFromProduction": comparison,
            })
    return fixtures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sdk-native", required=True, type=Path)
    parser.add_argument("--check", action="store_true")
    if not __debug__:
        parser.error("Disable Python optimization. The verifier requires assertions.")
    args = parser.parse_args()
    sdk = args.sdk_native.resolve(strict=True)
    packages, native = package_index(json.loads(DELTA.read_text(encoding="utf-8")))
    vendor = vendor_index(native)
    frozen = {path: sha for sha, path in
              (row.split("  ", 1) for row in SOURCE_MANIFEST.read_text(encoding="utf-8").splitlines())}
    assert len(frozen) == 2062
    production = {
        mode: {abi: app_link_index(mode, abi, native, sdk, frozen) for abi in ABIS}
        for mode in PACKAGE_SHAS
    }
    records = [
        DELTA, SOURCE_MANIFEST, F303 / "build-evidence.json", F303 / "build-times.log",
        F303 / "package-debug-proof.json", F303 / "package-release-proof.json",
        REPO / "docs/evidence/GE4-HAP-relink-20261123.md",
        REPO / "docs/evidence/artifacts/ge4-relink-verification-excerpt.txt",
        REPO / "scripts/native/verify-hap-relink.py",
        REPO / "entry/src/main/cpp/capability/CMakeLists.txt",
        REPO / "entry/src/main/cpp/subtitlepgs/CMakeLists.txt",
        REPO / "entry/src/main/cpp/subtitlepgs/relro-padding.ld",
    ]
    references = [file_info(path) for path in records]
    assert references[1]["sha256"] == "b220bb80724883ee9084747702d953318b533b6b12dfb8d81d93dce4fceb49e4"
    for reference in references:
        if reference["path"] in frozen:
            assert frozen[reference["path"]] == reference["sha256"]
    sdk_metadata = json.loads((sdk / "oh-uni-package.json").read_text(encoding="utf-8"))
    assert sdk_metadata["version"] == "26.0.0.105"
    report = {
        "reviewDate": "2026-11-24",
        "packages": packages,
        "nativeHapEntries": native,
        "ffmpeg": vendor,
        "historicalFixtureComparisons": fixture_comparison(vendor),
        "appNativeBuild": production,
        "sdkVersion": sdk_metadata["version"],
        "sdk": [file_info(sdk / name, sdk) for name in (
            "oh-uni-package.json", "NOTICE.txt", "llvm/NOTICE", "llvm/bin/llvm-strip.exe"
        )],
        "references": references,
    }
    output = STAGE / "delivery-index.json"
    content = (json.dumps(report, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    if args.check:
        assert output.read_bytes() == content, "Review index differs from the current local artifacts"
    else:
        output.write_bytes(content)
    objects = sum(len(unit["objects"]) for builds in production.values() for build in builds.values() for unit in build["units"].values())
    print(f"PASS: {len(packages)} HAPs, 24 ELF entry hashes, 8 pinned FFmpeg inputs, {objects} app objects, 4 Release strip byte comparisons, 3 upstream license texts.")


if __name__ == "__main__":
    try:
        main()
    except FileNotFoundError as error:
        raise SystemExit(f"Required verification input is missing at {error.filename}") from None

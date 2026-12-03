#!/usr/bin/env python3
"""Inventory the native members of a digest-pinned HyPlayer debug HAP."""

import argparse
import hashlib
import io
import json
import re
import shlex
import subprocess
import tarfile
from collections import Counter
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import BadZipFile, ZipFile


NATIVE = "entry/src/main/cpp"
THIRD_PARTY = f"{NATIVE}/thirdparty"
ABIS = {
    "arm64-v8a": ("AArch64", "aarch64-linux-ohos"),
    "x86_64": ("Advanced Micro Devices X86-64", "x86_64-linux-ohos"),
}
VENDOR = {"libavcodec.so.63", "libavformat.so.63", "libavutil.so.61", "libswresample.so.7"}
APP = {
    "libcapability.so": ("capability/",),
    "libsubtitlepgs.so": ("subtitlepgs/", "networkdemux/ReadOnlyAvio"),
}
LICENSE = "LGPL-2.1-or-later"
CONFIG = {
    "CONFIG_GPL": "0", "CONFIG_NONFREE": "0", "CONFIG_VERSION3": "0", "CONFIG_NETWORK": "0",
    "CONFIG_SHARED": "1", "CONFIG_STATIC": "0", "CONFIG_LIBASS": "0",
    "CONFIG_FILE_PROTOCOL": "1", "CONFIG_PIPE_PROTOCOL": "1",
}
ELF_MEMBER = re.compile(r"libs/([^/]+)/([^/]+\.so(?:\.\d+)*)")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def checked(path, expected):
    data = path.read_bytes()
    require(sha(data) == expected, f"SHA-256 differs for {path}")
    return data


def manifest(data):
    rows = [line.split("  ", 1) for line in data.decode("utf-8").splitlines()]
    pins = {path: digest for digest, path in rows}
    require(len(pins) == len(rows), "SHA-256 manifest repeats a path.")
    return pins


def read_members(data):
    with ZipFile(io.BytesIO(data)) as archive:
        members = [info for info in archive.infolist() if not info.is_dir()]
        duplicates = [name for name, count in Counter(x.filename for x in members).items() if count > 1]
        require(not duplicates, f"HAP repeats members {duplicates}")
        return {info.filename: archive.read(info) for info in members}


def inspect_elf(readelf, scratch, name, data, machine):
    output = scratch / name
    output.write_bytes(data)
    notes = subprocess.run(
        [str(readelf), "-h", "-d", "-n", str(output)], capture_output=True, text=True, check=True
    ).stdout
    require(re.search(r"^\s*Class:\s*ELF64\s*$", notes, re.MULTILINE), f"{name} expected ELF64")
    require(re.search(r"^\s*Type:\s*DYN\b", notes, re.MULTILINE), f"{name} expected a shared object")
    require(re.search(r"^\s*Machine:\s*" + re.escape(machine) + r"\s*$", notes, re.MULTILINE),
            f"{name} expected {machine}")
    require(re.findall(r"\(SONAME\).*?\[([^\]]+)\]", notes) == [name], f"SONAME differs for {name}")
    info = {"machine": machine, "soname": name, "needed": re.findall(r"\(NEEDED\).*?\[([^\]]+)\]", notes)}
    build_id = re.search(r"Build ID: ([0-9a-f]+)", notes)
    if build_id:
        info["gnuBuildId"] = build_id[1]
    return info


def inventory(repo, sdk, inputs):
    evidence = {key: checked(repo / item["path"], item["sha256"]) for key, item in inputs.items()}
    build = json.loads(evidence["debugPackageProof"])
    require(build["sha256"] == inputs["unsignedHap"]["sha256"] and build["mode"] == "debug",
            "Build receipt does not identify the pinned unsigned debug HAP.")
    pins = manifest(evidence["sourceManifest"])
    sign_log = evidence["signVerification"]
    log_encoding = "utf-16" if sign_log.startswith((b"\xff\xfe", b"\xfe\xff")) else "utf-8-sig"
    require(re.search(f"SDK verification passed, SHA256 {inputs['signedHap']['sha256']}",
                      sign_log.decode(log_encoding), re.IGNORECASE),
            "Signing receipt does not identify the pinned signed HAP.")

    def material(path):
        require(path in pins, f"The build source manifest has no entry for {path}")
        return checked(repo / path, pins[path])

    signed = read_members(evidence["signedHap"])
    unsigned = read_members(evidence["unsignedHap"])
    require(all(signed.get(path) == data for path, data in unsigned.items()),
            "An unsigned HAP member is missing or has different bytes after signing.")
    app = json.loads(signed["module.json"])["app"]
    sdk_record = json.loads((sdk / "oh-uni-package.json").read_bytes())
    require(app["debug"] is True and app["compileSdkVersion"] == sdk_record["version"],
            "Expected a debug HAP and its recorded Native SDK version.")
    native = {abi: {} for abi in ABIS}
    for path, data in sorted(signed.items()):
        elf = data.startswith(b"\x7fELF")
        if elf or re.search(r"\.so(?:\.|$)", Path(path).name):
            member = ELF_MEMBER.fullmatch(path)
            require(elf and member is not None and member[1] in ABIS, f"Unrecognized native HAP member {path}")
            native[member[1]][member[2]] = data
    for abi, files in native.items():
        require(set(files) == VENDOR | APP.keys(), f"Native names differ for {abi}: {', '.join(files)}")

    profile = "entry/build-profile.json5"
    require(b"-DOHOS_STL=c++_static" in material(profile), "The pinned profile lacks c++_static.")
    app_sources = {
        name: [path for path in pins if any(path.startswith(f"{NATIVE}/{prefix}") for prefix in prefixes)]
        for name, prefixes in APP.items()
    }
    for paths in app_sources.values():
        require(paths, "An app-owned library lacks its CMake source inputs.")
        for path in paths:
            material(path)

    sdk_notice = sdk / "llvm/NOTICE"
    notice = sdk_notice.read_bytes()
    require(b"The LLVM Project is under the Apache License v2.0 with LLVM Exceptions" in notice,
            "The installed LLVM NOTICE does not contain its expected license header.")
    report = {
        "scope": "Native ELF inventory for the pinned signed debug HAP",
        "inputs": inputs,
        "unsignedEntryCount": len(unsigned),
        "signedAddedEntries": sorted(signed.keys() - unsigned.keys()),
        "sourceManifestEntryCount": len(pins),
        "app": {key: app[key] for key in ("bundleName", "versionName", "versionCode", "debug", "compileSdkVersion",
                                          "minAPIVersion", "targetAPIVersion")},
        "sdkToolchain": {
            "sdkVersion": sdk_record["version"],
            "appCxxLinkSetting": "c++_static",
            "appCxxLinkSettingSource": {"path": profile, "sha256": pins[profile]},
            "availableLlvmNotice": {"sdkRelativePath": "llvm/NOTICE", "sha256": sha(notice)},
            "staticArchiveMemberAttribution": "pending",
        },
        "abis": {},
    }

    results = {}
    readelf = sdk / "llvm/bin/llvm-readelf.exe"
    with TemporaryDirectory(prefix="hyplayer-native-sbom-") as temp:
        for abi, files in native.items():
            prefix = f"{THIRD_PARTY}/{abi}"
            build_info = f"{prefix}/build-info"
            record_path = f"{build_info}/ffmpeg.txt"
            record = dict(line.split("=", 1) for line in material(record_path).decode().splitlines() if "=" in line)
            version = record["version"]
            source = f"{THIRD_PARTY}/sources/ffmpeg-{version}.tar.xz"
            source_archive = material(source)
            require(sha(source_archive) == record["source_sha256"] and record["license"].split()[0] == LICENSE and
                    record["abi"] == abi and record["sdk_metadata"] == app["compileSdkVersion"],
                    f"FFmpeg source, license or build metadata differ for {abi}")
            license_files = {}
            with tarfile.open(fileobj=io.BytesIO(source_archive), mode="r:xz") as upstream:
                for name in ("COPYING.LGPLv2.1", "COPYING.LGPLv3", "LICENSE.md"):
                    path = f"{THIRD_PARTY}/licenses/ffmpeg/{name}"
                    upstream_file = upstream.extractfile(f"ffmpeg-{version}/{name}")
                    require(upstream_file is not None and material(path) == upstream_file.read(),
                            f"FFmpeg license text differs from source archive for {name}")
                    license_files[path] = pins[path]
            config_paths = [record_path, *(f"{build_info}/ffmpeg/{name}" for name in
                            ("config.h", "config_components.h", "config.mak", "config.log"))]
            config_text = "\n".join(material(path).decode("utf-8", errors="replace") for path in config_paths[1:3])
            for flag, value in CONFIG.items():
                require(re.search(rf"^#define {flag} {value}$", config_text, re.MULTILINE),
                        f"FFmpeg configuration differs for {abi} {flag}")
            for path in config_paths[3:]:
                material(path)
            artifact_path = f"{prefix}/ARTIFACTS.sha256"
            vendor_pins = manifest(material(artifact_path))
            vendor_hashes = {name: sha(files[name]) for name in sorted(VENDOR)}
            require(vendor_hashes == build["native"][abi]["vendorFiles"] and
                    all(vendor_pins.get(f"lib/{name}") == digest for name, digest in vendor_hashes.items()),
                    f"Packaged FFmpeg files differ from the build receipt or native manifest for {abi}")
            require(sha(files["libsubtitlepgs.so"]) == build["native"][abi]["bridgeSha256"],
                    f"Subtitle bridge differs from the debug package receipt for {abi}")

            machine, triplet = ABIS[abi]
            details = {}
            for name, data in files.items():
                info = inspect_elf(readelf, Path(temp), name, data, machine)
                info.update(path=f"libs/{abi}/{name}", bytes=len(data), sha256=sha(data))
                if name in VENDOR:
                    require(b"LGPL version 2.1 or later\0" in data, f"Missing FFmpeg license label in {info['path']}")
                    info["embeddedLicenseLabel"] = "LGPL version 2.1 or later"
                else:
                    info["sourceManifestPins"] = {path: pins[path] for path in app_sources[name]}
                    binding_path = f"{NATIVE}/{APP[name][0]}types/{Path(name).stem}/oh-package.json5"
                    binding = json.loads(material(binding_path))
                    require(binding["name"] == name, f"NAPI binding name differs for {name}")
                    info["bindingPackageVersion"] = binding["version"]
                details[name] = info
            external = sorted({dep for info in details.values() for dep in info["needed"]} - files.keys())
            libdir = sdk / "sysroot/usr/lib" / triplet
            platform = {name: sorted(path.relative_to(sdk).as_posix() for path in libdir.rglob(name))
                        for name in external}
            require(all(platform.values()), f"SDK sysroot lacks an external ELF dependency for {abi}")

            # The current compiler-wrapper filename is portable across workspaces.
            flags = [
                "--cc=" + Path(flag[5:]).name if flag.startswith("--cc=") else flag
                for flag in shlex.split(record["configure_or_cmake"])
            ]
            ffmpeg = {
                "version": version, "sourceUrl": f"https://ffmpeg.org/releases/ffmpeg-{version}.tar.xz",
                "source": {"path": source, "sha256": pins[source]},
                "license": LICENSE, "licenseFiles": license_files, "configureFlags": flags,
                "configuration": CONFIG, "configPins": {path: pins[path] for path in config_paths},
                "artifactManifest": {"path": artifact_path, "sha256": pins[artifact_path]},
                "clang": record["clang"],
            }
            report["abis"][abi] = {"ffmpeg": ffmpeg, "bundledFiles": details, "sdkExternalStubs": platform}
            results[f"SBOM-{abi}.cdx.json"] = bom(abi, app, details, platform, ffmpeg, inputs)
    return {"native-provenance.json": report, **results}


def properties(**values):
    return [{"name": f"hyplayer:{key}", "value": str(value)} for key, value in values.items()]


def digest_fields(value):
    return [{"alg": "SHA-256", "content": value}]


def bom(abi, app, details, platform, ffmpeg, inputs):
    root_ref = "hap:" + abi
    ffmpeg_ref = "ffmpeg:" + abi
    files = {}
    external = {}
    for name, info in details.items():
        files[name] = {
            "type": "file", "bom-ref": info["path"], "name": name, "hashes": digest_fields(info["sha256"]),
            "properties": properties(path=info["path"], abi=abi, sizeBytes=info["bytes"],
                                     origin="FFmpeg" if name in VENDOR else "HyPlayer application source"),
        }
        if name in APP:
            files[name]["properties"].extend(properties(bindingPackageVersion=info["bindingPackageVersion"],
                                                         licenseStatus="Application license not recorded"))
    for name in platform:
        external[name] = {
            "type": "library", "bom-ref": "sdk:" + name, "name": name,
            "properties": properties(origin="SDK external runtime", bundled="false"),
        }
    source = {
        "type": "library", "bom-ref": ffmpeg_ref, "name": "FFmpeg", "version": ffmpeg["version"],
        "purl": "pkg:generic/ffmpeg@" + ffmpeg["version"], "licenses": [{"expression": LICENSE}],
        "externalReferences": [{"type": "source-distribution", "url": ffmpeg["sourceUrl"],
                                "hashes": digest_fields(ffmpeg["source"]["sha256"])}],
        "properties": properties(abi=abi, variant="base", supplierStatus="Binary supplier not recorded",
                                 configureFlags=shlex.join(ffmpeg["configureFlags"])),
        "components": [files[name] for name in sorted(VENDOR)],
    }
    nodes = files | external
    return {
        "$schema": "http://cyclonedx.org/schema/bom-1.6.schema.json",
        "bomFormat": "CycloneDX", "specVersion": "1.6", "version": 1,
        "metadata": {
            "lifecycles": [{"phase": "post-build"}],
            "component": {
                "type": "application", "bom-ref": root_ref, "name": app["bundleName"],
                "version": app["versionName"], "hashes": digest_fields(inputs["signedHap"]["sha256"]),
                "properties": properties(abi=abi, scope="Debug HAP native libraries",
                                         sourceManifestSha256=inputs["sourceManifest"]["sha256"]),
            },
        },
        "components": [source, *(files[name] for name in APP), *external.values()],
        "dependencies": [
            {"ref": root_ref, "dependsOn": [ffmpeg_ref, *(files[name]["bom-ref"] for name in APP)]},
            {"ref": ffmpeg_ref, "dependsOn": [files[name]["bom-ref"] for name in sorted(VENDOR)]},
            *({"ref": files[name]["bom-ref"], "dependsOn": [nodes[dep]["bom-ref"] for dep in info["needed"]]}
              for name, info in details.items()),
        ],
        "compositions": [{"aggregate": "incomplete", "assemblies": [root_ref]}],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path.cwd())
    parser.add_argument("--sdk-native", type=Path, required=True, help="Native SDK directory for the recorded build.")
    parser.add_argument("--inputs", type=Path, default=Path(__file__).with_name("inputs.json"))
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--check", action="store_true", help="Compare existing output files with regenerated bytes.")
    args = parser.parse_args()
    try:
        reports = inventory(args.repo.resolve(), args.sdk_native.resolve(), json.loads(args.inputs.read_bytes()))
        if not args.check:
            args.output.mkdir(parents=True, exist_ok=True)
        for filename, report in reports.items():
            path = args.output / filename
            data = (json.dumps(report, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
            if args.check:
                require(path.read_bytes() == data, f"Recomputed inventory differs from {path}")
            else:
                path.write_bytes(data)
    except (OSError, ValueError, BadZipFile, subprocess.CalledProcessError, KeyError) as err:
        parser.exit(1, f"{err}\n")
    print("Verified 6 bundled native libraries per ABI. " +
          ("Existing outputs match." if args.check else f"Wrote reports to {args.output}"))


if __name__ == "__main__":
    main()

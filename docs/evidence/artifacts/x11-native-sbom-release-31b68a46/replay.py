"""Reproduce the native inventory for the unsigned main Release HAP."""
import argparse
import gzip
import json
import re
import runpy
from pathlib import Path
from tempfile import TemporaryDirectory


OUTPUT = Path(__file__).resolve().parent
REPO = OUTPUT.parents[3]
ARTIFACTS = OUTPUT.parent
REFERENCE = ARTIFACTS / "x11-native-sbom-b28ab668"
LINK_REPLAY = ARTIFACTS / "ge4-release-app-linkmap-replay-20261125"
BUILD = REPO / ".tmp/v02-player-motion-haptics-sdk-20261126"
RELEASE = "31b68a4638dad6d963ce965b5ccf2626d0920438a717c59fdc7e220ab2a192c5"
SOURCE = "b83c4308d73177c0ad29ce3152c50aa5ec0772fedd286067c9da2b58fa22041c"
V02_SEAL = "89738c9415eb9e2ba8c60ba5166b23aa162ff615623302eb71bd0d697ca3df4f"
REFERENCE_SEAL = "37bf270f862432f6314de2b283c64b9e9c064f146325ef5b37aa387badb7fd2d"
K39_RECEIPT = "615605d8fd50daf7df27a7489b490e1bb61fff733a8b4b9c972a7e306144f9df"
LINK_REPLAY_SEAL = "c9858eecb2856e60eec6bff51986280ce76ef74930b8fa4fc5dc12b336e10c12"
TRACKED_FFMPEG_SWITCHES = {
    "CONFIG_NETWORK", "CONFIG_HLS_DEMUXER", "CONFIG_HLS_MUXER", "CONFIG_RTSP_DEMUXER", "CONFIG_RTSP_MUXER",
    "CONFIG_MBEDTLS", "CONFIG_TLS_PROTOCOL",
}


def generate(sdk):
    from hashlib import sha256

    def check(path, expected):
        data = path.read_bytes()
        if sha256(data).hexdigest() != expected:
            raise ValueError(f"Input digest differs for {path}")
        return data

    previous_pins = dict(
        (name, digest) for digest, name in
        (line.split(maxsplit=1) for line in check(REFERENCE / "SHA256SUMS", REFERENCE_SEAL).decode().splitlines())
    )
    for name, digest in previous_pins.items():
        check(REFERENCE / name, digest)
    prior = json.loads((REFERENCE / "native-provenance.json").read_bytes())
    helpers = runpy.run_path(str(REFERENCE / "native_sbom.py"))
    require, sha, read_members, inspect = (helpers[key] for key in ("require", "sha", "read_members", "inspect_elf"))
    native_path, vendor, app_libs = (helpers[key] for key in ("NATIVE", "VENDOR", "APP"))
    link_pins = helpers["manifest"](check(LINK_REPLAY / "SHA256SUMS.txt", LINK_REPLAY_SEAL))
    for name, digest in link_pins.items():
        check(LINK_REPLAY / name, digest)
    abi_links = json.loads((LINK_REPLAY / "replay-receipt.json").read_bytes())
    static_records = json.loads((LINK_REPLAY / "archive-members.json").read_bytes())

    build_pins = helpers["manifest"](check(BUILD / "SHA256SUMS", V02_SEAL))
    build_record = json.loads(check(BUILD / "build-receipt.json", build_pins["build-receipt.json"]))
    release_record = build_record["packages"]["release"]
    require(release_record["sha256"] == RELEASE and build_record["candidateSourceSha256"] == SOURCE,
            "Release build receipt differs")
    require(build_pins[release_record["file"]] == RELEASE and build_pins["combined-source.sha256"] == SOURCE,
            "Release bundle or source lock differs")
    release = check(BUILD / release_record["file"], RELEASE)
    require(len(release) == release_record["bytes"], "Release byte count differs")
    source_pins = helpers["manifest"](check(BUILD / "combined-source.sha256", SOURCE))
    k39 = json.loads(check(ARTIFACTS / "k39-v02-release-31b68a46/verification.json", K39_RECEIPT))
    require(k39["currentUnsignedReleaseSha256"] == RELEASE and not k39["officialReleaseSigned"],
            "K39 receipt differs")
    members = read_members(release)
    require(len(members) == k39["zipMembers"], "Release ZIP member count differs")
    app = json.loads(members["module.json"])["app"]
    raw_sdk = check(sdk / "oh-uni-package.json", build_record["pinnedSdkInputs"]["native/oh-uni-package.json"])
    sdk_version = json.loads(raw_sdk)["version"]
    require(app["debug"] is False and app["compileSdkVersion"] == sdk_version == build_record["sdkVersion"],
            "Release build mode or SDK version differs")
    require(static_records["sdkVersion"] == sdk_version, "Static archives come from a different SDK")
    expected_paths = {f"libs/{abi}/{name}" for abi in helpers["ABIS"] for name in vendor | app_libs.keys()}
    elf_paths = {path for path, data in members.items() if data.startswith(b"\x7fELF") or ".so" in Path(path).suffixes}
    require(elf_paths == expected_paths == k39["identicalNativeMembers"].keys(), "Native member set differs")
    for path in elf_paths:
        require(sha(members[path]) == k39["identicalNativeMembers"][path], f"K39 hash differs for {path}")

    profile = "entry/build-profile.json5"
    require(b"-DOHOS_STL=c++_static" in check(REPO / profile, source_pins[profile]), "C++ runtime setting differs")
    sdk_notice = sha((sdk / "llvm/NOTICE").read_bytes())
    require(sdk_notice == prior["sdkToolchain"]["availableLlvmNotice"]["sha256"], "SDK LLVM NOTICE differs")
    inputs = {
        "releaseHap": {"path": (BUILD / release_record["file"]).relative_to(REPO).as_posix(), "sha256": RELEASE},
        "buildSealSha256": V02_SEAL,
        "sourceManifest": {"path": (BUILD / "combined-source.sha256").relative_to(REPO).as_posix(), "sha256": SOURCE},
        "priorNativeProvenanceSha256": previous_pins["native-provenance.json"],
        "priorNativeSealSha256": REFERENCE_SEAL,
        "k39ReceiptSha256": K39_RECEIPT,
        "appLinkReplaySealSha256": LINK_REPLAY_SEAL,
        "appLinkReplaySha256": link_pins["replay-receipt.json"],
        "staticArchiveMembersSha256": link_pins["archive-members.json"],
    }
    report = {
        "scope": "Native ELF inventory for the pinned unsigned Release HAP",
        "inputs": inputs,
        "zipEntryCount": len(members),
        "app": {name: app[name] for name in prior["app"]},
        "sdkToolchain": {
            "sdkVersion": sdk_version,
            "appCxxLinkSetting": "c++_static",
            "appCxxLinkSettingSource": {"path": profile, "sha256": source_pins[profile]},
            "availableLlvmNotice": {"sdkRelativePath": "llvm/NOTICE", "sha256": sdk_notice},
            "staticArchiveMemberAttribution": "verified byte-identical native outputs from prior link replay",
        },
        "abis": {},
    }
    generated = {}
    with TemporaryDirectory(prefix="hyplayer-release-native-sbom-") as temporary:
        for abi, (machine, triplet) in helpers["ABIS"].items():
            historical = prior["abis"][abi]
            ffmpeg = historical["ffmpeg"]
            materials = ffmpeg["licenseFiles"] | ffmpeg["configPins"]
            materials[ffmpeg["source"]["path"]] = ffmpeg["source"]["sha256"]
            materials[ffmpeg["artifactManifest"]["path"]] = ffmpeg["artifactManifest"]["sha256"]
            for path, digest in materials.items():
                require(source_pins.get(path) == digest, f"Release FFmpeg provenance differs for {path}")
                check(REPO / path, digest)
            pinned_headers = "\n".join((REPO / name).read_text(encoding="utf-8") for name in ffmpeg["configPins"]
                                       if Path(name).name in ("config.h", "config_components.h"))
            switches = {}
            for flag in sorted(TRACKED_FFMPEG_SWITCHES):
                values = re.findall(rf"^#define {flag} ([01])$", pinned_headers, re.MULTILINE)
                require(values == ["0"], f"Previously reviewed FFmpeg feature changed for {abi}: {flag}")
                switches[flag] = 0
            details = {}
            static_archives = {}
            startup_objects = {}
            for item in abi_links["inputs"]["sdkInputs"][abi]:
                path = item["path"].removeprefix("$SDK_NATIVE/")
                if path.endswith(".o"):
                    data = check(sdk / path, item["sha256"])
                    require(len(data) == item["bytes"], f"SDK startup object size differs for {path}")
                    startup_objects[path] = {"sha256": item["sha256"], "bytes": item["bytes"]}
            require({Path(path).name for path in startup_objects} ==
                    {"crti.o", "crtn.o", "clang_rt.crtbegin.o", "clang_rt.crtend.o"},
                    f"SDK startup input set differs for {abi}")
            for name in sorted(vendor | app_libs.keys()):
                member = f"libs/{abi}/{name}"
                data = members[member]
                info = inspect(sdk / "llvm/bin/llvm-readelf.exe", Path(temporary), name, data, machine)
                info.update(path=member, bytes=len(data), sha256=sha(data))
                if name in vendor:
                    old = historical["bundledFiles"][name]
                    require(info["sha256"] == old["sha256"], f"FFmpeg payload differs for {member}")
                    info["embeddedLicenseLabel"] = old["embeddedLicenseLabel"]
                else:
                    prefixes = tuple(f"{native_path}/{prefix}" for prefix in app_libs[name])
                    code = {path: digest for path, digest in source_pins.items() if path.startswith(prefixes)}
                    require(bool(code), f"Missing source evidence for {name}")
                    for path, digest in code.items():
                        check(REPO / path, digest)
                    declaration = f"{prefixes[0]}types/{Path(name).stem}/oh-package.json5"
                    binding = json.loads(check(REPO / declaration, source_pins[declaration]))
                    require(binding["name"] == name, f"NAPI binding name differs for {name}")
                    target = f"{abi}-{name}"
                    linked = abi_links["links"][target]
                    require(linked["member"] == member and linked["matchesReleaseHap"]
                            and linked["stripSha"] == {"bytes": len(data), "sha256": info["sha256"]},
                            f"Static link replay does not identify the current bytes of {member}")
                    link_map = gzip.decompress((LINK_REPLAY / linked["map"]["path"]).read_bytes())
                    require(sha(link_map) == linked["map"]["rawSha256"], f"Uncompressed map differs for {name}")
                    map_rows = link_map.decode().splitlines()
                    startup_sections = {}
                    for path in startup_objects:
                        require(sum(arg.endswith("/" + path) for arg in linked["argv"]) == 1,
                                f"Unproven direct linker input {path} in {member}")
                        sections = {}
                        allocated_sections = {}
                        for row in map_rows:
                            fields = row.split(maxsplit=4)
                            if len(fields) == 5 and (marker := fields[4].find("/" + path + ":(")) >= 0:
                                length = int(fields[2], 16)
                                section = fields[4][marker + len(path) + 3:-1]
                                if length > 0:
                                    sections[section] = sections.get(section, 0) + length
                                    if int(fields[0], 16) > 0 and not section.startswith(".debug"):
                                        allocated_sections[section] = allocated_sections.get(section, 0) + length
                        require(bool(sections), f"No link map contribution for {path} in {member}")
                        startup_sections[path] = {"mapSections": sections, "nonzeroAddressSections": allocated_sections}
                    static_members = {}
                    for extracted in static_records["extractionOrder"][target]:
                        archive_path = extracted["archive"]
                        sdk_path = archive_path.removeprefix("$SDK_NATIVE/")
                        require(sdk_path.startswith(f"llvm/lib/{triplet}/"), f"Unexpected archive {archive_path}")
                        archive = static_records["archives"][archive_path]
                        entry = extracted["member"]
                        require(entry in archive["members"], f"Unattributed static member {entry}")
                        static_members.setdefault(sdk_path, []).append(entry)
                        if sdk_path not in static_archives:
                            check(sdk / sdk_path, archive["sha256"])
                            static_archives[sdk_path] = {"sha256": archive["sha256"], "bytes": archive["bytes"]}
                    info.update(sourceManifestPins=code, bindingPackageVersion=binding["version"],
                                staticArchiveMembers=static_members,
                                linkedSdkStartupSections=startup_sections,
                                linkMapSha256=linked["map"]["sha256"],
                                whyExtractSha256=linked["whyExtract"]["sha256"])
                details[name] = info
            external = sorted({dep for entry in details.values() for dep in entry["needed"]} - details.keys())
            libdir = sdk / "sysroot/usr/lib" / triplet
            platform = {name: sorted(path.relative_to(sdk).as_posix() for path in libdir.rglob(name))
                        for name in external}
            require(all(platform.values()), f"External SDK import missing for {abi}")
            report["abis"][abi] = {"ffmpeg": ffmpeg, "bundledFiles": details, "sdkExternalStubs": platform,
                                   "staticSdkArchives": static_archives, "linkedSdkStartupObjects": startup_objects,
                                   "trackedAdvisoryFeatureSwitches": switches}
            # The historical formatter reads only the artifact hash at its signedHap input key.
            bom = helpers["bom"](abi, app, details, platform, ffmpeg,
                                 {"signedHap": inputs["releaseHap"], "sourceManifest": inputs["sourceManifest"]})
            bom["metadata"]["component"]["properties"] = helpers["properties"](
                abi=abi, scope="Unsigned Release HAP native libraries", sourceManifestSha256=SOURCE
            )
            for path, artifact in sorted(static_archives.items()):
                bom["components"].append({
                    "type": "library", "name": Path(path).name, "bom-ref": f"static:{path}",
                    "hashes": helpers["digest_fields"](artifact["sha256"]),
                    "licenses": [{"expression": "Apache-2.0 WITH LLVM-exception"}],
                    "properties": helpers["properties"](origin="DevEco SDK", linkage="static", sdkVersion=sdk_version),
                })
            for path, artifact in sorted(startup_objects.items()):
                bom["components"].append({
                    "type": "file", "name": Path(path).name, "bom-ref": f"startup:{path}",
                    "hashes": helpers["digest_fields"](artifact["sha256"]),
                    "properties": helpers["properties"](origin="DevEco SDK", linkage="startup object",
                                                        bundled="false", sdkVersion=sdk_version),
                })
            for edge in bom["dependencies"]:
                file = details.get(Path(edge["ref"]).name)
                if file:
                    edge["dependsOn"].extend(f"static:{path}" for path in sorted(file.get("staticArchiveMembers", {})))
                    edge["dependsOn"].extend(f"startup:{path}" for path in sorted(file.get("linkedSdkStartupSections", {})))
            generated[f"SBOM-{abi}.cdx.json"] = bom
    return {"native-provenance.json": report, **generated}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sdk-native", required=True, type=Path)
    parser.add_argument("--check", action="store_true")
    cli = parser.parse_args()
    for filename, report in generate(cli.sdk_native).items():
        raw = (json.dumps(report, indent=2) + "\n").encode()
        output = OUTPUT / filename
        if cli.check:
            if output.read_bytes() != raw:
                raise ValueError(f"Generated output differs for {filename}")
        else:
            output.write_bytes(raw)
        print(filename)

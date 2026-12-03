"""Recheck the retained technical delivery materials for Release 31b68a46."""

import argparse
import hashlib
import json
import tarfile
import zipfile
from pathlib import Path


HERE = Path(__file__).resolve().parent
REPO = HERE.parents[3]
ARTIFACTS = HERE.parent
SBOM = ARTIFACTS / "x11-native-sbom-release-31b68a46"
APP_LINK = ARTIFACTS / "ge4-release-app-linkmap-replay-20261125"
FORWARD = ARTIFACTS / "ge4-ffmpeg-forward-main-release-20261125"
HISTORICAL = ARTIFACTS / "ge4-f303-delivery-materials-20261124"
RELEASE_SHA = "31b68a4638dad6d963ce965b5ccf2626d0920438a717c59fdc7e220ab2a192c5"
SOURCE_SHA = "b83c4308d73177c0ad29ce3152c50aa5ec0772fedd286067c9da2b58fa22041c"
BASELINE_SHA = "52a03ef730acf27d294afeba193e5e5b7741a100789252d677a3c4686249244f"
FORWARD_SHA = "f596758352bc77992ae65b66ce3c88d29fae481465c20841c29f24277d84c6d2"
RUNTIME = {
    "arm64HostBaseline": (".tmp/ge4-relink-p2/baseline/signed.hap",
                         "f87a3b432efe211209020f2d84d2d34e30754fada286a46df3500887afb7d180"),
    "arm64HostReplacement": (".tmp/ge4-relink-p2/replacement/signed.hap",
                            "f87e355580937266f64ae1d8666682a1eb5afd2e3555f343c6f1802261933857"),
    "x86EmulatorBaseline": (".tmp/ge4-x86-runtime/signed/baseline/signed.hap",
                           "cc8fef7a07c7ac6fe3ce8bdd86fe5f6b372ae3518e186e5b49b352aad9e32f3e"),
    "x86EmulatorReplacement": (".tmp/ge4-x86-runtime/signed/replacement/signed.hap",
                              "abe7c1753754593adf31e241b7c5f21c1b2fbfb2cc1ac53aa72b6e4f8e03f567"),
}


def require(condition, detail):
    if not condition:
        raise ValueError(detail)


def fingerprint(data):
    return {"bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}


def record(path, expected=None, sdk=None):
    root = sdk if sdk is not None else REPO
    name = path.relative_to(root).as_posix()
    metadata = fingerprint(path.read_bytes())
    require(expected is None or metadata["sha256"] == expected, f"Digest differs for {name}")
    return {"path": f"$SDK_NATIVE/{name}" if sdk is not None else name, **metadata}


def read_json(path):
    return json.loads(path.read_bytes())


def hap_members(path):
    with zipfile.ZipFile(path) as hap:
        names = hap.namelist()
        require(len(names) == len(set(names)), f"Duplicate ZIP paths in {path}")
        return {name: hap.read(name) for name in names}


def compare_members(current, other):
    require(list(current) == list(other), "Release ZIP path list or order differs")
    return {name: {"current": fingerprint(data), "reference": fingerprint(other[name])}
            for name, data in current.items() if data != other[name]}


def verify_objects(evidence, expected, additional_bytes=None):
    archive = REPO / evidence["path"]
    info = record(archive, evidence["sha256"])
    require(info["bytes"] == evidence["bytes"], f"Archive size differs for {archive}")
    with tarfile.open(archive) as packed:
        members = packed.getmembers()
        require(all(member.isfile() for member in members), f"Unexpected archive member type in {archive}")
        require(len(members) == len(expected) and {member.name for member in members} == set(expected),
                f"Archive membership differs for {archive}")
        for member in members:
            with packed.extractfile(member) as source:
                actual = fingerprint(source.read())
            require(actual == {name: expected[member.name][name] for name in actual},
                    f"Object differs for {member.name}")
    if additional_bytes is not None:
        require(sum(member.size for member in members) == additional_bytes, f"Object size sum differs for {archive}")
    return {**info, "verifiedObjectCount": len(members)}


def generate(sdk):
    sbom = read_json(SBOM / "native-provenance.json")
    link = read_json(APP_LINK / "replay-receipt.json")
    old = read_json(HISTORICAL / "delivery-index.json")
    forward = read_json(FORWARD / "archive-check.json")
    forward_app = read_json(FORWARD / "app-link-replay.json")
    current_ref = sbom["inputs"]["releaseHap"]
    baseline_ref = forward["originalUnsignedReleaseHap"]
    forward_ref = forward["unsignedReleaseHap"]
    require(sbom["inputs"]["sourceManifest"]["sha256"] == SOURCE_SHA, "Unexpected source manifest")
    source_manifest = record(REPO / sbom["inputs"]["sourceManifest"]["path"], SOURCE_SHA)
    current_build_dir = (REPO / current_ref["path"]).parent
    current_proof = read_json(current_build_dir / "package-proof.json")
    require(current_proof["candidateSourceSha256"] == SOURCE_SHA
            and current_proof["outputs"]["release"]["sha256"] == RELEASE_SHA
            and current_proof["unsignedOnly"], "Current build proof differs")
    require(baseline_ref == link["inputs"]["releaseHap"], "Application replay baseline differs")
    haps = {label: record(REPO / item["path"], digest)
            for label, item, digest in (("current", current_ref, RELEASE_SHA),
                                        ("original", baseline_ref, BASELINE_SHA),
                                        ("forward", forward_ref, FORWARD_SHA))}
    current, baseline, changed = (hap_members(REPO / haps[name]["path"])
                                  for name in ("current", "original", "forward"))
    original_deltas = compare_members(current, baseline)
    forward_deltas = compare_members(current, changed)
    module = json.loads(current["module.json"])
    require(module["app"]["debug"] is False, "Expected non-debug module")
    common_deltas = {"module.json", "resources.index", "ets/modules.abc"}
    require(set(original_deltas) == common_deltas and len(current) == 22, "Unexpected Release payload differences")

    ffmpeg_paths = set()
    ffmpeg_builds = {}
    app_files = {}
    for abi, files in sbom["abis"].items():
        ffmpeg = files["ffmpeg"]
        fresh_dir = ARTIFACTS / f"ge4-ffmpeg-forward-{'arm64' if abi == 'arm64-v8a' else 'x86'}-20261125"
        fresh = read_json(fresh_dir / "link-evidence.json")
        archive = forward["arm64FfmpegObjectsArchive" if abi == "arm64-v8a" else "x86FfmpegObjectsArchive"]
        references = [record(fresh_dir / name) for name in ("link-evidence.json", "archive-check.json", "SHA256SUMS.txt")]
        config = [record(REPO / name, digest) for name, digest in ffmpeg["configPins"].items()]
        ffmpeg_builds[abi] = {"currentConfig": config,
                              "currentArtifactManifest": record(REPO / ffmpeg["artifactManifest"]["path"],
                                                                ffmpeg["artifactManifest"]["sha256"]),
                              "forwardObjectArchive": verify_objects(archive, fresh["objects"]),
                              "forwardLinkEvidence": references}
        for name, file in files["bundledFiles"].items():
            path = file["path"]
            exact = fingerprint(current[path])
            require(exact == {"bytes": file["bytes"], "sha256": file["sha256"]}, f"SBOM bytes differ for {path}")
            if "embeddedLicenseLabel" in file:
                source = REPO / "entry/src/main/cpp/thirdparty" / abi / "lib" / name
                require(record(source, exact["sha256"])["bytes"] == exact["bytes"], f"Supply library differs for {path}")
                vendor = fresh["libraries"][name]
                require(fingerprint(changed[path]) == vendor["fresh"] and exact == vendor["vendorBaseline"],
                        f"FFmpeg forward lineage differs for {path}")
                ffmpeg_paths.add(path)
            else:
                target = f"{abi}-{name}"
                require(link["links"][target]["stripSha"] == exact, f"Original link replay differs for {path}")
                require(forward_app["links"][target]["stripAndHapMember"] == {"path": path, **exact},
                        f"Forward link replay differs for {path}")
                app_files[path] = exact
    require(len(ffmpeg_paths) == 8 and len(app_files) == 4 and set(forward_deltas) == common_deltas | ffmpeg_paths,
            "Unexpected FFmpeg forward or app native equivalence")

    source = old["ffmpeg"]["source"]
    source_info = record(REPO / source["path"], source["sha256"])
    licenses = []
    with tarfile.open(REPO / source["path"]) as packed:
        for item in old["ffmpeg"]["licenses"]:
            path = REPO / item["path"]
            licenses.append(record(path, item["sha256"]))
            with packed.extractfile(f"ffmpeg-9.0.2/{path.name}") as upstream:
                require(upstream.read() == path.read_bytes(), f"Local license differs from source tar for {path.name}")
    tar_expected = {name: obj for link_info in forward_app["links"].values()
                    for name, obj in link_info["objectsInLinkOrder"].items()}
    app_archive = forward["originalApplicationObjectsArchive"]
    application = verify_objects(app_archive, tar_expected, app_archive["uncompressedBytes"])
    notices = [record(sdk / item["path"].removeprefix("$SDK_NATIVE/"), item["sha256"], sdk)
               for item in link["inputs"]["sdkNotices"]]
    llvm_notice = (sdk / "llvm/NOTICE").read_bytes()
    require(b"Apache License v2.0 with LLVM Exceptions" in llvm_notice
            and b"The libc++ library is dual licensed" in llvm_notice
            and b"The libunwind library is dual licensed" in llvm_notice, "SDK LLVM license sections missing")
    fixture_materials = {name: record(REPO / path, digest) for name, (path, digest) in RUNTIME.items()}
    standalone_licenses = [name for name in current if any(part.startswith(("notice", "license", "copying"))
                           for part in name.lower().split("/"))]
    require(not standalone_licenses, "Unexpected package NOTICE/license member")
    require("resources/base/media/tmdb_attribution.png" in current, "TMDB attribution asset missing")
    return {
        "scope": "Local technical delivery materials for the pinned unsigned dual-ABI Release",
        "sourceManifest": source_manifest,
        "releasePackages": haps,
        "currentBuildReceipts": [record(current_build_dir / name) for name in ("build-receipt.json", "package-proof.json")],
        "zipMembers": len(current),
        "app": {key: module["app"][key] for key in ("bundleName", "versionName", "versionCode", "debug")},
        "declaredPermissions": [item["name"] for item in module["module"]["requestPermissions"]],
        "standaloneNoticeOrLicensePaths": standalone_licenses,
        "tmdbAttributionAsset": fingerprint(current["resources/base/media/tmdb_attribution.png"]),
        "payloadDifferencesFromOriginal": original_deltas,
        "payloadDifferencesFromForward": forward_deltas,
        "nativeEvidence": [record(SBOM / name) for name in ("native-provenance.json", "SBOM-arm64-v8a.cdx.json",
                                                           "SBOM-x86_64.cdx.json", "verification.json", "SHA256SUMS.txt")],
        "applicationNative": {"sameMembersAsBothReferences": app_files, "forwardObjectArchive": application,
                              "originalLinkReplay": record(APP_LINK / "replay-receipt.json"),
                              "originalSdkArchiveMembers": record(APP_LINK / "archive-members.json"),
                              "forwardLinkReplay": record(FORWARD / "app-link-replay.json"),
                              "forwardIndependentReplay": record(FORWARD / "independent-replay-proof.json")},
        "ffmpeg": {"sourceTar": source_info, "licensesMatchingSourceTar": licenses,
                   "buildScripts": [record(REPO / item["path"], item["sha256"]) for item in old["ffmpeg"]["scripts"]],
                   "abis": ffmpeg_builds, "packagedMemberPaths": sorted(ffmpeg_paths)},
        "sdkNoticeAndVersion": notices,
        "historicalRuntimeFixtures": fixture_materials,
        "historicalRuntimeReceipt": record(ARTIFACTS / "ge4-relink-verification-excerpt.txt"),
        "historicalRepackagingGuide": record(HISTORICAL / "repackaging.md"),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sdk-native", type=Path, required=True)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    result = (json.dumps(generate(args.sdk_native), indent=2) + "\n").encode()
    output = HERE / "delivery-index.json"
    if args.check:
        require(output.read_bytes() == result, "Delivery index differs")
    else:
        output.write_bytes(result)
    print("Verified Release 31b68a46 delivery materials")


if __name__ == "__main__":
    main()

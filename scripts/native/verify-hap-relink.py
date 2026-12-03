#!/usr/bin/env python3
"""Rebuild and sign two isolated arm64 HAPs with the SDK's public demo identity."""

import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time
import uuid
from zipfile import ZipFile


ABI = "arm64-v8a"
BUNDLE = "com.hyplayer.relinkfixture"
AVFORMAT = "libavformat.so.63"
BRIDGE = "libhyplayer_networkdemux.so"
SMB2 = "libsmb2.so.7"
FFMPEG_DEPENDENCIES = ("libavcodec.so.63", "libavutil.so.61", "libswresample.so.7")
PREREQUISITES = (*FFMPEG_DEPENDENCIES, SMB2)
PLATFORM_LIBS = {"libc.so", "libz.so", "libdeviceinfo_ndk.z.so"}
NATIVE = Path("entry/src/main/cpp")
NATIVE_SCRIPTS = Path("scripts/native")
FFMPEG = "ffmpeg-9.0.2"


def run(log, *command, env=None):
    with log.open("wb") as output:
        result = subprocess.run(command, stdout=output, stderr=subprocess.STDOUT, env=env)
    if result.returncode:
        tail = "\n".join(log.read_text(encoding="utf-8", errors="replace").splitlines()[-12:])
        raise SystemExit(f"{command[0]} exited with {result.returncode}. See {log}\n{tail}")


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")


def rebuild_ffmpeg(repo, stage, sdk, bash, jobs, env):
    shadow = stage / "ffmpeg"
    scripts = shadow / NATIVE_SCRIPTS
    scripts.mkdir(parents=True)
    for name in ("common.sh", "build-ffmpeg.sh"):
        shutil.copyfile(repo / NATIVE_SCRIPTS / name, scripts / name)
    shutil.copytree(repo / NATIVE_SCRIPTS / "toolchain", scripts / "toolchain")
    thirdparty = shadow / NATIVE / "thirdparty"
    (thirdparty / "sources").mkdir(parents=True)
    source = f"{FFMPEG}.tar.xz"
    shutil.copyfile(repo / NATIVE / "thirdparty/sources" / source, thirdparty / "sources" / source)

    script = scripts / "build-ffmpeg.sh"
    body = script.read_text(encoding="utf-8")
    flag = "            --disable-network \\\n"
    record_flags = " --disable-autodetect --disable-network "
    if body.count(flag) != 1 or body.count(record_flags) != 1:
        raise SystemExit("Could not find the FFmpeg base configure command")
    extra_version = "--extra-version=hyplayer-relink-fixture"
    body = body.replace(flag, f"            {extra_version} \\\n" + flag)
    body = body.replace(record_flags, f" --disable-autodetect {extra_version} --disable-network ")
    script.write_text(body, encoding="utf-8", newline="\n")
    run(stage / "ffmpeg-rebuild.log", bash, script.as_posix(), "--abi", ABI, "--jobs", str(jobs),
        env={**env, "HYP_OHOS_SDK_NATIVE": sdk.as_posix(), "V": "1"})
    return thirdparty / ABI / "lib" / AVFORMAT, thirdparty / "_work/src" / f"{FFMPEG}-{ABI}"


def retain_build_info(build_info, installed, smb, libraries, ffmpeg_work=None):
    configs = build_info / "ffmpeg"
    if ffmpeg_work is None:
        shutil.copytree(installed / "build-info/ffmpeg", configs)
        shutil.copyfile(installed / "build-info/ffmpeg.txt", build_info / "ffmpeg.txt")
    else:
        configs.mkdir(parents=True, exist_ok=True)
        for name in ("config.h", "config_components.h", "ffbuild/config.mak", "ffbuild/config.log"):
            shutil.copyfile(ffmpeg_work / name, configs / Path(name).name)
    record = smb / "build-info/libsmb2.txt"
    library_hash = sha256((libraries / SMB2).read_bytes())
    if f"soname_sha256={library_hash}" not in record.read_text(encoding="utf-8").splitlines():
        raise SystemExit(f"The SMB policy build record does not match {libraries / SMB2}")
    shutil.copyfile(record, build_info / "libsmb2.txt")


def relink_consumer(repo, stage, sdk, bash, replacement, ffmpeg_work, smb, env):
    shadow = stage / "consumer"
    native = shadow / NATIVE
    native.mkdir(parents=True)
    for component in ("networkdemux", "smb"):
        shutil.copytree(repo / NATIVE / component, native / component)
    prefix = native / "thirdparty" / ABI
    installed = repo / NATIVE / "thirdparty" / ABI
    for directory in ("include", "openssl"):
        shutil.copytree(installed / directory, prefix / directory)
    configs = prefix / "build-info/ffmpeg"
    configs.mkdir(parents=True)
    shutil.copyfile(installed / "build-info/ffmpeg/config.h", configs / "config.h")
    libraries = prefix / "lib"
    libraries.mkdir()
    for library in (AVFORMAT, *FFMPEG_DEPENDENCIES, "libswscale.so.10", "libcurl.so.4"):
        shutil.copyfile(installed / "lib" / library, libraries / library)
    scripts = shadow / NATIVE_SCRIPTS
    scripts.mkdir(parents=True)
    for name in ("common.sh", "verify-elf.sh"):
        shutil.copyfile(repo / NATIVE_SCRIPTS / name, scripts / name)
    for directory in ("patches", "toolchain"):
        shutil.copytree(repo / NATIVE_SCRIPTS / directory, scripts / directory)

    cmake_bin = sdk / "build-tools/cmake/bin"
    cmake = cmake_bin / "cmake.exe"
    build = stage / "consumer-build"
    run(stage / "consumer-configure.log", cmake, "-S", native / "networkdemux", "-B", build,
        "-G", "Ninja", f"-DCMAKE_MAKE_PROGRAM={cmake_bin / 'ninja.exe'}",
        f"-DCMAKE_TOOLCHAIN_FILE={sdk / 'build/cmake/ohos.toolchain.cmake'}",
        "-DCMAKE_BUILD_TYPE=Release", f"-DOHOS_ARCH={ABI}", "-DOHOS_SDK_NATIVE_PLATFORM=ohos-20",
        "-DOHOS_STL=c++_static", f"-DHYP_SMB2_ROOT={smb.as_posix()}")
    run(stage / "consumer-build.log", cmake, "--build", build)
    run(stage / "consumer-commands.txt", cmake_bin / "ninja.exe", "-C", build, "-t", "commands",
        "hyplayer_networkdemux")
    original = stage / "consumer-original.so"
    shutil.copyfile(build / BRIDGE, original)

    objects = sorted((build / "CMakeFiles/hyplayer_networkdemux.dir").rglob("*.o"))
    if len(objects) != 4:
        raise SystemExit(f"Expected four consumer link objects, found {len(objects)}")
    before = [sha256(obj.read_bytes()) for obj in objects]
    original_lib = libraries / AVFORMAT
    shutil.copyfile(replacement, original_lib)
    relink_log = stage / "consumer-relink.log"
    run(relink_log, cmake, "--build", build)
    actions = [line for line in relink_log.read_text(encoding="utf-8").splitlines() if line.startswith("[")]
    if actions != [f"[1/1] Linking CXX shared library {BRIDGE}"]:
        raise SystemExit(f"Expected one linker action. See {relink_log}")
    after = [sha256(obj.read_bytes()) for obj in objects]
    if before != after:
        raise SystemExit("Consumer link objects changed during the relink")
    (stage / "consumer-objects.sha256").write_text(
        "".join(f"{digest}  {obj.relative_to(build).as_posix()}\n" for obj, digest in zip(objects, after)),
        encoding="ascii")

    base_components = installed / "build-info/ffmpeg/config_components.h"
    if base_components.read_bytes() != (ffmpeg_work / "config_components.h").read_bytes():
        raise SystemExit("The replacement changed FFmpeg's component configuration")
    shutil.copyfile(smb / "lib" / SMB2, libraries / SMB2)
    retain_build_info(prefix / "build-info", installed, smb, libraries, ffmpeg_work)
    elf_log = stage / "verify-elf.log"
    run(elf_log, bash, (scripts / "verify-elf.sh").as_posix(),
        env={**env, "HYP_OHOS_SDK_NATIVE": sdk.as_posix(), "HYP_ABIS": ABI})
    if re.search(r"\bFAIL\b|16k=NO|HEADER_MISSING", elf_log.read_text(encoding="utf-8")):
        raise SystemExit(f"Native prefix verification failed. See {elf_log}")
    return original, build / BRIDGE


def verify_elf(readelf, library, log_dir):
    log = log_dir / f"{library.name}.elf.txt"
    run(log, readelf, "-h", "-d", "-lW", "--dyn-syms", library)
    report = log.read_text(encoding="utf-8")
    needed = set(re.findall(r"\(NEEDED\).*?\[([^\]]+)\]", report))
    alignments = re.findall(r"^\s+LOAD\s+.*\s(0x[\da-f]+)\s*$", report, re.MULTILINE)
    if (not re.search(r"Machine:\s+AArch64\s*$", report, re.MULTILINE)
            or not re.search(r"Class:\s+ELF64\s*$", report, re.MULTILINE)
            or not re.search(r"Type:\s+DYN\b", report)
            or f"Library soname: [{library.name}]" not in report
            or "Library runpath: [$ORIGIN]" not in report
            or not alignments or any(int(value, 16) < 16384 for value in alignments)
            or needed - (set(PREREQUISITES) | PLATFORM_LIBS | {AVFORMAT})):
        raise SystemExit(f"ELF metadata or dependencies differ from the fixture ABI. See {log}")
    exports = set(re.findall(
        r"^\s*\d+:\s+\w+\s+\d+\s+(\S+)\s+(GLOBAL|WEAK)\s+(\S+)\s+(?!UND\b)\S+\s+(\S+)",
        report, re.MULTILINE))
    return needed, exports


def package_metadata(directory):
    app = {"bundleName": BUNDLE, "bundleType": "app", "versionCode": 1, "versionName": "1.0.0",
           "minAPIVersion": 60000020, "targetAPIVersion": 260000026, "debug": True,
           "apiReleaseType": "Release", "compileSdkType": "HarmonyOS", "compileSdkVersion": "26.0.0.105"}
    module = {"name": "entry", "type": "entry", "deviceTypes": ["phone"], "deliveryWithInstall": True,
              "installationFree": False, "compileMode": "esmodule"}
    write_json(directory / "module.json", {"app": app, "module": module})
    write_json(directory / "pack.info", {
        "summary": {"app": {"bundleName": BUNDLE, "bundleType": "app",
                            "version": {"code": 1, "name": "1.0.0"}},
                    "modules": [{"deviceType": ["phone"], "apiVersion": {"compatible": 20, "target": 26,
                                                                      "releaseType": "Release"},
                                 "distro": {"moduleName": "entry", "moduleType": "entry",
                                            "deliveryWithInstall": True, "installationFree": False}}]},
        "packages": [{"deviceType": ["phone"], "name": "entry-default",
                      "moduleType": "entry", "deliveryWithInstall": True}],
    })


def pack_pair(repo, stage, deveco, baseline_bridge, rebuilt_bridge, replacement, ffmpeg_work, smb):
    sdk = deveco / "sdk/default/openharmony"
    java = deveco / "jbr/bin/java.exe"
    tool_lib = sdk / "toolchains/lib"
    installed = repo / NATIVE / "thirdparty" / ABI
    baseline = installed / "lib"
    if sha256((baseline / AVFORMAT).read_bytes()) == sha256(replacement.read_bytes()):
        raise SystemExit("FFmpeg replacement has the baseline SHA-256")
    packages = {}
    comparisons = []
    for name, avformat, bridge, work in (("baseline", baseline / AVFORMAT, baseline_bridge, None),
                                         ("replacement", replacement, rebuilt_bridge, ffmpeg_work)):
        directory = stage / name
        libs = directory / "libs" / ABI
        libs.mkdir(parents=True)
        package_metadata(directory)
        shutil.copyfile(avformat, libs / AVFORMAT)
        shutil.copyfile(bridge, libs / BRIDGE)
        for name_in_hap in PREREQUISITES:
            origin = smb / "lib" if name_in_hap == SMB2 else baseline
            shutil.copyfile(origin / name_in_hap, libs / name_in_hap)
        retain_build_info(directory / "build-info", installed, smb, libs, work)
        readelf = sdk / "native/llvm/bin/llvm-readelf.exe"
        results = {lib.name: verify_elf(readelf, lib, directory) for lib in sorted(libs.iterdir())}
        comparisons.append(results)
        unsigned = directory / "unsigned.hap"
        run(directory / "pack.log", java, "-jar", tool_lib / "app_packing_tool.jar", "--mode", "hap",
            "--json-path", directory / "module.json", "--pack-info-path", directory / "pack.info",
            "--lib-path", directory / "libs", "--out-path", unsigned)
        packages[name] = unsigned
    before, after = comparisons
    if before != after or not before[AVFORMAT][1] or AVFORMAT not in before[BRIDGE][0]:
        raise SystemExit("The original and replacement ELF interfaces differ")
    print(f"Matched {len(before[AVFORMAT][1])} libavformat dynamic exports, with versions and dependencies.")
    return packages


def sign_pair(stage, deveco, packages):
    java = deveco / "jbr/bin/java.exe"
    keytool = deveco / "jbr/bin/keytool.exe"
    tools = deveco / "sdk/default/openharmony/toolchains/lib"
    signer = (java, "-jar", tools / "hap-sign-tool.jar")
    algo = ("-signAlg", "SHA256withECDSA")
    alias = "hyplayer-relink-fixture"
    issuer = "openharmony application ca"
    # OpenHarmony documents 123456 for its public demo sample.
    with tempfile.TemporaryDirectory(dir=stage, prefix="sdk-demo-") as temporary:
        keys = Path(temporary) / "OpenHarmony.p12"
        shutil.copyfile(tools / keys.name, keys)
        key_args = ("-keyPwd", "123456", "-keystoreFile", keys, "-keystorePwd", "123456")
        for ca_alias, name in (("openharmony application root ca", "rootCA.cer"), (issuer, "subCA.cer")):
            run(stage / f"{name}.log", keytool, "-exportcert", "-alias", ca_alias, "-keystore", keys,
                "-storepass", "123456", "-file", stage / name)
        run(stage / "test-key.log", *signer, "generate-keypair", "-keyAlias", alias,
            "-keyAlg", "ECC", "-keySize", "NIST-P-256", *key_args)
        cert = stage / "debug-app.cer"
        run(stage / "test-cert.log", *signer, "generate-app-cert", "-keyAlias", alias, *key_args, *algo,
            "-issuerKeyAlias", issuer, "-issuerKeyPwd", "123456",
            "-issuer", "C=CN,O=OpenHarmony,OU=OpenHarmony Team,CN=OpenHarmony Application CA",
            "-subject", "C=CN,O=HyPlayer,OU=Relink Fixture,CN=HyPlayer SDK Relink Debug",
            "-rootCaCertFile", stage / "rootCA.cer", "-subCaCertFile", stage / "subCA.cer",
            "-validity", "30", "-outForm", "certChain", "-outFile", cert)
        profile = json.loads((tools / "UnsgnedDebugProfileTemplate.json").read_text(encoding="utf-8"))
        profile["uuid"] = str(uuid.uuid4())
        now = int(time.time())
        profile["validity"] = {"not-before": now - 60, "not-after": now + 7 * 86400}
        leaf = re.search(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----",
                         cert.read_text(encoding="ascii"), re.DOTALL).group()
        profile["bundle-info"].update({"bundle-name": BUNDLE, "development-certificate": leaf + "\n"})
        profile["debug-info"]["device-ids"] = [sha256(b"HyPlayer G-E4 SDK host fixture").upper()]
        profile["acls"]["allowed-acls"] = []
        profile["permissions"]["restricted-permissions"] = []
        profile_json, signed_profile = stage / "profile.json", stage / "profile.p7b"
        write_json(profile_json, profile)
        run(stage / "sign-profile.log", *signer, "sign-profile", "-mode", "localSign",
            "-keyAlias", "openharmony application profile debug", *key_args, *algo,
            "-profileCertFile", tools / "OpenHarmonyProfileDebug.pem", "-inFile", profile_json,
            "-outFile", signed_profile)
        profile_report = stage / "profile-verified.json"
        run(stage / "verify-profile.log", *signer, "verify-profile", "-inFile", signed_profile,
            "-outFile", profile_report)
        result = json.loads(profile_report.read_text(encoding="utf-8"))
        if not result["verifiedPassed"] or result["content"]["bundle-info"]["bundle-name"] != BUNDLE:
            raise SystemExit("SDK did not verify the fixture debug profile")

        signed = {}
        for name, unsigned in packages.items():
            directory = unsigned.parent
            signed[name] = directory / "signed.hap"
            run(directory / "sign.log", *signer, "sign-app", "-mode", "localSign", "-keyAlias", alias,
                *key_args, *algo, "-appCertFile", cert, "-profileFile", signed_profile,
                "-profileSigned", "1", "-signCode", "1", "-permSign", "1", "-compatibleVersion", "20",
                "-inFile", unsigned, "-outFile", signed[name])
            verified_profile, verified_cert = directory / "verified.p7b", directory / "verified.cer"
            verify_log = directory / "verify.log"
            run(verify_log, *signer, "verify-app", "-inFile", signed[name],
                "-outCertChain", verified_cert, "-outProfile", verified_profile)
            messages = verify_log.read_text(encoding="utf-8")
            checks = ("verify-app success", "verify codesign success", "verify permission sign success")
            if (any(check not in messages for check in checks)
                    or verified_profile.read_bytes() != signed_profile.read_bytes()
                    or leaf not in verified_cert.read_text(encoding="ascii")):
                raise SystemExit(f"HAP signature or embedded profile verification failed. See {verify_log}")
    leaf_der = base64.b64decode("".join(leaf.splitlines()[1:-1]))
    print(f"Fixture debug leaf SHA-256 {sha256(leaf_der)}")
    return signed


def compare_payloads(stage, signed):
    inventories = {}
    manifest = []
    for name, hap in signed.items():
        directory = hap.parent
        with ZipFile(hap) as archive:
            metadata = ["module.json", "pack.info"]
            native_libraries = [f"libs/{ABI}/{library}" for library in (AVFORMAT, BRIDGE, *PREREQUISITES)]
            expected = metadata + native_libraries + [".pages.info"]
            if sorted(archive.namelist()) != sorted(expected):
                raise SystemExit(f"Unexpected HAP entries in {hap}")
            inventories[name] = {}
            for path in expected:
                data = archive.read(path)
                if path != ".pages.info":
                    original = (directory / path).read_bytes()
                    matches = json.loads(data) == json.loads(original) if path in metadata else data == original
                    if not matches:
                        raise SystemExit(f"HAP entry differs from the checked artifact: {path}")
                digest = sha256(data)
                inventories[name][path] = digest
                manifest.append(f"{digest}  {name}/signed.hap!/{path}")
        manifest.append(f"{sha256(hap.read_bytes())}  {name}/signed.hap")
        print(manifest[-1])
    changes = {p for p, value in inventories["baseline"].items() if value != inventories["replacement"][p]}
    if changes != {f"libs/{ABI}/{AVFORMAT}"}:
        raise SystemExit(f"Expected one changed HAP payload, found {sorted(changes)}")
    (stage / "hap-contents.sha256").write_text("\n".join(manifest) + "\n", encoding="ascii")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--deveco", required=True, type=Path)
    parser.add_argument("--msys-bash", required=True, type=Path)
    parser.add_argument("--smb-policy-root", required=True, type=Path)
    parser.add_argument("--stage", required=True, type=Path, help="New directory for the fixture and logs")
    parser.add_argument("--jobs", type=int, default=8)
    args = parser.parse_args()
    repo = Path(__file__).resolve().parents[2]
    stage, deveco, bash, smb = (p.resolve() for p in (args.stage, args.deveco, args.msys_bash, args.smb_policy_root))
    stage.mkdir(parents=True)
    # Keep build and log paths inside the mirrored checkout.
    env = {key: value for key, value in os.environ.items() if not key.startswith("HYP_")}
    env["PATH"] = str(bash.parent) + os.pathsep + env["PATH"]
    sdk = deveco / "sdk/default/openharmony/native"
    replacement, ffmpeg_work = rebuild_ffmpeg(repo, stage, sdk, bash, args.jobs, env)
    baseline_bridge, rebuilt_bridge = relink_consumer(repo, stage, sdk, bash, replacement, ffmpeg_work, smb, env)
    packages = pack_pair(repo, stage, deveco, baseline_bridge, rebuilt_bridge, replacement, ffmpeg_work, smb)
    compare_payloads(stage, sign_pair(stage, deveco, packages))


if __name__ == "__main__":
    main()

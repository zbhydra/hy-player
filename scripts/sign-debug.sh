#!/usr/bin/env bash
# Build (optional) and sign a debug HAP with the OpenHarmony SDK demo keystore.
#
# The SDK ships OpenHarmony.p12 (public demo keys, NOT secrets), a debug
# profile certificate chain, and an unsigned profile template. This script
# derives a debug profile for this bundle from the template, signs it, then
# signs the HAP. No key material or password is stored in the repository.
#
# Usage:
#   OHOS_SIGN_KEYSTORE_PWD=<sdk-demo-keystore-password> \
#     scripts/sign-debug.sh [options]
#
# Password environment variables (required, not committed):
#   OHOS_SIGN_KEYSTORE_PWD  keystore password (SDK demo keystore default)
#   OHOS_SIGN_KEY_PWD       key password; defaults to OHOS_SIGN_KEYSTORE_PWD
#
# Options:
#   --build                 Run hvigorw assembleHap before signing.
#   --unsigned <path>       Unsigned HAP path.
#                           Default: entry/build/default/outputs/default/entry-default-unsigned.hap
#   --out <path>            Signed HAP path.
#                           Default: entry/build/signed/entry-default-signed.hap
#                           (kept outside entry/build/default/outputs because
#                           hvigor assembleHap cleans that directory)
#   --bundle <name>         Bundle name for the debug profile. Default: com.hy.player
#   --device-id <udid>      Add an allowed device UDID (repeatable). When omitted,
#                           UDIDs of all hdc "Connected" targets are auto-detected.
#   --compatible-version <n> compatibleVersion passed to hap-sign-tool. Default: 20
#   -h, --help              Show this help.
#
# The signed HAP is written to --out after verification. Temporary signing
# files are removed on exit. Use a different --out for each concurrent run.
#
# This uses the OpenHarmony debug certificate chain shipped in the SDK. It is
# accepted by the HarmonyOS emulator because the image trusts
# "OpenHarmony Application Root CA" (see docs/evidence/E0.4-build-install-launch.md).

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

usage() {
    awk 'NR > 1 { if ($0 ~ /^set -euo/) exit; sub(/^# ?/, ""); print }' "$0"
}

BUILD=0
UNSIGNED="$ROOT/entry/build/default/outputs/default/entry-default-unsigned.hap"
OUT="$ROOT/entry/build/signed/entry-default-signed.hap"
BUNDLE="com.hy.player"
COMPATIBLE_VERSION="20"
DEVICE_IDS=()

while [ $# -gt 0 ]; do
    case "$1" in
        --build) BUILD=1; shift ;;
        --unsigned) UNSIGNED="$2"; shift 2 ;;
        --out) OUT="$2"; shift 2 ;;
        --bundle) BUNDLE="$2"; shift 2 ;;
        --device-id) DEVICE_IDS+=("$2"); shift 2 ;;
        --compatible-version) COMPATIBLE_VERSION="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "sign-debug.sh: unknown argument: $1" >&2; exit 2 ;;
    esac
done

if [ -z "${DEVECO_SDK_HOME:-}" ]; then
    # shellcheck disable=SC1091
    source "$ROOT/scripts/env.sh" >/dev/null
fi
SDK_HOME="${DEVECO_SDK_HOME//\\//}"
TOOLCHAIN="$SDK_HOME/default/openharmony/toolchains"
LIB="$TOOLCHAIN/lib"
SIGN_TOOL="$LIB/hap-sign-tool.jar"
P12="$LIB/OpenHarmony.p12"
TEMPLATE="$LIB/UnsgnedDebugProfileTemplate.json"
PROFILE_PEM="$LIB/OpenHarmonyProfileDebug.pem"
HDC="$TOOLCHAIN/hdc.exe"

for f in "$SIGN_TOOL" "$P12" "$TEMPLATE" "$PROFILE_PEM"; do
    if [ ! -f "$f" ]; then
        echo "sign-debug.sh: SDK signing file not found: $f" >&2
        exit 1
    fi
done

: "${OHOS_SIGN_KEYSTORE_PWD:?set OHOS_SIGN_KEYSTORE_PWD to the SDK demo keystore password}"
KEY_PWD="${OHOS_SIGN_KEY_PWD:-$OHOS_SIGN_KEYSTORE_PWD}"

if [ "$BUILD" -eq 1 ]; then
    hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
fi

if [ ! -f "$UNSIGNED" ]; then
    echo "sign-debug.sh: unsigned HAP not found: $UNSIGNED (run with --build or build first)" >&2
    exit 1
fi

if [ "$UNSIGNED" -ef "$OUT" ]; then
    echo "sign-debug.sh: --out ($OUT) refers to the unsigned HAP. Choose a different output path." >&2
    exit 1
fi

if [ "${#DEVICE_IDS[@]}" -eq 0 ]; then
    while IFS=$'\t' read -r target _proto state _rest; do
        [ "$state" = "Connected" ] || continue
        udid="$("$HDC" -t "$target" shell bm get -u 2>/dev/null | tr -d '\r' | tail -n 1)"
        if printf '%s' "$udid" | grep -Eq '^[0-9A-Fa-f]{64}$'; then
            DEVICE_IDS+=("$udid")
        else
            echo "sign-debug.sh: WARN: cannot read UDID from $target; skipped" >&2
        fi
    done < <("$HDC" list targets -v 2>/dev/null)
fi

if [ "${#DEVICE_IDS[@]}" -eq 0 ]; then
    echo "sign-debug.sh: no device UDID available; pass --device-id or connect a target" >&2
    exit 1
fi

# Keep the temporary HAP on the destination filesystem for the final rename.
OUT_DIR="$(dirname -- "$OUT")"
mkdir -p -- "$OUT_DIR"
OUT_DIR="$(realpath -- "$OUT_DIR")"
SIGN_DIR="$(mktemp -d -- "$OUT_DIR/.sign-debug.XXXXXX")"
trap 'rm -rf -- "$SIGN_DIR"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
SIGNED_HAP="$SIGN_DIR/signed.hap"

# Split the SDK debug profile certificate chain. The PEM order is root, CA,
# leaf; hap-sign-tool requires leaf, CA, root.
awk -v dir="$SIGN_DIR" 'BEGIN { n = 0 } /BEGIN CERTIFICATE/ { n++; out = sprintf("%s/pd_cert%d.pem", dir, n) } { if (out != "") print > out }' "$PROFILE_PEM"
if [ ! -f "$SIGN_DIR/pd_cert3.pem" ]; then
    echo "sign-debug.sh: unexpected profile certificate chain in $PROFILE_PEM" >&2
    exit 1
fi
cat "$SIGN_DIR/pd_cert3.pem" "$SIGN_DIR/pd_cert2.pem" "$SIGN_DIR/pd_cert1.pem" > "$SIGN_DIR/profile_cert_chain.pem"

# The template embeds the CA-issued application certificate; use it as the
# leaf so the chain validates even though the keystore stores a self-signed
# placeholder certificate for the same key pair.
node -e '
const fs = require("fs");
const template = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
const leaf = template["bundle-info"]["development-certificate"];
if (!leaf || !leaf.includes("BEGIN CERTIFICATE")) throw new Error("development-certificate missing");
fs.writeFileSync(process.argv[2], leaf);
' "$TEMPLATE" "$SIGN_DIR/app_leaf.pem"
cat "$SIGN_DIR/app_leaf.pem" "$SIGN_DIR/pd_cert2.pem" "$SIGN_DIR/pd_cert1.pem" > "$SIGN_DIR/app_cert_chain.pem"

node -e '
const fs = require("fs");
const crypto = require("crypto");
const template = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
const bundle = process.argv[2];
const out = process.argv[3];
const udids = process.argv.slice(4);
if (udids.length === 0) throw new Error("no UDID");
const now = Math.floor(Date.now() / 1000);
template["version-name"] = "2.0.0";
template["version-code"] = 2;
template.uuid = crypto.randomUUID();
template.validity = { "not-before": now - 86400, "not-after": now + 366 * 86400 };
template.type = "debug";
template["bundle-info"]["bundle-name"] = bundle;
template["debug-info"]["device-ids"] = udids;
template["debug-info"]["device-id-type"] = "udid";
fs.writeFileSync(out, JSON.stringify(template, null, 4));
' "$TEMPLATE" "$BUNDLE" "$SIGN_DIR/profile-debug.json" "${DEVICE_IDS[@]}"

echo "Signing profile for bundle=$BUNDLE devices=${#DEVICE_IDS[@]}"
java -jar "$SIGN_TOOL" sign-profile \
    -mode localSign \
    -keyAlias "openharmony application profile debug" \
    -keyPwd "$KEY_PWD" \
    -profileCertFile "$SIGN_DIR/profile_cert_chain.pem" \
    -inFile "$SIGN_DIR/profile-debug.json" \
    -signAlg SHA256withECDSA \
    -keystoreFile "$P12" \
    -keystorePwd "$OHOS_SIGN_KEYSTORE_PWD" \
    -outFile "$SIGN_DIR/profile-debug.p7b"
java -jar "$SIGN_TOOL" verify-profile \
    -inFile "$SIGN_DIR/profile-debug.p7b" \
    -outFile "$SIGN_DIR/profile-verify.json"

echo "Signing HAP: $UNSIGNED"
java -jar "$SIGN_TOOL" sign-app \
    -mode localSign \
    -keyAlias "openharmony application release" \
    -keyPwd "$KEY_PWD" \
    -appCertFile "$SIGN_DIR/app_cert_chain.pem" \
    -profileFile "$SIGN_DIR/profile-debug.p7b" \
    -inFile "$UNSIGNED" \
    -signAlg SHA256withECDSA \
    -keystoreFile "$P12" \
    -keystorePwd "$OHOS_SIGN_KEYSTORE_PWD" \
    -outFile "$SIGNED_HAP" \
    -compatibleVersion "$COMPATIBLE_VERSION" \
    -signCode 1
java -jar "$SIGN_TOOL" verify-app \
    -inFile "$SIGNED_HAP" \
    -outCertChain "$SIGN_DIR/verified-certchain.cer" \
    -outProfile "$SIGN_DIR/verified-profile.p7b"

unzip -p "$SIGNED_HAP" module.json > "$SIGN_DIR/module.json"
mv -fT -- "$SIGNED_HAP" "$OUT"
echo "Signed HAP: $OUT"
sha256sum -- "$OUT"

#!/usr/bin/env bash
# Downloads and SHA-256 verifies the pinned Linux toolchain for Bloodsweeper.
#
#   tools/fetch-linux-toolchain.sh --arch x86_64|arm64 --dest DIR
#
# Result (DIR is created; nothing is extracted until its archive has verified):
#   DIR/blood/           Blood $BLOOD_VERSION: blood, blood-dev, std-store/, share/, LICENSE,
#                        THIRD-PARTY-NOTICES.md, UNICODE-LICENSE.txt
#   DIR/wgpu/            wgpu-native $WGPU_NATIVE_VERSION: include/webgpu/{webgpu,wgpu}.h,
#                        lib/libwgpu_native.so, LICENSE.MIT, LICENSE.APACHE
#
# Pins and digests come from tools/linux-toolchain.env. Fail-closed: any mismatch exits non-zero.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=linux-toolchain.env
. "$REPO_ROOT/tools/linux-toolchain.env"

die() { echo "fetch-linux-toolchain: $*" >&2; exit 1; }

ARCH=""
DEST=""
while [ $# -gt 0 ]; do
    case "$1" in
        --arch) ARCH="${2:-}"; shift 2 ;;
        --dest) DEST="${2:-}"; shift 2 ;;
        -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
done

case "$ARCH" in
    x86_64) SUFFIX=X86_64 ;;
    arm64)  SUFFIX=ARM64 ;;
    *) die "--arch must be x86_64 or arm64 (got '${ARCH}')" ;;
esac
[ -n "$DEST" ] || die "--dest DIR is required"
case "$DEST" in *"'"*) die "--dest must not contain single quotes" ;; esac

pin() { # pin NAME -> value of ${NAME}${SUFFIX} or ${NAME} (for arch-independent pins)
    local var="${1}_${SUFFIX}"
    if [ -n "${!var:-}" ]; then printf '%s' "${!var}"; else printf '%s' "${!1:?missing pin $1}"; fi
}

mkdir -p "$DEST"
DEST="$(cd "$DEST" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# fetch URL SHA256 OUTFILE: download to OUTFILE and refuse anything that does not match.
fetch() {
    local url="$1" want="$2" out="$3" got
    echo "==> download $(basename "$out")"
    curl -fsSL --retry 3 --retry-delay 5 -o "$out" "$url" || die "download failed: $url"
    got="$(sha256sum "$out" | cut -d' ' -f1)"
    [ "$got" = "$want" ] || die "SHA-256 mismatch for $(basename "$out"): expected $want, got $got"
    echo "    sha256 ok ($want)"
}

# ---- Blood ------------------------------------------------------------------
BLOOD_URL="$(pin BLOOD_URL)"
BLOOD_SHA="$(pin BLOOD_SHA256)"
fetch "$BLOOD_URL" "$BLOOD_SHA" "$TMP/blood.tar.gz"
rm -rf "$DEST/blood"
mkdir -p "$DEST/blood"
tar -xzf "$TMP/blood.tar.gz" -C "$DEST/blood"
chmod 0755 "$DEST/blood/blood" "$DEST/blood/blood-dev"
[ -x "$DEST/blood/blood" ] || die "blood binary missing after extraction"
for f in LICENSE THIRD-PARTY-NOTICES.md UNICODE-LICENSE.txt; do
    [ -s "$DEST/blood/$f" ] || die "Blood archive has no $f (license notices cannot be bundled)"
done

# ---- wgpu-native --------------------------------------------------------------
WGPU_URL="$(pin WGPU_URL)"
WGPU_SHA="$(pin WGPU_SHA256)"
fetch "$WGPU_URL" "$WGPU_SHA" "$TMP/wgpu.zip"
rm -rf "$DEST/wgpu"
mkdir -p "$DEST/wgpu"
unzip -q "$TMP/wgpu.zip" -d "$DEST/wgpu"
for f in include/webgpu/webgpu.h include/webgpu/wgpu.h lib/libwgpu_native.so; do
    [ -s "$DEST/wgpu/$f" ] || die "wgpu archive has no $f"
done
if [ -f "$DEST/wgpu/wgpu-native-meta/wgpu-native-git-tag" ]; then
    tag="$(tr -d '[:space:]' < "$DEST/wgpu/wgpu-native-meta/wgpu-native-git-tag")"
    [ "$tag" = "$WGPU_NATIVE_VERSION" ] || die "wgpu-native tag is '$tag', expected $WGPU_NATIVE_VERSION"
fi

# The zip ships no license texts; fetch the pinned ones from the same tag.
fetch "$WGPU_LICENSE_MIT_URL" "$WGPU_LICENSE_MIT_SHA256" "$DEST/wgpu/LICENSE.MIT"
fetch "$WGPU_LICENSE_APACHE_URL" "$WGPU_LICENSE_APACHE_SHA256" "$DEST/wgpu/LICENSE.APACHE"

echo "Toolchain ready: blood=$DEST/blood/blood wgpu-prefix=$DEST/wgpu (Blood $BLOOD_VERSION, wgpu-native $WGPU_NATIVE_VERSION, $ARCH)"

#!/usr/bin/env bash
# Builds, stages, packages and self-verifies Bloodsweeper for Linux as a self-contained tarball.
#
#   tools/package-linux-tarball.sh --arch x86_64|arm64 [options]
#
#   --arch ARCH           x86_64 or arm64. Must be run on a host of that architecture.
#   --blood PATH          blood binary (default: blood on PATH). Its directory supplies the Blood license texts.
#   --wgpu-prefix PATH    wgpu-native prefix with include/webgpu and lib/libwgpu_native.so (default: /usr/local;
#                         see build-linux.sh for why a system prefix is required).
#   --wgpu-license-dir DIR  directory holding LICENSE.MIT and LICENSE.APACHE (default: the wgpu prefix).
#                         tools/fetch-linux-toolchain.sh writes them next to the unpacked zip.
#   --version X.Y.Z       expected release version (default: the manifests' version). Must match both
#                         app/package.blood and engine/package.blood, or the script fails.
#   --out DIR             output directory (default: dist/, relative to the repo root)
#   --db DIR              Blood store directory, forwarded to tools/build-linux.sh
#   --clang PATH          clang driver, forwarded to tools/build-linux.sh
#   --icd PATH            Vulkan ICD JSON for the headless smoke test (default: Mesa lavapipe, lvp_icd.*.json)
#   -h, --help            show this help
#
# Output (in --out):
#   bloodsweeper-<ver>-linux-<arch>.tar.gz
#   bloodsweeper-<ver>-linux-<arch>.tar.gz.sha256
#
# Tarball layout:
#   bloodsweeper-<ver>-linux-<arch>/
#     bin/bloodsweeper                                   linked with RUNPATH $ORIGIN/../lib
#     lib/libwgpu_native.so                              bundled, so users need no wgpu-native install
#     share/applications/bloodsweeper.desktop
#     share/icons/hicolor/scalable/apps/bloodsweeper.svg
#     README.md
#     LICENSE
#     THIRD-PARTY-NOTICES.md                             Blood + wgpu-native license texts
#
# Gates, in order (fail-closed):
#   1. host architecture matches --arch
#   2. app/ and engine/ manifest versions match each other and --version
#   3. wgpu-native and Blood license inputs are present and SHA-256 pinned
#   4. release build via tools/build-linux.sh with RUNPATH $ORIGIN/../lib
#   5. ELF machine type of the executable and bundled library matches --arch; RUNPATH is exact
#   6. the staged file list is exactly the layout above
#   7. tarball is reproducible: a second archive of the same stage is byte-identical
#   8. extracted in a fresh temp dir: checksum file verifies; ldd resolves libwgpu_native.so to the
#      bundled copy and nothing is "not found"
#   9. Mesa lavapipe headless render (--headless-render, 2 frames) exits 0 and writes a non-blank PNG
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=linux-toolchain.env
. "$REPO_ROOT/tools/linux-toolchain.env"

APP_NAME="bloodsweeper"
PNG_MAGIC="89504e470d0a1a0a"

die() { echo "package-linux-tarball: $*" >&2; exit 1; }
gate() { echo "[PASS] $*"; }

ARCH=""
BLOOD_BIN=""
WGPU_PREFIX="/usr/local"
WGPU_LICENSE_DIR=""
VERSION=""
OUT_DIR=""
DB_DIR=""
CLANG_BIN=""
ICD=""

while [ $# -gt 0 ]; do
    case "$1" in
        --arch)        ARCH="${2:-}"; shift 2 ;;
        --blood)       BLOOD_BIN="${2:-}"; shift 2 ;;
        --wgpu-prefix) WGPU_PREFIX="${2:-}"; shift 2 ;;
        --wgpu-license-dir) WGPU_LICENSE_DIR="${2:-}"; shift 2 ;;
        --version)     VERSION="${2:-}"; shift 2 ;;
        --out)         OUT_DIR="${2:-}"; shift 2 ;;
        --db)          DB_DIR="${2:-}"; shift 2 ;;
        --clang)       CLANG_BIN="${2:-}"; shift 2 ;;
        --icd)         ICD="${2:-}"; shift 2 ;;
        -h|--help)     sed -n '2,33p' "$0"; exit 0 ;;
        *)             die "unknown argument: $1" ;;
    esac
done

# ---- Gate 1: architecture -----------------------------------------------------
case "$ARCH" in
    x86_64) ELF_MACHINE="3e00" ;;   # EM_X86_64 (0x3E), little-endian
    arm64)  ELF_MACHINE="b700" ;;   # EM_AARCH64 (0xB7), little-endian
    *) die "--arch must be x86_64 or arm64 (got '${ARCH}')" ;;
esac
case "$(uname -m)" in
    x86_64) HOST_ARCH="x86_64" ;;
    aarch64|arm64) HOST_ARCH="arm64" ;;
    *) HOST_ARCH="$(uname -m)" ;;
esac
[ "$(uname -s)" = "Linux" ] || die "Linux only"
[ "$HOST_ARCH" = "$ARCH" ] || die "--arch $ARCH must be built on a $ARCH host (this host is $(uname -m))"
gate "host architecture ($ARCH)"

for tool in tar gzip sha256sum ldd readelf realpath python3 git od; do
    command -v "$tool" >/dev/null 2>&1 || die "required tool missing: $tool"
done
tar --version 2>/dev/null | head -n 1 | grep -q 'GNU tar' || die "GNU tar is required (--sort, --mtime, --numeric-owner)"

# ---- Gate 2: versions ---------------------------------------------------------
read_manifest_version() {
    local f="$REPO_ROOT/$1" n v
    n="$(grep -cE '^[[:space:]]*version:[[:space:]]*"' "$f" || true)"
    [ "$n" = "1" ] || die "expected exactly one version: field in $1 (found $n)"
    v="$(sed -n 's/^[[:space:]]*version:[[:space:]]*"\([^"]*\)".*/\1/p' "$f")"
    printf '%s' "$v"
}
APP_VERSION="$(read_manifest_version app/package.blood)"
ENG_VERSION="$(read_manifest_version engine/package.blood)"
[ "$APP_VERSION" = "$ENG_VERSION" ] || die "version mismatch: app/package.blood=$APP_VERSION engine/package.blood=$ENG_VERSION"
[ -n "$VERSION" ] || VERSION="$APP_VERSION"
VERSION="${VERSION#v}"
printf '%s' "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || die "version must be numeric X.Y.Z: '$VERSION'"
[ "$VERSION" = "$APP_VERSION" ] || die "requested version $VERSION does not match manifests ($APP_VERSION)"
gate "version sync ($VERSION: app + engine manifests)"

NAME="$APP_NAME-$VERSION-linux-$ARCH"

# ---- Inputs -------------------------------------------------------------------
if [ -z "$BLOOD_BIN" ]; then BLOOD_BIN="$(command -v blood || true)"; fi
[ -n "$BLOOD_BIN" ] && [ -x "$BLOOD_BIN" ] || die "blood not found: pass --blood PATH"
BLOOD_BIN="$(readlink -f "$BLOOD_BIN")"
BLOOD_ROOT="$(dirname "$BLOOD_BIN")"
case "$WGPU_PREFIX" in /*) ;; *) die "--wgpu-prefix must be an absolute path" ;; esac
case "$WGPU_PREFIX" in *"'"*) die "--wgpu-prefix must not contain single quotes" ;; esac
[ -n "$WGPU_LICENSE_DIR" ] || WGPU_LICENSE_DIR="$WGPU_PREFIX"
[ -n "$OUT_DIR" ] || OUT_DIR="$REPO_ROOT/dist"
case "$OUT_DIR" in /*) ;; *) OUT_DIR="$REPO_ROOT/$OUT_DIR" ;; esac
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
[ "$OUT_DIR" != "$REPO_ROOT" ] || die "refusing to use the repo root as the output directory"

# ---- Gate 3: license inputs, pinned -------------------------------------------
check_sha() { # check_sha FILE SHA256
    [ -s "$1" ] || die "missing: $1"
    local got
    got="$(sha256sum "$1" | cut -d' ' -f1)"
    [ "$got" = "$2" ] || die "SHA-256 mismatch for $1: expected $2, got $got"
}
for f in LICENSE THIRD-PARTY-NOTICES.md UNICODE-LICENSE.txt; do
    [ -s "$BLOOD_ROOT/$f" ] || die "Blood $f not found next to $BLOOD_BIN"
done
check_sha "$WGPU_LICENSE_DIR/LICENSE.MIT" "$WGPU_LICENSE_MIT_SHA256"
check_sha "$WGPU_LICENSE_DIR/LICENSE.APACHE" "$WGPU_LICENSE_APACHE_SHA256"
for f in include/webgpu/webgpu.h include/webgpu/wgpu.h lib/libwgpu_native.so; do
    [ -s "$WGPU_PREFIX/$f" ] || die "missing $WGPU_PREFIX/$f"
done
gate "license inputs (Blood $BLOOD_VERSION, wgpu-native $WGPU_NATIVE_VERSION MIT + Apache-2.0 SHA-256 pinned)"

# ---- Working area (removed on exit) --------------------------------------------
WORK="$(mktemp -d)"
EXTRACT="$(mktemp -d)"
trap 'rm -rf "$WORK" "$EXTRACT"' EXIT
STAGE="$WORK/stage"
ROOT="$STAGE/$NAME"
mkdir -p "$ROOT/bin" "$ROOT/lib" "$ROOT/share/applications" "$ROOT/share/icons/hicolor/scalable/apps"

# ---- Gate 4: release build with a self-relative RUNPATH -------------------------
echo
echo "==> build (tools/build-linux.sh --release, rpath \$ORIGIN/../lib)"
BUILD_ARGS=(--blood "$BLOOD_BIN" --wgpu-prefix "$WGPU_PREFIX" --rpath '$ORIGIN/../lib' -o "$ROOT/bin/$APP_NAME")
[ -n "$DB_DIR" ] && BUILD_ARGS+=(--db "$DB_DIR")
[ -n "$CLANG_BIN" ] && BUILD_ARGS+=(--clang "$CLANG_BIN")
bash "$REPO_ROOT/tools/build-linux.sh" "${BUILD_ARGS[@]}"
EXE="$ROOT/bin/$APP_NAME"
[ -x "$EXE" ] || die "build did not produce $EXE"
gate "release build ($NAME/bin/$APP_NAME)"

# ---- Stage ------------------------------------------------------------------------
cp "$WGPU_PREFIX/lib/libwgpu_native.so" "$ROOT/lib/libwgpu_native.so"
cp "$REPO_ROOT/packaging/$APP_NAME.desktop" "$ROOT/share/applications/$APP_NAME.desktop"
cp "$REPO_ROOT/packaging/$APP_NAME.svg" "$ROOT/share/icons/hicolor/scalable/apps/$APP_NAME.svg"
cp "$REPO_ROOT/README.md" "$ROOT/README.md"
[ -s "$REPO_ROOT/LICENSE" ] || die "root LICENSE file missing: $REPO_ROOT/LICENSE"
cp "$REPO_ROOT/LICENSE" "$ROOT/LICENSE"

# THIRD-PARTY-NOTICES.md: Blood (runtime, compiled into the executable) and wgpu-native (bundled).
# Text is fenced with tildes; refuse to emit it if a fence line would close the block early.
fence() {
    [ -s "$1" ] || die "empty license input: $1"
    if grep -q '^~~~~~' "$1"; then die "license text contains a tilde fence line: $1"; fi
    printf '~~~~~text\n'
    cat "$1"
    [ -n "$(tail -c1 "$1")" ] && printf '\n'
    printf '~~~~~\n\n'
}
{
    echo "# Third-party notices"
    echo
    echo "Bloodsweeper $VERSION (Linux $ARCH) is compiled with the Blood $BLOOD_VERSION toolchain and"
    echo "bundles wgpu-native $WGPU_NATIVE_VERSION as \`lib/libwgpu_native.so\`. The notices below are"
    echo "the license texts shipped by those projects."
    echo
    echo "The executable also links dynamically against the system C library and the graphics and"
    echo "desktop libraries your distribution provides (for example libc, the Vulkan loader, and the"
    echo "Wayland, X11, FreeType and fontconfig libraries). Those are not bundled; they keep their own licenses."
    echo
    echo "## Blood $BLOOD_VERSION"
    echo
    echo "Source: https://github.com/anomalyco/blood (release v$BLOOD_VERSION). Texts from the release archive."
    echo
    echo "### LICENSE"
    echo
    fence "$BLOOD_ROOT/LICENSE"
    echo "### UNICODE-LICENSE.txt"
    echo
    fence "$BLOOD_ROOT/UNICODE-LICENSE.txt"
    echo "### THIRD-PARTY-NOTICES.md (Blood)"
    echo
    fence "$BLOOD_ROOT/THIRD-PARTY-NOTICES.md"
    echo "## wgpu-native $WGPU_NATIVE_VERSION"
    echo
    echo "Source: https://github.com/gfx-rs/wgpu-native (release $WGPU_NATIVE_VERSION). Dual-licensed under MIT or Apache-2.0; both texts are included."
    echo
    echo "### MIT (LICENSE.MIT)"
    echo
    fence "$WGPU_LICENSE_DIR/LICENSE.MIT"
    echo "### Apache-2.0 (LICENSE.APACHE)"
    echo
    fence "$WGPU_LICENSE_DIR/LICENSE.APACHE"
} > "$ROOT/THIRD-PARTY-NOTICES.md"
gate "staged layout and THIRD-PARTY-NOTICES.md"

# ---- Gate 5: ELF machine type and RUNPATH -----------------------------------------
elf_machine() { od -An -tx1 -j18 -N2 "$1" | tr -d ' \n'; }
[ "$(elf_machine "$EXE")" = "$ELF_MACHINE" ] || die "bin/$APP_NAME is not a $ARCH ELF (machine $(elf_machine "$EXE"))"
[ "$(elf_machine "$ROOT/lib/libwgpu_native.so")" = "$ELF_MACHINE" ] || die "bundled libwgpu_native.so is not a $ARCH ELF"
# RUNPATH is searched in order. The bundled entry must come first. Blood's pkg/ui adds
# /usr/local/lib after it (its own default search path); that is only a fallback and the ldd gate
# below proves the bundled copy is the one loaded.
RUNPATH="$(readelf -d "$EXE" | sed -n 's/.*Library \(runpath\|rpath\): \[\(.*\)\]/\2/p' | head -n 1)"
case "$RUNPATH" in
    '$ORIGIN/../lib'|'$ORIGIN/../lib:'*) ;;
    *) die "RUNPATH '$RUNPATH' does not start with \$ORIGIN/../lib" ;;
esac
gate "ELF machine ($ARCH) and RUNPATH ('$RUNPATH')"

# ---- Gate 6: exact file list -------------------------------------------------------
chmod -R u=rwX,go=rX "$STAGE"
chmod 0755 "$EXE" "$ROOT/lib/libwgpu_native.so"
EXPECTED_FILES=(
    "bin/$APP_NAME"
    "lib/libwgpu_native.so"
    "share/applications/$APP_NAME.desktop"
    "share/icons/hicolor/scalable/apps/$APP_NAME.svg"
    "README.md"
    "LICENSE"
    "THIRD-PARTY-NOTICES.md"
)
ACTUAL_FILES="$(cd "$STAGE" && find "$NAME" -type f | sed "s#^$NAME/##" | LC_ALL=C sort)"
WANT_FILES="$(printf '%s\n' "${EXPECTED_FILES[@]}" | LC_ALL=C sort)"
[ "$ACTUAL_FILES" = "$WANT_FILES" ] || die "staged files differ from the layout:
$ACTUAL_FILES"
gate "file list (${#EXPECTED_FILES[@]} files)"

# ---- Reproducible archive -----------------------------------------------------------
if [ -n "${SOURCE_DATE_EPOCH:-}" ]; then EPOCH="$SOURCE_DATE_EPOCH"
else EPOCH="$(git -C "$REPO_ROOT" log -1 --format=%ct 2>/dev/null || true)"
fi
printf '%s' "$EPOCH" | grep -Eq '^[0-9]+$' || die "no SOURCE_DATE_EPOCH and no git commit time to pin mtimes"
find "$STAGE" -exec touch -h -d "@$EPOCH" {} +

make_archive() { # make_archive OUTFILE
    tar --sort=name --mtime="@$EPOCH" --owner=0 --group=0 --numeric-owner -C "$STAGE" -cf - "$NAME" \
        | gzip -n -9 > "$1"
}

TGZ="$OUT_DIR/$NAME.tar.gz"
rm -f "$TGZ" "$TGZ.sha256"
make_archive "$TGZ"
make_archive "$WORK/repro.tar.gz"
[ "$(sha256sum "$TGZ" | cut -d' ' -f1)" = "$(sha256sum "$WORK/repro.tar.gz" | cut -d' ' -f1)" ] \
    || die "archive is not reproducible from the same stage"
(cd "$OUT_DIR" && sha256sum "$NAME.tar.gz" > "$NAME.tar.gz.sha256")
gate "reproducible archive (mtime @$EPOCH, owner 0:0, gzip -n)"

# ---- Gate 8: fresh extraction and self-verification ----------------------------------
(cd "$OUT_DIR" && sha256sum -c --quiet "$NAME.tar.gz.sha256") || die "checksum file does not verify the archive"
gate "checksum file ($NAME.tar.gz.sha256)"

tar -tzf "$TGZ" | grep -E '^/|(^|/)\.\./' && die "archive contains absolute or parent-relative paths" || true
tar -xzf "$TGZ" -C "$EXTRACT"
EXT="$EXTRACT/$NAME"
[ -x "$EXT/bin/$APP_NAME" ] || die "extracted executable missing"

LDD_OUT="$(env -u LD_LIBRARY_PATH -u LD_PRELOAD ldd "$EXT/bin/$APP_NAME")"
echo "$LDD_OUT" | sed 's/^/    ldd: /'
if echo "$LDD_OUT" | grep -q 'not found'; then die "ldd reports a missing library"; fi
WGPU_LINE="$(echo "$LDD_OUT" | grep 'libwgpu_native\.so' || true)"
[ "$(printf '%s\n' "$WGPU_LINE" | grep -c .)" = "1" ] || die "expected exactly one libwgpu_native.so resolution in ldd"
WGPU_RESOLVED="$(realpath -e "$(echo "$WGPU_LINE" | awk '{print $3}')")"
WGPU_BUNDLED="$(realpath -e "$EXT/lib/libwgpu_native.so")"
[ "$WGPU_RESOLVED" = "$WGPU_BUNDLED" ] \
    || die "libwgpu_native.so resolved to $WGPU_RESOLVED, not the bundled $WGPU_BUNDLED"
gate "ldd: libwgpu_native.so -> bundled $WGPU_BUNDLED"

if [ -z "$ICD" ]; then
    shopt -s nullglob
    # Ubuntu ships lvp_icd.json; some distros suffix the architecture (lvp_icd.x86_64.json).
    icds=(/usr/share/vulkan/icd.d/lvp_icd*.json)
    shopt -u nullglob
    [ "${#icds[@]}" -gt 0 ] && ICD="${icds[0]}"
fi
[ -n "$ICD" ] && [ -s "$ICD" ] || die "no Mesa lavapipe ICD found: install mesa-vulkan-drivers or pass --icd PATH"

PNG="$WORK/headless.png"
echo
echo "==> headless render (lavapipe: $ICD)"
timeout 300 env -u DISPLAY -u WAYLAND_DISPLAY \
    VK_DRIVER_FILES="$ICD" VK_ICD_FILENAMES="$ICD" \
    "$EXT/bin/$APP_NAME" --headless-render "$PNG" --frames 2 \
    || die "headless render failed (exit $?)"
[ -s "$PNG" ] || die "headless render wrote no PNG"
[ "$(head -c 8 "$PNG" | od -An -tx1 | tr -d ' \n')" = "$PNG_MAGIC" ] || die "headless output lacks the PNG signature"
[ "$(stat -c %s "$PNG")" -ge 1024 ] || die "headless PNG suspiciously small"
python3 -I - "$PNG" <<'PY' || die "headless PNG check failed"
import struct, sys, zlib

data = open(sys.argv[1], 'rb').read()
if data[:8] != b'\x89PNG\r\n\x1a\n':
    sys.exit('not a PNG')
pos, idat, ihdr = 8, [], None
while pos + 12 <= len(data):
    (length,) = struct.unpack('>I', data[pos:pos + 4])
    kind = data[pos + 4:pos + 8]
    body = data[pos + 8:pos + 8 + length]
    pos += 12 + length
    if kind == b'IHDR':
        ihdr = struct.unpack('>IIBBBBB', body)
    elif kind == b'IDAT':
        idat.append(body)
    elif kind == b'IEND':
        break
if ihdr is None or not idat:
    sys.exit('PNG has no IHDR/IDAT')
w, h, depth, ctype, _, _, interlace = ihdr
if w == 0 or h == 0:
    sys.exit('zero-sized PNG')
if depth != 8 or interlace != 0 or ctype not in (2, 6):
    sys.exit('unsupported PNG for the blank check: depth=%d colour_type=%d interlace=%d' % (depth, ctype, interlace))
bpp = 3 if ctype == 2 else 4
stride = w * bpp
raw = zlib.decompress(b''.join(idat))
if len(raw) < h * (stride + 1):
    sys.exit('truncated PNG image data')
rows = []
prev = bytearray(stride)
p = 0
for _ in range(h):
    ft = raw[p]
    line = bytearray(raw[p + 1:p + 1 + stride])
    p += stride + 1
    if ft == 1:
        for x in range(bpp, stride):
            line[x] = (line[x] + line[x - bpp]) & 0xFF
    elif ft == 2:
        for x in range(stride):
            line[x] = (line[x] + prev[x]) & 0xFF
    elif ft == 3:
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0
            line[x] = (line[x] + ((a + prev[x]) >> 1)) & 0xFF
    elif ft == 4:
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0
            b = prev[x]
            c = prev[x - bpp] if x >= bpp else 0
            pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
            pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
            line[x] = (line[x] + pr) & 0xFF
    elif ft != 0:
        sys.exit('bad PNG filter type %d' % ft)
    rows.append(line)
    prev = line
colours = set()
for gy in range(1, 9):
    for gx in range(1, 9):
        x, y = w * gx // 9, h * gy // 9
        colours.add(bytes(rows[y][x * bpp:x * bpp + 3]))
if len(colours) < 2:
    sys.exit('PNG appears blank (one colour sampled)')
print('    headless PNG: %dx%d, %d bytes, %d colours sampled' % (w, h, len(data), len(colours)))
PY
gate "headless lavapipe render (2 frames, non-blank PNG, $(stat -c %s "$PNG") bytes)"

echo
echo "package-linux-tarball: OK"
echo "  $TGZ"
echo "  $(cat "$TGZ.sha256")"

#!/usr/bin/env bash
# Builds, bundles, packages and self-verifies Bloodsweeper.app for macOS (Apple silicon).
#
#   tools/package-macos.sh [options]
#
#   --blood PATH      blood binary (default: blood on PATH). Its directory supplies the Blood license texts.
#   --version X.Y.Z   expected release version (default: the manifests' version). Must match both
#                     app/package.blood and engine/package.blood, or the script fails.
#   --out DIR         output directory (default: dist/, relative to the repo root)
#   --db DIR          Blood store directory, forwarded to tools/build-macos.sh
#   --require-render  fail when the headless Metal render cannot run, even on a host without a usable GPU
#   -h, --help        show this help
#
# Output (in --out):
#   bloodsweeper-<ver>-macos-arm64-app.tar.gz   + .sha256
#   bloodsweeper-<ver>-macos-arm64.dmg          + .sha256
#
# Both hold Bloodsweeper.app, README.md, LICENSE and THIRD-PARTY-NOTICES.md. The tarball has one
# top-level directory; the disk image adds an /Applications symlink for drag-to-install.
#
# Gates, in order (fail-closed; numbers match RELEASING.md):
#   M1  macOS arm64 host and packaging tools
#   M2  app/ and engine/ manifest versions match each other and --version; license inputs present
#   M3-M5  tools/build-macos.sh: toolchain, lock, check, lint, release build
#   M6  Mach-O: arm64 only, platform MACOS, minos equal to the deployment target, system dylibs only
#   M7  bundle: icon, Info.plist and exact file list
#   M8  ad-hoc signature verifies
#   M9  tarball is reproducible, its checksum verifies, and the extracted app is intact and signed
#   M10 disk image verifies, its checksum verifies, and the mounted app is intact and signed
#   M11 headless Metal render of the extracted app writes a non-blank PNG. Skipped, with a warning,
#       only when the host has no Metal device or a virtual one that cannot open the renderer.
#
# The signature is ad-hoc and the app is not notarized: Gatekeeper asks users to confirm first launch.
# Runs under the bash 3.2 that macOS ships, so no bash 4 syntax.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=macos-toolchain.env
. "$REPO_ROOT/tools/macos-toolchain.env"
export MACOSX_DEPLOYMENT_TARGET
# Keep AppleDouble (._*) files out of copies and archives.
export COPYFILE_DISABLE=1
# A caller's CPU override would make the release unportable; Blood's default is apple-m1.
unset BLOOD_CPU

APP_TITLE="Bloodsweeper"
BUNDLE_ID="com.github.olegpust.bloodsweeper"
DOCS=(README.md LICENSE THIRD-PARTY-NOTICES.md)

die() { echo "package-macos: $*" >&2; exit 1; }
gate() { echo "[PASS] $*"; }

BLOOD_BIN=""
VERSION=""
OUT_DIR=""
DB_DIR=""
REQUIRE_RENDER=0

while [ $# -gt 0 ]; do
    case "$1" in
        --blood|--version|--out|--db) [ $# -ge 2 ] || die "$1 needs a value" ;;
    esac
    case "$1" in
        --blood)          BLOOD_BIN="$2"; shift 2 ;;
        --version)        VERSION="$2"; shift 2 ;;
        --out)            OUT_DIR="$2"; shift 2 ;;
        --db)             DB_DIR="$2"; shift 2 ;;
        --require-render) REQUIRE_RENDER=1; shift ;;
        -h|--help)        sed -n '2,34p' "$0"; exit 0 ;;
        *)                die "unknown argument: $1" ;;
    esac
done

# ---- M1: host and tools -------------------------------------------------------------
[ "$(uname -s)" = "Darwin" ] || die "macOS only"
[ "$(uname -m)" = "arm64" ] || die "Apple silicon required (this host is $(uname -m))"
for tool in xcrun lipo otool sips iconutil plutil codesign hdiutil shasum gzip python3 perl git; do
    command -v "$tool" >/dev/null 2>&1 || die "required tool missing: $tool"
done
# The system tar: Homebrew's GNU tar may shadow it and lacks the metadata flags used below.
TAR=/usr/bin/tar
case "$("$TAR" --version)" in bsdtar*) ;; *) die "$TAR is not bsdtar" ;; esac
gate "M1 host (macOS arm64) and packaging tools"

# ---- M2: versions and license inputs --------------------------------------------------
read_manifest_version() {
    local f="$REPO_ROOT/$1" n
    n="$(grep -cE '^[[:space:]]*version:[[:space:]]*"' "$f" || true)"
    [ "$n" = "1" ] || die "expected exactly one version: field in $1 (found $n)"
    sed -n 's/^[[:space:]]*version:[[:space:]]*"\([^"]*\)".*/\1/p' "$f"
}
APP_VERSION="$(read_manifest_version app/package.blood)"
ENG_VERSION="$(read_manifest_version engine/package.blood)"
[ "$APP_VERSION" = "$ENG_VERSION" ] || die "version mismatch: app/package.blood=$APP_VERSION engine/package.blood=$ENG_VERSION"
[ -n "$VERSION" ] || VERSION="$APP_VERSION"
VERSION="${VERSION#v}"
grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' <<< "$VERSION" || die "version must be numeric X.Y.Z: '$VERSION'"
[ "$VERSION" = "$APP_VERSION" ] || die "requested version $VERSION does not match manifests ($APP_VERSION)"

if [ -z "$BLOOD_BIN" ]; then BLOOD_BIN="$(command -v blood || true)"; fi
[ -n "$BLOOD_BIN" ] && [ -x "$BLOOD_BIN" ] || die "blood not found: pass --blood PATH"
BLOOD_BIN="$(readlink -f "$BLOOD_BIN")"
BLOOD_ROOT="$(dirname "$BLOOD_BIN")"
for f in LICENSE UNICODE-LICENSE.txt THIRD-PARTY-NOTICES.md; do
    [ -s "$BLOOD_ROOT/$f" ] || die "Blood $f not found next to $BLOOD_BIN"
done
for f in README.md LICENSE app/packaging/bloodsweeper.ico; do
    [ -s "$REPO_ROOT/$f" ] || die "missing $f"
done
gate "M2 version sync ($VERSION: app + engine manifests) and license inputs"

[ -n "$OUT_DIR" ] || OUT_DIR="$REPO_ROOT/dist"
case "$OUT_DIR" in /*) ;; *) OUT_DIR="$REPO_ROOT/$OUT_DIR" ;; esac
mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"
[ "$OUT_DIR" != "$REPO_ROOT" ] || die "refusing to use the repo root as the output directory"

BASE="bloodsweeper-$VERSION-macos-arm64"
NAME="$BASE-app"
TGZ="$OUT_DIR/$NAME.tar.gz"
DMG="$OUT_DIR/$BASE.dmg"
rm -f "$TGZ" "$TGZ.sha256" "$DMG" "$DMG.sha256"

# ---- Working area (removed on exit) -----------------------------------------------------
WORK="$(mktemp -d)"
MOUNT="$WORK/mount"
MOUNTED=0
detach_image() {
    local i
    for i in 1 2 3 4 5; do
        if hdiutil detach "$MOUNT" -quiet; then MOUNTED=0; return 0; fi
        sleep "$i"
    done
    hdiutil detach "$MOUNT" -force -quiet && MOUNTED=0
}
cleanup() {
    if [ "$MOUNTED" -eq 1 ]; then detach_image || true; fi
    # Never delete through a volume that is still mounted.
    if [ "$MOUNTED" -eq 0 ]; then rm -rf "$WORK"; fi
}
trap cleanup EXIT

STAGE="$WORK/stage"
ROOT="$STAGE/$NAME"
APP="$ROOT/$APP_TITLE.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$WORK/build"

# ---- M3-M5: release build -----------------------------------------------------------------
echo
echo "==> build (tools/build-macos.sh)"
BUILD_ARGS=(--blood "$BLOOD_BIN" -o "$WORK/build/bloodsweeper")
if [ -n "$DB_DIR" ]; then BUILD_ARGS+=(--db "$DB_DIR"); fi
bash "$REPO_ROOT/tools/build-macos.sh" "${BUILD_ARGS[@]}"
EXE="$APP/Contents/MacOS/$APP_TITLE"
install -m 755 "$WORK/build/bloodsweeper" "$EXE"
gate "M3-M5 release build"

# ---- M6: Mach-O -----------------------------------------------------------------------------
ARCHS="$(lipo -archs "$EXE" | xargs)"
[ "$ARCHS" = "arm64" ] || die "executable architectures are '$ARCHS', expected arm64"
BUILD_INFO="$(xcrun vtool -show-build "$EXE")"
PLATFORM="$(printf '%s\n' "$BUILD_INFO" | awk '$1 == "platform" { print $2 }')"
MINOS="$(printf '%s\n' "$BUILD_INFO" | awk '$1 == "minos" { print $2 }')"
[ "$PLATFORM" = "MACOS" ] || die "Mach-O platform is '$PLATFORM', expected MACOS"
[ "$MINOS" = "$MACOSX_DEPLOYMENT_TARGET" ] || die "Mach-O minos is '$MINOS', expected $MACOSX_DEPLOYMENT_TARGET"
DYLIBS="$(otool -L "$EXE" | sed 1d | awk '{ print $1 }')"
[ -n "$DYLIBS" ] || die "otool listed no linked libraries"
FOREIGN="$(printf '%s\n' "$DYLIBS" | grep -Ev '^(/usr/lib/|/System/Library/)' || true)"
[ -z "$FOREIGN" ] || die "executable links non-system libraries: $FOREIGN"
gate "M6 Mach-O (arm64, MACOS, minos $MINOS, system libraries only)"

# ---- Icon -------------------------------------------------------------------------------------
# The PNG frames of app/packaging/bloodsweeper.ico are the reference rendering of
# packaging/bloodsweeper.svg, so no SVG renderer is needed. 256 px is the largest frame. Larger
# iconset entries are left out: they would only be upscaled copies.
ICONSET="$WORK/$APP_TITLE.iconset"
mkdir -p "$ICONSET"
python3 -I - "$REPO_ROOT/app/packaging/bloodsweeper.ico" "$WORK" <<'PY' || die "could not read the icon frames"
import struct, sys

data = open(sys.argv[1], 'rb').read()
reserved, kind, count = struct.unpack_from('<HHH', data, 0)
if (reserved, kind) != (0, 1):
    sys.exit('not an ICO file')
frames = {}
for i in range(count):
    size, offset = struct.unpack_from('<II', data, 6 + 16 * i + 8)
    png = data[offset:offset + size]
    if len(png) != size or png[:8] != b'\x89PNG\r\n\x1a\n':
        sys.exit('ICO frame %d is not a complete PNG' % i)
    w, h = struct.unpack_from('>II', png, 16)
    if w == h:
        frames[w] = png
for px in (16, 32, 256):
    if px not in frames:
        sys.exit('ICO has no %d px frame' % px)
    with open('%s/icon-%d.png' % (sys.argv[2], px), 'wb') as f:
        f.write(frames[px])
PY
for px in 64 128; do
    sips -z "$px" "$px" "$WORK/icon-256.png" --out "$WORK/icon-$px.png" >/dev/null
done
cp "$WORK/icon-16.png"  "$ICONSET/icon_16x16.png"
cp "$WORK/icon-32.png"  "$ICONSET/icon_16x16@2x.png"
cp "$WORK/icon-32.png"  "$ICONSET/icon_32x32.png"
cp "$WORK/icon-64.png"  "$ICONSET/icon_32x32@2x.png"
cp "$WORK/icon-128.png" "$ICONSET/icon_128x128.png"
cp "$WORK/icon-256.png" "$ICONSET/icon_128x128@2x.png"
cp "$WORK/icon-256.png" "$ICONSET/icon_256x256.png"
ICNS="$APP/Contents/Resources/$APP_TITLE.icns"
iconutil -c icns "$ICONSET" -o "$ICNS"
[ "$(head -c 4 "$ICNS")" = "icns" ] || die "iconutil did not write an icns file"

# ---- Info.plist -----------------------------------------------------------------------------------
PLIST="$APP/Contents/Info.plist"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleName</key><string>$APP_TITLE</string>
    <key>CFBundleDisplayName</key><string>$APP_TITLE</string>
    <key>CFBundleExecutable</key><string>$APP_TITLE</string>
    <key>CFBundleIconFile</key><string>$APP_TITLE.icns</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>$MACOSX_DEPLOYMENT_TARGET</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.games</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$PLIST" >/dev/null || die "Info.plist is malformed"
expect_key() { # expect_key KEY VALUE
    local got
    got="$(plutil -extract "$1" raw -o - "$PLIST")" || die "Info.plist has no $1"
    [ "$got" = "$2" ] || die "Info.plist $1 is '$got', expected '$2'"
}
expect_key CFBundleIdentifier "$BUNDLE_ID"
expect_key CFBundleExecutable "$APP_TITLE"
expect_key CFBundleIconFile "$APP_TITLE.icns"
expect_key CFBundleShortVersionString "$VERSION"
expect_key CFBundleVersion "$VERSION"
expect_key LSMinimumSystemVersion "$MACOSX_DEPLOYMENT_TARGET"
expect_key NSHighResolutionCapable true

# ---- Documents --------------------------------------------------------------------------------------
install -m 644 "$REPO_ROOT/README.md" "$ROOT/README.md"
install -m 644 "$REPO_ROOT/LICENSE" "$ROOT/LICENSE"
# License text is fenced with tildes; refuse to emit it if a line would close the block early.
fence() {
    if grep -q '^~~~~~' "$1"; then die "license text contains a tilde fence line: $1"; fi
    printf '~~~~~text\n'
    cat "$1"
    [ -z "$(tail -c1 "$1")" ] || printf '\n'
    printf '~~~~~\n\n'
}
{
    echo "# Third-party notices"
    echo
    echo "Bloodsweeper $VERSION (macOS arm64) is compiled with the Blood $BLOOD_VERSION toolchain. The notices"
    echo "below are the license texts shipped by that project."
    echo
    echo "The executable links only against libraries and frameworks that are part of macOS. Nothing else"
    echo "is bundled."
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
} > "$ROOT/THIRD-PARTY-NOTICES.md"

# ---- M8 (sign), then M7 (file list, which includes the signature) --------------------------------------
chmod -R u=rwX,go=rX "$STAGE"
verify_signature() { # verify_signature APP
    codesign --verify --deep --strict --verbose=2 "$1" || die "signature does not verify: $1"
}
codesign --force --deep --sign - "$APP"
verify_signature "$APP"
SIGN_INFO="$(codesign -d --verbose=2 "$APP" 2>&1)"
grep -qx "Identifier=$BUNDLE_ID" <<< "$SIGN_INFO" || die "signature identifier is not $BUNDLE_ID"
grep -qx "Signature=adhoc" <<< "$SIGN_INFO" || die "signature is not ad-hoc"

WANT_FILES="$(printf '%s\n' \
    "$APP_TITLE.app/Contents/Info.plist" \
    "$APP_TITLE.app/Contents/MacOS/$APP_TITLE" \
    "$APP_TITLE.app/Contents/Resources/$APP_TITLE.icns" \
    "$APP_TITLE.app/Contents/_CodeSignature/CodeResources" \
    "${DOCS[@]}" | LC_ALL=C sort)"
list_files() { (cd "$1" && find . ! -type d | sed 's#^\./##' | LC_ALL=C sort); }
[ "$(list_files "$ROOT")" = "$WANT_FILES" ] || die "staged files differ from the layout:
$(list_files "$ROOT")"
gate "M7 $APP_TITLE.app (icon, Info.plist, exact file list)"
gate "M8 ad-hoc signature ($BUNDLE_ID)"

# ---- M9: tarball ------------------------------------------------------------------------------------------
EPOCH="${SOURCE_DATE_EPOCH:-$(git -C "$REPO_ROOT" log -1 --format=%ct)}"
grep -Eq '^[0-9]+$' <<< "$EPOCH" || die "no usable SOURCE_DATE_EPOCH or commit time: '$EPOCH'"
python3 -I - "$STAGE" "$EPOCH" <<'PY'
import os, sys

root, epoch = sys.argv[1], int(sys.argv[2])
for folder, _, names in os.walk(root, topdown=False):
    for name in names:
        os.utime(os.path.join(folder, name), (epoch, epoch), follow_symlinks=False)
    os.utime(folder, (epoch, epoch))
PY
(cd "$STAGE" && find "$NAME" | LC_ALL=C sort) > "$WORK/files.txt"
make_archive() { # make_archive OUTFILE
    (cd "$STAGE" && "$TAR" -c -f - --format ustar --no-recursion \
        --no-mac-metadata --no-xattrs --no-acls --no-fflags \
        --uid 0 --gid 0 --uname root --gname wheel -T "$WORK/files.txt") | gzip -n -9 > "$1"
}
make_archive "$TGZ"
make_archive "$WORK/repeat.tar.gz"
cmp -s "$TGZ" "$WORK/repeat.tar.gz" || die "archive is not reproducible from the same stage"

write_checksum() { # write_checksum FILE
    (
        cd "$(dirname "$1")"
        shasum -a 256 "$(basename "$1")" > "$(basename "$1").sha256"
        shasum -a 256 -c "$(basename "$1").sha256"
    ) || die "checksum file does not verify: $1"
}
# The staged tree is the reference; the packaged copy must match it byte for byte.
verify_copy() { # verify_copy DIR
    local f
    diff -r "$APP" "$1/$APP_TITLE.app" || die "packaged app differs from the staged app: $1"
    for f in "${DOCS[@]}"; do cmp "$ROOT/$f" "$1/$f" || die "packaged $f differs"; done
    [ -x "$1/$APP_TITLE.app/Contents/MacOS/$APP_TITLE" ] || die "packaged executable is not executable: $1"
    verify_signature "$1/$APP_TITLE.app"
}
write_checksum "$TGZ"
EXTRACT="$WORK/extract"
mkdir -p "$EXTRACT"
"$TAR" -xzf "$TGZ" -C "$EXTRACT"
[ "$(ls -A "$EXTRACT")" = "$NAME" ] || die "archive has more than one top-level entry"
[ "$(list_files "$EXTRACT/$NAME")" = "$WANT_FILES" ] || die "archive contents differ from the layout"
verify_copy "$EXTRACT/$NAME"
gate "M9 $NAME.tar.gz (reproducible, checksum, extracted app verified)"

# ---- M10: disk image ------------------------------------------------------------------------------------------
IMAGE_ROOT="$WORK/image"
cp -Rp "$ROOT" "$IMAGE_ROOT"
ln -s /Applications "$IMAGE_ROOT/Applications"
retry() { # retry COMMAND...: hdiutil reports "Resource busy" at random on CI hosts
    local i
    for i in 1 2 3 4 5; do
        if "$@"; then return 0; fi
        echo "    attempt $i failed: $1 $2" >&2
        sleep $((i * 2))
    done
    return 1
}
retry hdiutil create -quiet -volname "$APP_TITLE" -srcfolder "$IMAGE_ROOT" -fs HFS+ \
    -format UDZO -imagekey zlib-level=9 -ov "$DMG" || die "hdiutil create failed"
write_checksum "$DMG"
hdiutil verify -quiet "$DMG" || die "hdiutil verify failed"
mkdir -p "$MOUNT"
retry hdiutil attach "$DMG" -quiet -readonly -nobrowse -noautoopen -mountpoint "$MOUNT" || die "hdiutil attach failed"
MOUNTED=1
WANT_TOP="$(printf '%s\n' Applications "$APP_TITLE.app" "${DOCS[@]}" | LC_ALL=C sort)"
GOT_TOP="$(cd "$MOUNT" && find . -mindepth 1 -maxdepth 1 ! -name '.*' | sed 's#^\./##' | LC_ALL=C sort)"
[ "$GOT_TOP" = "$WANT_TOP" ] || die "disk image contents differ from the layout:
$GOT_TOP"
[ "$(readlink "$MOUNT/Applications")" = "/Applications" ] || die "disk image has no /Applications symlink"
verify_copy "$MOUNT"
detach_image || die "could not detach the disk image"
gate "M10 $BASE.dmg (checksum, mounted app verified, /Applications symlink)"

# ---- M11: headless Metal render -----------------------------------------------------------------------------------
# Asks Metal directly, so a missing GPU can be told apart from a broken app.
cat > "$WORK/probe.m" <<'OBJC'
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
int main(void) {
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (!device) return 3;
        puts(device.name.UTF8String);
        return 0;
    }
}
OBJC
xcrun clang -fobjc-arc -framework Foundation -framework Metal "$WORK/probe.m" -o "$WORK/probe" \
    || die "could not compile the Metal probe"
PROBE_STATUS=0
METAL_DEVICE="$("$WORK/probe")" || PROBE_STATUS=$?
case "$PROBE_STATUS" in
    0) ;;
    3) METAL_DEVICE="" ;;
    *) die "Metal probe crashed (exit $PROBE_STATUS)" ;;
esac

skip_render() {
    [ "$REQUIRE_RENDER" -eq 0 ] || die "headless render required, but $1"
    echo "[SKIP] M11 headless Metal render NOT verified: $1"
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::warning title=Headless render skipped::$1"; fi
}

PNG="$WORK/headless.png"
mkdir -p "$WORK/home"
echo
echo "==> headless render (Metal device: ${METAL_DEVICE:-none})"
if [ -z "$METAL_DEVICE" ]; then
    skip_render "this host has no Metal device"
else
    # macOS has no timeout(1); the alarm survives exec and kills a hung app.
    RENDER_STATUS=0
    HOME="$WORK/home" perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 60 \
        "$EXTRACT/$NAME/$APP_TITLE.app/Contents/MacOS/$APP_TITLE" --headless-render "$PNG" --frames 2 \
        || RENDER_STATUS=$?
    # Exit 2 is the app's "no window could be opened", which a virtual GPU can cause. Any other
    # failure, a crash, a hang or a bad picture, is fatal on every host.
    case "$RENDER_STATUS:$METAL_DEVICE" in
        0:*)
            python3 -I - "$PNG" <<'PY' || die "headless PNG check failed"
import struct, sys, zlib

data = open(sys.argv[1], 'rb').read()
if data[:8] != b'\x89PNG\r\n\x1a\n':
    sys.exit('not a PNG')
pos, idat, header = 8, b'', None
while pos + 12 <= len(data):
    (length,) = struct.unpack_from('>I', data, pos)
    kind, body = data[pos + 4:pos + 8], data[pos + 8:pos + 8 + length]
    pos += 12 + length
    if kind == b'IHDR':
        header = struct.unpack('>IIBBBBB', body)
    elif kind == b'IDAT':
        idat += body
if header is None:
    sys.exit('PNG has no IHDR')
w, h, depth, colour, _, _, interlace = header
if not w or not h or depth != 8 or interlace or colour not in (2, 6):
    sys.exit('unsupported PNG: %r' % (header,))
bpp = 3 if colour == 2 else 4
stride = w * bpp
raw = zlib.decompress(idat)
if len(raw) != h * (stride + 1):
    sys.exit('truncated PNG image data')


def paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    return a if pa <= pb and pa <= pc else b if pb <= pc else c


wanted = {h * i // 9 for i in range(1, 9)}
colours, prev = set(), bytearray(stride)
for y in range(h):
    start = y * (stride + 1)
    kind, line = raw[start], bytearray(raw[start + 1:start + 1 + stride])
    if kind > 4:
        sys.exit('bad PNG filter type %d' % kind)
    for x in range(stride if kind else 0):
        a = line[x - bpp] if x >= bpp else 0
        c = prev[x - bpp] if x >= bpp else 0
        b = prev[x]
        line[x] = (line[x] + (0, a, b, (a + b) // 2, paeth(a, b, c))[kind]) & 255
    if y in wanted:
        for i in range(1, 9):
            x = w * i // 9 * bpp
            colours.add(bytes(line[x:x + 3]))
    prev = line
if len(colours) < 2:
    sys.exit('PNG appears blank (one colour sampled)')
print('    headless PNG: %dx%d, %d bytes, %d colours sampled' % (w, h, len(data), len(colours)))
PY
            gate "M11 headless Metal render (2 frames, non-blank PNG)"
            ;;
        2:*Paravirtual*|2:*paravirtual*)
            skip_render "the virtual GPU '$METAL_DEVICE' could not open the renderer (see the message above)"
            ;;
        *)
            die "headless render failed (exit $RENDER_STATUS) on '$METAL_DEVICE'"
            ;;
    esac
fi

echo
echo "package-macos: OK"
for f in "$TGZ" "$DMG"; do
    echo "  $f"
    echo "  $(cat "$f.sha256")"
done

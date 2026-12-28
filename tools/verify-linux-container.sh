#!/usr/bin/env bash
# Runs INSIDE a clean ubuntu:24.04 container. Invoked by tools/verify-linux-docker.sh with the source
# tree already extracted at /work. Writes artifacts to /out (a bind mount on the host).
#
# Steps mirror .github/workflows/linux-release.yml (x86_64 leg), then add checks that do not trust
# the packager's own gates:
#   build + blood check/lint/test --engine native, package, package again (byte-identical archive),
#   fresh extraction: checksum, file list, RUNPATH, ldd, headless render, PNG signature.
set -euo pipefail

cd /work
OUT=/out
DB=/tmp/blood-db-linux
TC=/opt/bs-toolchain
BLOOD="$TC/blood/blood"

die() { echo "verify-linux-container: FAIL: $*" >&2; exit 1; }
step() { echo; echo "##### $*"; }

case "$(uname -m)" in
    x86_64) ARCH=x86_64 ;;
    *) die "this container check is for x86_64 hosts (got $(uname -m))" ;;
esac

step "install toolchain packages (same list as the workflow)"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq >/dev/null
apt-get install -y -qq \
    ca-certificates curl unzip git binutils python3 \
    clang-20 lld-20 \
    libwayland-dev libxkbcommon-dev libxcb1-dev libxcb-randr0-dev \
    libfreetype-dev libharfbuzz-dev libfontconfig-dev \
    libvulkan1 mesa-vulkan-drivers fonts-dejavu-core >/dev/null
# The tree is root-owned here, not the checkout owner: allow git to read it.
git config --global --add safe.directory /work
clang-20 --version | head -n 1

step "fetch and SHA-256 verify the pinned toolchain"
bash tools/fetch-linux-toolchain.sh --arch "$ARCH" --dest "$TC"

step "install wgpu-native where Blood searches (/usr/local)"
mkdir -p /usr/local/include /usr/local/lib
cp -a "$TC/wgpu/include/." /usr/local/include/
cp -a "$TC/wgpu/lib/." /usr/local/lib/
ldconfig
export PATH="$TC/blood:$PATH"
blood --version

step "build + check + lint + test --engine native (tools/build-linux.sh --test)"
bash tools/build-linux.sh --blood "$BLOOD" --db "$DB" --test -o /tmp/bs-ci/bloodsweeper

step "package (tools/package-linux-tarball.sh)"
bash tools/package-linux-tarball.sh --arch "$ARCH" --blood "$BLOOD" --wgpu-license-dir "$TC/wgpu" \
    --db "$DB" --out "$OUT/dist"

step "package again; the two archives must be byte-identical"
bash tools/package-linux-tarball.sh --arch "$ARCH" --blood "$BLOOD" --wgpu-license-dir "$TC/wgpu" \
    --db "$DB" --out "$OUT/dist-repeat"
NAME="bloodsweeper-$(sed -n 's/^[[:space:]]*version:[[:space:]]*"\([^"]*\)".*/\1/p' app/package.blood | head -n 1)-linux-$ARCH"
cmp "$OUT/dist/$NAME.tar.gz" "$OUT/dist-repeat/$NAME.tar.gz" || die "archives differ between runs"
echo "IDENTICAL: $(sha256sum "$OUT/dist/$NAME.tar.gz")"

step "independent check of the shipped tarball in a fresh directory"
FRESH=/tmp/fresh
rm -rf "$FRESH" && mkdir -p "$FRESH"
(cd "$OUT/dist" && sha256sum -c "$NAME.tar.gz.sha256")
tar -tvzf "$OUT/dist/$NAME.tar.gz"
tar -xzf "$OUT/dist/$NAME.tar.gz" -C "$FRESH"
E="$FRESH/$NAME"
echo "--- RUNPATH:"
readelf -d "$E/bin/bloodsweeper" | grep -i 'runpath\|rpath' || die "no RUNPATH recorded"
echo "--- ldd with LD_LIBRARY_PATH unset:"
LDD="$(env -u LD_LIBRARY_PATH -u LD_PRELOAD ldd "$E/bin/bloodsweeper")"
echo "$LDD" | grep -E 'wgpu|not found' || true
if echo "$LDD" | grep -q 'not found'; then die "unresolved library"; fi
RESOLVED="$(realpath "$(echo "$LDD" | awk '/libwgpu_native\.so/{print $3}')")"
BUNDLED="$(realpath "$E/lib/libwgpu_native.so")"
[ "$RESOLVED" = "$BUNDLED" ] || die "libwgpu_native.so resolves to $RESOLVED, not $BUNDLED"
echo "libwgpu_native.so resolves to the bundled copy: $BUNDLED"

echo "--- headless render on Mesa lavapipe (2 frames):"
env -u DISPLAY -u WAYLAND_DISPLAY \
    VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json \
    "$E/bin/bloodsweeper" --headless-render "$OUT/headless-check.png" --frames 2
echo "exit=$?"
SIG="$(head -c 8 "$OUT/headless-check.png" | od -An -tx1 | tr -d ' \n')"
[ "$SIG" = "89504e470d0a1a0a" ] || die "PNG signature is $SIG"
echo "PNG signature ok, $(stat -c %s "$OUT/headless-check.png") bytes -> $OUT/headless-check.png"

step "desktop entry and icon present in the tarball"
test -s "$E/share/applications/bloodsweeper.desktop"
test -s "$E/share/icons/hicolor/scalable/apps/bloodsweeper.svg"
grep -q '^Exec=bloodsweeper$' "$E/share/applications/bloodsweeper.desktop"
grep -q '^Icon=bloodsweeper$' "$E/share/applications/bloodsweeper.desktop"
echo "desktop entry and icon ok"

echo
echo "verify-linux-container: ALL CHECKS PASSED ($NAME.tar.gz)"

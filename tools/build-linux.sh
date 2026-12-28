#!/usr/bin/env bash
# Builds Bloodsweeper natively on Linux with the pinned Blood toolchain.
#
#   tools/build-linux.sh [options]
#
#   --blood PATH          blood binary (default: blood on PATH). Must report Blood $BLOOD_VERSION.
#   --clang PATH          C compiler driver for Blood (default: clang-20, else clang). Must be >= 19.
#   --wgpu-prefix PATH    wgpu-native prefix with include/webgpu/{webgpu,wgpu}.h and lib/libwgpu_native.so
#                         (default: /usr/local, where README.md installs it). Use a system prefix:
#                         Blood's pkg/ui refuses C headers outside its package root unless they live
#                         under a system prefix, so a prefix like /opt/wgpu fails `blood test` with
#                         "outside package root". Verified with /usr/local.
#   -o, --out PATH        output executable (default: bloodsweeper at the repo root).
#                         Relative paths resolve against the repo root.
#   --rpath RPATH         runtime search path baked into the executable (default: WGPU_PREFIX/lib).
#                         tools/package-linux-tarball.sh passes '$ORIGIN/../lib' so the tarball is
#                         self-contained.
#   --db DIR              Blood store directory (passed as blood --db). Default: blood's own.
#   --test                also run `blood test --engine native`.
#   --offline             `blood pkg fetch --offline` (use the local package cache only).
#   -h, --help            show this help.
#
# Gates, in order (fail-closed): toolchain pin, clang version, wgpu headers/lib, package.lock clean
# after `blood pkg fetch`, blood check, blood lint, [blood test --engine native], release build.
#
# Mechanism: Blood compiles and links C through $BLOOD_CC. This script writes a small wrapper that
# execs the clang driver and adds -DUI_LINUX_HAS_WGPU=1, -I<wgpu>/include, -L<wgpu>/lib and
# -Wl,-rpath,<rpath>, then exports BLOOD_CC to point at it. See README.md (Linux) for background.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=linux-toolchain.env
. "$REPO_ROOT/tools/linux-toolchain.env"

die() { echo "build-linux: $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }

BLOOD_BIN=""
CLANG_BIN=""
WGPU_PREFIX="/usr/local"
OUT="bloodsweeper"
RPATH=""
DB_DIR=""
RUN_TESTS=0
OFFLINE=0

while [ $# -gt 0 ]; do
    case "$1" in
        --blood)        BLOOD_BIN="${2:-}"; shift 2 ;;
        --clang)        CLANG_BIN="${2:-}"; shift 2 ;;
        --wgpu-prefix)  WGPU_PREFIX="${2:-}"; shift 2 ;;
        -o|--out)       OUT="${2:-}"; shift 2 ;;
        --rpath)        RPATH="${2:-}"; shift 2 ;;
        --db)           DB_DIR="${2:-}"; shift 2 ;;
        --test)         RUN_TESTS=1; shift ;;
        --offline)      OFFLINE=1; shift ;;
        -h|--help)      sed -n '2,27p' "$0"; exit 0 ;;
        *)              die "unknown argument: $1" ;;
    esac
done

[ "$(uname -s)" = "Linux" ] || die "this script builds Linux executables only"

# ---- Resolve tools ------------------------------------------------------------
if [ -z "$BLOOD_BIN" ]; then
    BLOOD_BIN="$(command -v blood || true)"
fi
[ -n "$BLOOD_BIN" ] && [ -x "$BLOOD_BIN" ] || die "blood not found: pass --blood PATH or put blood $BLOOD_VERSION on PATH"
BLOOD_BIN="$(cd "$(dirname "$BLOOD_BIN")" && pwd)/$(basename "$BLOOD_BIN")"

if [ -z "$CLANG_BIN" ]; then
    if command -v clang-20 >/dev/null 2>&1; then CLANG_BIN="$(command -v clang-20)"
    elif command -v clang >/dev/null 2>&1; then CLANG_BIN="$(command -v clang)"
    else die "no clang found: install clang-20 (Ubuntu 24.04) or pass --clang PATH"
    fi
fi
[ -x "$CLANG_BIN" ] || CLANG_BIN="$(command -v "$CLANG_BIN" || true)"
[ -n "$CLANG_BIN" ] && [ -x "$CLANG_BIN" ] || die "clang driver not executable: $CLANG_BIN"

case "$WGPU_PREFIX" in /*) ;; *) die "--wgpu-prefix must be an absolute path: $WGPU_PREFIX" ;; esac
case "$OUT" in /*) ;; *) OUT="$REPO_ROOT/$OUT" ;; esac
mkdir -p "$(dirname "$OUT")"
OUT="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"
[ -z "$RPATH" ] && RPATH="$WGPU_PREFIX/lib"
DB_ARGS=()
if [ -n "$DB_DIR" ]; then
    mkdir -p "$DB_DIR"
    DB_ARGS=(--db "$DB_DIR")
fi

# Paths are spliced into the wrapper below, so refuse anything that would break its quoting.
for p in "$BLOOD_BIN" "$CLANG_BIN" "$WGPU_PREFIX" "$RPATH" "$OUT" "$REPO_ROOT"; do
    case "$p" in *"'"*|*$'\n'*) die "path contains a quote or newline: $p" ;; esac
done

# ---- Gate 1: toolchain pin ----------------------------------------------------
step "toolchain pin"
BANNER="$("$BLOOD_BIN" --version 2>&1 | head -n 1 || true)"
case "$BANNER" in
    "blood $BLOOD_VERSION "*|"blood $BLOOD_VERSION") ;;
    *) die "wrong Blood toolchain: expected $BLOOD_VERSION, got '$BANNER' ($BLOOD_BIN)" ;;
esac
echo "    $BANNER"

# ---- Gate 2: clang (C23 #embed needs clang >= 19) ------------------------------
step "clang"
CLANG_VERSION_LINE="$("$CLANG_BIN" --version | head -n 1)"
CLANG_MAJOR="$(printf '%s\n' "$CLANG_VERSION_LINE" | sed -n 's/.*version \([0-9][0-9]*\).*/\1/p' | head -n 1)"
[ -n "$CLANG_MAJOR" ] || die "could not parse clang version from: $CLANG_VERSION_LINE"
[ "$CLANG_MAJOR" -ge 19 ] || die "clang $CLANG_MAJOR is too old (need >= 19 for C23 #embed): $CLANG_VERSION_LINE"
echo "    $CLANG_VERSION_LINE ($CLANG_BIN)"

# ---- Gate 3: wgpu-native present ---------------------------------------------
step "wgpu-native at $WGPU_PREFIX"
for f in include/webgpu/webgpu.h include/webgpu/wgpu.h lib/libwgpu_native.so; do
    [ -s "$WGPU_PREFIX/$f" ] || die "missing $WGPU_PREFIX/$f (install wgpu-native $WGPU_NATIVE_VERSION or pass --wgpu-prefix)"
done
echo "    headers and libwgpu_native.so found"

# ---- Wrapper: BLOOD_CC -----------------------------------------------------------
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
WRAPPER="$WORK/blood-cc"
{
    printf '%s\n' '#!/bin/sh'
    printf '%s\n' "# Generated by tools/build-linux.sh: clang driver plus wgpu-native search paths."
    # Flags go before "$@": Blood may end its command line with `--` followed by input files.
    printf "exec '%s' -DUI_LINUX_HAS_WGPU=1 '-I%s/include' '-L%s/lib' '-Wl,-rpath,%s' \"\$@\"\n" \
        "$CLANG_BIN" "$WGPU_PREFIX" "$WGPU_PREFIX" "$RPATH"
} > "$WRAPPER"
chmod 0755 "$WRAPPER"
export BLOOD_CC="$WRAPPER"
echo "    BLOOD_CC=$WRAPPER (rpath: $RPATH)"

# ---- Gates 4-7: lock, check, lint, test, build ---------------------------------
cd "$REPO_ROOT"
# `blood pkg` does not open a store and rejects --db, so only store verbs get DB_ARGS.
BLOOD=("$BLOOD_BIN")
if [ "${#DB_ARGS[@]}" -gt 0 ]; then BLOOD+=("${DB_ARGS[@]}"); fi

step "blood pkg fetch$([ "$OFFLINE" -eq 1 ] && echo ' --offline')"
if [ "$OFFLINE" -eq 1 ]; then "$BLOOD_BIN" pkg fetch --offline
else "$BLOOD_BIN" pkg fetch
fi

step "package.lock unchanged"
command -v git >/dev/null 2>&1 || die "git is required for the package.lock gate"
git diff --exit-code -- package.lock >/dev/null || die "package.lock changed after blood pkg fetch; commit the lock update first"
echo "    clean"

step "blood check"
"${BLOOD[@]}" --frozen check

step "blood lint"
"${BLOOD[@]}" --frozen lint

if [ "$RUN_TESTS" -eq 1 ]; then
    step "blood test --engine native"
    "${BLOOD[@]}" --frozen test --engine native
else
    echo; echo "==> blood test skipped (pass --test to run it)"
fi

step "release build bloodsweeper.main -> $OUT"
rm -f "$OUT"
"${BLOOD[@]}" --frozen build bloodsweeper.main --release -o "$OUT"
[ -s "$OUT" ] && [ -x "$OUT" ] || die "build did not produce an executable at $OUT"
echo "    $(wc -c < "$OUT") bytes, sha256 $(sha256sum "$OUT" | cut -d' ' -f1)"
echo
echo "build-linux: OK ($OUT)"

#!/usr/bin/env bash
# Builds Bloodsweeper natively on macOS (Apple silicon) with the pinned Blood toolchain.
#
#   tools/build-macos.sh [options]
#
#   --blood PATH      blood binary (default: blood on PATH). Must report Blood $BLOOD_VERSION.
#   -o, --out PATH    output executable (default: bloodsweeper at the repo root).
#                     Relative paths resolve against the repo root.
#   --db DIR          Blood store directory (passed as blood --db). Default: blood's own.
#   --test            also run `blood test --engine native`.
#   --offline         `blood pkg fetch --offline` (use the local package cache only).
#   -h, --help        show this help.
#
# Gates, in order (fail-closed): macOS arm64 host, toolchain pin, Apple clang 17+, package.lock clean
# after `blood pkg fetch`, blood check, blood lint, [blood test --engine native], release build.
#
# The only prerequisite is the Xcode Command Line Tools 16.3 or newer: pkg/ui uses AppKit, Metal,
# CoreText and QuartzCore from the SDK, and nothing from Homebrew.
#
# Runs under the bash 3.2 that macOS ships, so no bash 4 syntax.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=macos-toolchain.env
. "$REPO_ROOT/tools/macos-toolchain.env"
export MACOSX_DEPLOYMENT_TARGET

die() { echo "build-macos: $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }

BLOOD_BIN=""
OUT="bloodsweeper"
DB_DIR=""
RUN_TESTS=0
OFFLINE=0

while [ $# -gt 0 ]; do
    case "$1" in
        --blood|-o|--out|--db) [ $# -ge 2 ] || die "$1 needs a value" ;;
    esac
    case "$1" in
        --blood)    BLOOD_BIN="$2"; shift 2 ;;
        -o|--out)   OUT="$2"; shift 2 ;;
        --db)       DB_DIR="$2"; shift 2 ;;
        --test)     RUN_TESTS=1; shift ;;
        --offline)  OFFLINE=1; shift ;;
        -h|--help)  sed -n '2,20p' "$0"; exit 0 ;;
        *)          die "unknown argument: $1" ;;
    esac
done

# ---- Gate 1: host ----------------------------------------------------------------
[ "$(uname -s)" = "Darwin" ] || die "this script builds macOS executables only"
[ "$(uname -m)" = "arm64" ] || die "Apple silicon required (this host is $(uname -m))"

# ---- Resolve paths ---------------------------------------------------------------
if [ -z "$BLOOD_BIN" ]; then BLOOD_BIN="$(command -v blood || true)"; fi
[ -n "$BLOOD_BIN" ] && [ -x "$BLOOD_BIN" ] || die "blood not found: pass --blood PATH or put blood $BLOOD_VERSION on PATH"
BLOOD_BIN="$(cd "$(dirname "$BLOOD_BIN")" && pwd)/$(basename "$BLOOD_BIN")"

case "$OUT" in /*) ;; *) OUT="$REPO_ROOT/$OUT" ;; esac
mkdir -p "$(dirname "$OUT")"
OUT="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"

# `blood pkg` does not open a store and rejects --db, so only store verbs use BLOOD.
BLOOD=("$BLOOD_BIN")
if [ -n "$DB_DIR" ]; then
    mkdir -p "$DB_DIR"
    BLOOD+=(--db "$(cd "$DB_DIR" && pwd)")
fi

# ---- Gate 2: toolchain pin ---------------------------------------------------------
step "toolchain pin"
BANNER="$("$BLOOD_BIN" --version 2>&1 || true)"
BANNER="${BANNER%%$'\n'*}"
case "$BANNER" in
    "blood $BLOOD_VERSION "*|"blood $BLOOD_VERSION") ;;
    *) die "wrong Blood toolchain: expected $BLOOD_VERSION, got '$BANNER' ($BLOOD_BIN)" ;;
esac
echo "    $BANNER"

# ---- Gate 3: C compiler (pkg/ui needs Command Line Tools 16.3, which is Apple clang 17) ------
step "clang"
CLANG_BIN="${BLOOD_CC:-/usr/bin/clang}"
CLANG_LINE="$("$CLANG_BIN" --version 2>&1 || true)"
CLANG_LINE="${CLANG_LINE%%$'\n'*}"
CLANG_MAJOR="$(printf '%s\n' "$CLANG_LINE" | sed -n 's/.*version \([0-9][0-9]*\).*/\1/p')"
[ -n "$CLANG_MAJOR" ] || die "no working clang ($CLANG_BIN): run xcode-select --install"
[ "$CLANG_MAJOR" -ge 17 ] || die "clang $CLANG_MAJOR is too old: install Xcode Command Line Tools 16.3 or newer"
echo "    $CLANG_LINE (deployment target $MACOSX_DEPLOYMENT_TARGET)"

# ---- Gates 4-8: lock, check, lint, test, build -------------------------------------
cd "$REPO_ROOT"
if [ "$OFFLINE" -eq 1 ]; then
    step "blood pkg fetch --offline"
    "$BLOOD_BIN" pkg fetch --offline
else
    step "blood pkg fetch"
    "$BLOOD_BIN" pkg fetch
fi

step "package.lock unchanged"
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
    step "blood test skipped (pass --test to run it)"
fi

step "release build bloodsweeper.main -> $OUT"
rm -f "$OUT"
"${BLOOD[@]}" --frozen build bloodsweeper.main --release -o "$OUT"
[ -s "$OUT" ] && [ -x "$OUT" ] || die "build did not produce an executable at $OUT"
echo "    $(wc -c < "$OUT" | tr -d ' ') bytes, sha256 $(shasum -a 256 "$OUT" | cut -d' ' -f1)"
echo
echo "build-macos: OK ($OUT)"

#!/usr/bin/env bash
# Local Linux verification in a clean ubuntu:24.04 container (Docker Desktop, Linux containers).
#
#   tools/verify-linux-docker.sh [--out DIR] [--image IMAGE]
#
# Streams the working tree (tracked and untracked files, minus .gitignore'd files; .git included
# for the package.lock gate and the reproducible mtime) into a fresh container. Nothing in the host
# checkout is written except the --out directory. Inside the container, tools/verify-linux-container.sh
# runs build + test + package + reproducibility + independent extraction checks.
#
# --out DIR   host directory for dist/, dist-repeat/, the headless PNG and verify.log
#             (default: a new temp directory, printed at the end)
# --image     container image (default: ubuntu:24.04)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT=""
IMAGE="ubuntu:24.04"
while [ $# -gt 0 ]; do
    case "$1" in
        --out)   OUT="${2:-}"; shift 2 ;;
        --image) IMAGE="${2:-}"; shift 2 ;;
        -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
        *) echo "verify-linux-docker: unknown argument: $1" >&2; exit 2 ;;
    esac
done

die() { echo "verify-linux-docker: $*" >&2; exit 1; }
command -v docker >/dev/null 2>&1 || die "docker not found on PATH"
docker info >/dev/null 2>&1 || die "Docker daemon is not running"
command -v git >/dev/null 2>&1 || die "git not found on PATH"

if [ -z "$OUT" ]; then OUT="$(mktemp -d "${TMPDIR:-/tmp}/bloodsweeper-linux-verify.XXXXXX")"; fi
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
case "$OUT" in "$REPO_ROOT"|"$REPO_ROOT"/*) die "--out must be outside the repository" ;; esac

# Docker Desktop on Windows needs a Windows-style path for bind mounts; keep Git Bash from rewriting
# container paths such as /out.
export MSYS_NO_PATHCONV=1
MOUNT_SRC="$OUT"
if command -v cygpath >/dev/null 2>&1; then MOUNT_SRC="$(cygpath -m "$OUT")"; fi

echo "Verifying Linux x86_64 in $IMAGE; artifacts -> $OUT"
cd "$REPO_ROOT"
set +e
{ git ls-files -co --exclude-standard -z; printf '.git\0'; } \
    | tar --null -T - -cf - \
    | docker run -i --rm -v "$MOUNT_SRC:/out" "$IMAGE" \
        bash -c 'mkdir -p /work && tar -xf - -C /work && bash /work/tools/verify-linux-container.sh' \
        2>&1 | tee "$OUT/verify.log"
status=$?   # pipefail: the first failing stage's status
set -e
echo "Container exit: $status (log: $OUT/verify.log)"
exit "$status"

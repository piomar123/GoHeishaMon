#!/bin/bash
# Build or test the Zig collector in a Linux container. Needs only Docker and git.
#   build.sh release                              the binary for the CZ-TAW1: dist/goheishamon-zig
#   build.sh unit | mips                          unit tests, natively or as MIPS code under QEMU
#                                                 (VERSION=2.3.1-piomar.1 sets the version it reports)
#   build.sh integration | mips-integration [scenario ...]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=$(cd "$here/../.." && pwd)
mode=${1:-release}; [ $# -eq 0 ] || shift
rev=$(git -C "$src" rev-parse --short HEAD)
[ -z "$(git -C "$src" status --porcelain)" ] || rev=$rev-dirty
"$here/fetch-deps.sh"
docker build -q -t goheishamon-zig-build:0.16.0 "$here" >/dev/null
mkdir -p "$src/dist"
exec docker run --rm --init -v "$src:/src:ro" -v "$src/dist:/out" \
  -v goheishamon-zig-cache:/root/.cache/zig -e VERSION="${VERSION:-2.3.1-piomar-$rev}" -e MODE="$mode" -e OWNER="$(id -u):$(id -g)" \
  goheishamon-zig-build:0.16.0 bash -c '
set -euo pipefail
mkdir /work
tar -C /src --exclude=./.git --exclude=./.worktrees --exclude=./dist --exclude=.zig-cache --exclude=zig-out -cf - . | tar -C /work -xf -
cd /work/zig
deps=/work/tools/zig-build/deps
D="-Dmbedtls-src=$deps/mbedtls-3.6.8 -Dcoremqtt-src=$deps/coreMQTT-2.3.1"
M="-Dtarget=mips-linux-musleabi -Dcpu=mips32r2"
export GHM_IT_TMP=/tmp/it
only=(); for s in "$@"; do only+=(--only "$s"); done
case $MODE in
  unit) zig build test $D --summary all ;;
  mips) zig build test -fqemu $M $D --summary all ;;
  integration) zig build -Doptimize=ReleaseSafe $D; python3 tests/integration/run.py "${only[@]}" ;;
  mips-integration) zig build -Doptimize=ReleaseSafe $M $D
    python3 tests/integration/run.py --binary zig-out/bin/goheishamon-zig --runner "$(command -v qemu-mips)" "${only[@]}" ;;
  release) zig build -Doptimize=ReleaseSafe $M $D -Dversion="$VERSION"
    install -m 755 zig-out/bin/goheishamon-zig /out/; chown "$OWNER" /out/goheishamon-zig
    cd /out; file goheishamon-zig; ls -l goheishamon-zig; md5sum goheishamon-zig ;;
  *) echo "unknown mode $MODE" >&2; exit 2 ;;
esac' _ "$@"

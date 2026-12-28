#!/bin/bash
# Download the two C libraries the collector links, at the versions upstream pins.
set -euo pipefail
cd "$(dirname "$0")"; mkdir -p deps; cd deps
sha256() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
get() { # url sha256 dir
  [ -d "$3" ] && return 0
  curl -fsSL -o "$3.tgz" "$1"
  echo "$2  $3.tgz" | sha256 -c -
  tar xzf "$3.tgz"; rm "$3.tgz"
  [ -d "$3" ] || { echo "$3 missing after unpacking" >&2; exit 1; }
}
get https://github.com/Mbed-TLS/mbedtls/archive/refs/tags/v3.6.8.tar.gz c598679966bb634caa89714fb1b67dc355e99514457f989e0770fd79d2939474 mbedtls-3.6.8
get https://github.com/FreeRTOS/coreMQTT/archive/refs/tags/v2.3.1.tar.gz b8e95044e6ef8381610949b7fe546c5ddf4e52989ce9938209d5dd5f3371b5d7 coreMQTT-2.3.1

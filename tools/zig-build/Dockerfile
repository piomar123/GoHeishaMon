# Zig, qemu-user for the MIPS tests and Mosquitto for the integration tests.
FROM debian:trixie
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends ca-certificates curl xz-utils qemu-user mosquitto mosquitto-clients python3 python3-cryptography openssl procps git file >/dev/null
RUN set -e; case "$(uname -m)" in \
      x86_64) arch=x86_64; sum=70e49664a74374b48b51e6f3fdfbf437f6395d42509050588bd49abe52ba3d00 ;; \
      aarch64) arch=aarch64; sum=ea4b09bfb22ec6f6c6ceac57ab63efb6b46e17ab08d21f69f3a48b38e1534f17 ;; \
      *) echo "no Zig checksum for $(uname -m)" >&2; exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/zig.txz "https://ziglang.org/download/0.16.0/zig-$arch-linux-0.16.0.tar.xz"; \
    echo "$sum  /tmp/zig.txz" | sha256sum -c; \
    mkdir /opt/zig; tar xJf /tmp/zig.txz -C /opt/zig --strip-components=1; rm /tmp/zig.txz; \
    ln -s /opt/zig/zig /usr/local/bin/zig

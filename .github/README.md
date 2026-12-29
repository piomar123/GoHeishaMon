# GoHeishaMon for the Panasonic CZ-TAW1, with the Zig collector

Local control and monitoring of a Panasonic Aquarea heat pump over MQTT, on Panasonic's own
CZ-TAW1 / CZ-TAW1B Wi-Fi adapter, without the Aquarea Cloud. The MQTT topics follow
[HeishaMon](https://github.com/heishamon/HeishaMon/blob/main/MQTT-Topics.md), so it works with
Home Assistant and the [HeishaMoNR dashboard](https://github.com/edterbak/HeishaMoNR).

This is a personal fork of [pando85/GoHeishaMon](https://github.com/pando85/GoHeishaMon), the
maintained project. It adds some features to pando85's Zig collector and runs it on the older
[lsochanowski](https://github.com/lsochanowski/GoHeishaMon) firmware, which leaves the original
Panasonic firmware on the other side of the flash. I run it on a J series pump; other pumps are
untested.

## Start here: choose your path

| You have | Do this |
| --- | --- |
| **A CZ-TAW1B with Panasonic's firmware**, and you want releases, a web console and updates | Use [pando85's project](https://github.com/pando85/GoHeishaMon#start-here-choose-your-path), not this fork. |
| **pando85's v2** already | Stay there and update from its console. It only takes updates signed by pando85, so it refuses builds of this fork. |
| **lsochanowski's firmware** with the Go app, and SSH access | [Get the Zig collector](#get-the-zig-collector), then [try it from RAM and install it](#install-it). |
| **Panasonic's firmware**, and you want the same setup as mine | Install [lsochanowski's firmware](#firmware) first, then as above. |
| **GoHeishaMon 1.2.0** from pando85 | [Migrate to pando85's v2](../README.md#migrate-from-120-to-v2-one-time-flash). |
| **No CZ-TAW1**, or a Raspberry Pi or router | A [HeishaMon](https://github.com/heishamon/HeishaMon) board, or the [1.2.0 Go collector](../README.md#alternative-hardware) with a serial adapter. The Zig binary here is only for the CZ-TAW1. |

## What this fork adds

On top of pando85's v2.3.1 collector:

- **More values:** TOP95-TOP143, and decoding fixes that follow HeishaMon.
- **Half degrees in the room temperature** (`Room_Thermostat_Temp`, `Z2_Temp`) when zone 2 uses the
  remote's sensor.
- **`SetCurves`** in HeishaMon's JSON format, and a `Curves` topic with the current
  [heat and cool curves](../docs/configuration.md#heat-and-cool-curves).
- **MQTT fixes:** an oversized message no longer ends the session, every value is sent again after a
  reconnect, and a full refresh comes from a single packet.
- **Optional:** [raw packets over MQTT](../docs/configuration.md#raw-heat-pump-replies), a
  [heartbeat file](../docs/configuration.md#heartbeat-file) for scripts and LEDs, and `OSCommand`.

Every difference from the Go app is listed in [compat-exceptions.md](../docs/compat-exceptions.md)
(this fork's are CE-035 to CE-042). On my adapter it uses about 0.7 MB of RAM, the Go app 12 MB.

## Get the Zig collector

**Download** `goheishamon-zig` from the [latest release](https://github.com/piomar123/GoHeishaMon/releases/latest).
Each release is the exact file that ran on my adapter for a day; `SHA256SUMS` is next to it.

**Or build it.** You need git and Docker (Linux or macOS, x86-64 or ARM):

```bash
git clone https://github.com/piomar123/GoHeishaMon.git
cd GoHeishaMon
tools/zig-build/build.sh release
```

The result is `dist/goheishamon-zig`, a static MIPS binary of about 1.5 MB. It doesn't need UPX. Run
the tests with `tools/zig-build/build.sh unit` (also `mips`, `integration` and `mips-integration`).

## Install it

For lsochanowski's firmware with the app in the overlay (`/usr/bin/GoHeishaMon_MIPSUPX`) and the
[procd service](https://github.com/piomar123/GoHeishaMon/tree/feat/lsochanowski/procd-service). With
another setup the paths and the way to stop the app differ.

**At your own risk.** Keep a copy of the working binary and of `/etc/config/goheishamon.toml` off the
device first.

1. **Check the config.** The Zig collector reads the same `/etc/config/goheishamon.toml`. Compare it
   with [goheishamon.toml.sample](../goheishamon.toml.sample), above all:
   - `Readonly=false`, if you want to control the pump and not only read it;
   - `EnableCommand=false`, unless you need `OSCommand`: it lets anyone who can publish to your
     broker run commands as root. Make sure SSH works without it first;
   - `MqttUseTLS=false`: MQTT over TLS doesn't work on this firmware. The log then has a harmless
     `entropy gate closed` error at every start;
   - `HAAutoDiscover=false`, if you define the Home Assistant entities yourself.
2. **Try it from RAM.** Copy the binary to the adapter and start it in place of the installed app. A
   reboot brings the old app back.

   ```bash
   scp -O goheishamon-zig root@<adapter>:/tmp/GoHeishaMon_MIPSUPX.test
   # on the adapter:
   /etc/init.d/goheishamon stop
   chmod +x /tmp/GoHeishaMon_MIPSUPX.test
   /usr/bin/goheishamon-run.sh /tmp/GoHeishaMon_MIPSUPX.test </dev/null >/dev/null 2>&1 &
   logread | grep goheisha
   ```

   The adapter's SSH server is old: see [SSH connection](../docs/configuration.md#ssh-connection) for
   the options your client needs. Let it run for a day and check that your values and commands work.
3. **Install it** as `/usr/bin/GoHeishaMon_MIPSUPX` (the name the service expects). The overlay is only
   about 2 MB, so never copy over the old file. Follow
   [Updating GoHeishaMon in the overlay](https://github.com/piomar123/GoHeishaMon/tree/feat/lsochanowski/procd-service#updating-goheishamon-in-the-overlay).

To go back, install the saved binary in the same way.

## Firmware

The firmware sources are on
[feat/lsochanowski/procd-service](https://github.com/piomar123/GoHeishaMon/tree/feat/lsochanowski/procd-service):
lsochanowski's firmware with the app in the overlay, so that it can be replaced without flashing, plus
a service that restarts it, LED status and a Wi-Fi watchdog. Its README has the USB installation, SSH
access, buttons and LEDs. There is no ready-made image: `make compile-plain-squashfs` builds it
without the app (needs `squashfs-tools`), and the kernel is in `OS/Kernel`. I flashed my adapter with an earlier version
([wip/lsochanowski](https://github.com/piomar123/GoHeishaMon/tree/wip/lsochanowski)) and added the
service files over SSH, so an image built from this branch is untested.

## Branches

| Branch | What |
| --- | --- |
| `patched` | **Default.** pando85's main, this fork's changes and this page |
| [feat/zig/aquarea](https://github.com/piomar123/GoHeishaMon/tree/feat/zig/aquarea) | The Zig collector on pando85's v2.3.0, before it was merged into `patched` |
| [feat/lsochanowski/procd-service](https://github.com/piomar123/GoHeishaMon/tree/feat/lsochanowski/procd-service) | Firmware, service scripts, LEDs |
| [deploy/aquarea](https://github.com/piomar123/GoHeishaMon/tree/deploy/aquarea) | The Go app I ran before, kept for going back |
| `feat/pando/*`, `fix/pando/*` | Single changes to the Go app, most of them [merged by pando85](https://github.com/pando85/GoHeishaMon/pulls?q=is%3Apr+author%3Apiomar123) |
| `main` | Old code from [rondoval](https://github.com/rondoval/GoHeishaMon), which GitHub shows as the parent of this repository. Not used |

## More

- [My setup and its history](../docs/fork/setup.md)
- [Configuration](../docs/configuration.md)
- [pando85's README](../README.md): v2 firmware, web console, buttons, wiring of the CN-CNT socket.
  Most of it doesn't apply to lsochanowski's firmware.

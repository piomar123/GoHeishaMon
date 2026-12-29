# My setup

Panasonic CZ-TAW1 adapter on a J series all-in-one heat pump with two zones, used with Home Assistant
and the [HeishaMoNR dashboard](https://github.com/edterbak/HeishaMoNR).

## What runs now (December 2026)

- **Firmware:** [wip/lsochanowski](https://github.com/piomar123/GoHeishaMon/tree/wip/lsochanowski)
  (8c1efcf). The app is in the overlay (`/usr/bin/GoHeishaMon_MIPSUPX`) instead of ROM, so it can be
  replaced without flashing. The original Panasonic firmware is on the other flash side.
- **Service scripts, in the overlay:**
  [feat/lsochanowski/procd-service](https://github.com/piomar123/GoHeishaMon/tree/feat/lsochanowski/procd-service)
  (8781b28).
  - `/etc/init.d/goheishamon` starts the app again 30 s after it exits. After a crash the syslog is
    saved in `/tmp/goheishamon-crashes/`.
  - `check_buttons.sh`: the bottom LED blinks while packets arrive from the heat pump, and the middle
    LED is white while the app runs.
  - `wifi-watchdog.sh` pings the gateway every minute. It restarts Wi-Fi after 5 and 20 failed minutes
    and reboots after 60. It also keeps a longer syslog in `/tmp/log/keep.log`.
- **App:** the Zig collector from
  [feat/zig/aquarea](https://github.com/piomar123/GoHeishaMon/tree/feat/zig/aquarea) at 33bc1b8, based
  on pando85's v2.3.0. The next one,
  [v2.3.1-piomar.1](https://github.com/piomar123/GoHeishaMon/releases/tag/v2.3.1-piomar.1), has run from
  RAM for a day and isn't in the overlay yet.

Each new build runs from RAM for a day before it goes into the overlay.

## Earlier apps

| When | App |
| --- | --- |
| since December 2026 | Zig collector |
| October to December 2026 | Go, [deploy/aquarea](https://github.com/piomar123/GoHeishaMon/tree/deploy/aquarea) and before it [fix/pando/races-and-deps](https://github.com/piomar123/GoHeishaMon/tree/fix/pando/races-and-deps) |
| before that | Go, pando85's version before 1.2.0 |

## Findings

- **Go crashes on this kernel** (3.14, MIPS 24Kc): Go's async preemption corrupts the heap now and
  then ([golang/go#58212](https://github.com/golang/go/issues/58212)). `GODEBUG=asyncpreemptoff=1`
  stopped it. The Zig collector isn't affected.
- **Lost USB serial adapter:** the Go app didn't notice it and stayed without data until a restart.
  Fixed in [pando85 #9](https://github.com/pando85/GoHeishaMon/pull/9).
- **SSH and LuCI don't start after the first boot** of lsochanowski's firmware: Panasonic's
  `fwupdate uci-load` wipes `/etc/config`, which hides the image's `dropbear` and `uhttpd` configs.
  LuCI works again after `cp /rom/etc/config/uhttpd /etc/config/`.
- **No newer kernel with this flash layout:** a kernel slot has 1472 KB, and a 6.6 kernel needs about
  2.6 MB. [rondoval's OpenWrt port](https://github.com/rondoval/openwrt) (branches
  `panasonic-cz-taw1-*`) has a current system, but it removes the original firmware and needs a serial
  console and TFTP to install. It can also be booted from RAM to try it.

## Related projects

- [pando85/GoHeishaMon](https://github.com/pando85/GoHeishaMon): the maintained project, and the base
  of the app here.
- [lsochanowski/GoHeishaMon](https://github.com/lsochanowski/GoHeishaMon): the original. No longer
  updated, but its firmware keeps Panasonic's on the other side.
- [rondoval/GoHeishaMon](https://github.com/rondoval/GoHeishaMon): a rewritten app with `XxxState/set`
  topics instead of `SetXxx`, so it doesn't work with the HeishaMoNR dashboard without changes.

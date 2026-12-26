#!/bin/ash
# Wi-Fi watchdog + long syslog for the CZ-TAW1 (started from rc.local, runs forever).
#
# 1. Log keeper: the logd ring (64 KB) holds only ~3 min, because GoHeishaMon logs every
#    received value at INFO. A copy of syslog WITHOUT those lines goes to $KEEP (RAM),
#    rotated to $KEEP.1 at $KEEP_MAX bytes, so Wi-Fi/netifd/app events survive for days.
# 2. Watchdog: pings the gateway through wlan0 every $INTERVAL s (works with an Ethernet
#    cable plugged in too). While it fails it escalates:
#      $RESTART1 and $RESTART2 failed minutes: `wifi down; wifi up` (fresh wpa_supplicant);
#      $REBOOT_AFTER failed minutes: reboot, only if uptime > $MIN_UPTIME_REBOOT, after
#      saving the evidence to $SAVED (flash, overwritten each time, a few KB).
#    2026-12-07: the AP rejected the 4-way handshake for 70 min (reason 15) while the
#    radio worked; see BREADCRUMBS.

KEEP=/tmp/log/keep.log
KEEP_MAX=196608
INTERVAL=60
RESTART1=5
RESTART2=20
REBOOT_AFTER=60
MIN_UPTIME_REBOOT=21600
SAVED=/root/wifi-watchdog-lastreboot.log
# minutes the gateway has not answered via wlan0, rewritten every check; check_buttons.sh
# turns the middle LED red while it is > 0 (and ignores it when older than 3 min)
STATE=/tmp/wifi-watchdog.fail
# noisy GoHeishaMon lines left out of $KEEP (Go build "INFO: ", Zig build "INFO  ")
NOISE='goheisha: INFO:? +(received X?TOP|It publishes|Published to|[0-9]+ telemetry values changed)'

mkdir -p /tmp/log

log() {
	logger -t wifi-watchdog "$*"
}

wlan_state() {
	iw dev wlan0 link 2>&1 | grep -E 'Connected|Not connected|signal|bitrate' | tr '\n\t' '  '
	iw dev wlan0 station dump 2>/dev/null | grep -E 'tx packets|tx retries|tx failed|rx packets' | tr '\n\t' '  '
}

gateway() {
	gw=$(ip route 2>/dev/null | awk '/^default .* dev wlan0/ {print $3; exit}')
	echo "${gw:-192.168.1.1}"
}

wifi_ok() {
	ping -I wlan0 -c 3 -W 2 "$(gateway)" > /dev/null 2>&1
}

wifi_restart() {
	log "restart Wi-Fi (failing for $1 min): $(wlan_state)"
	dmesg | grep wlan0 | tail -8 | while read -r l; do log "dmesg: $l"; done
	wifi down
	sleep 3
	wifi up
}

save_and_reboot() {
	log "reboot (Wi-Fi failing for $1 min): $(wlan_state)"
	sleep 2
	{
		echo "wifi-watchdog reboot at $(date), uptime $(cut -d' ' -f1 /proc/uptime) s"
		echo "== dmesg wlan0"
		dmesg | grep -E 'wlan0|ath' | tail -60
		echo "== $KEEP (tail)"
		tail -c 12288 "$KEEP" 2>/dev/null
	} > "$SAVED.tmp" && mv "$SAVED.tmp" "$SAVED"
	sync
	reboot
}

# log keeper, restarted if logread exits; awk reopens the file per line so rotation works
(
	while true; do
		logread -f | awk -v f="$KEEP" -v noise="$NOISE" '$0 !~ noise { print >> f; close(f) }'
		sleep 5
	done
) < /dev/null > /dev/null 2>&1 &

log "started (pid $$), log keeper -> $KEEP"
[ -f "$SAVED" ] && log "previous watchdog reboot evidence in $SAVED"

fail=0
tick=0
echo 0 > "$STATE"
while true; do
	sleep "$INTERVAL"
	tick=$((tick + 1))

	size=$(wc -c < "$KEEP" 2>/dev/null)
	[ "${size:-0}" -gt "$KEEP_MAX" ] && mv "$KEEP" "$KEEP.1"

	if wifi_ok; then
		[ "$fail" -gt 0 ] && log "Wi-Fi back after $fail min: $(wlan_state)"
		fail=0
		echo 0 > "$STATE"
		# hourly link quality line, for trends
		[ $((tick % 60)) -eq 0 ] && log "ok: $(wlan_state)"
		continue
	fi

	fail=$((fail + 1))
	echo "$fail" > "$STATE"
	[ "$fail" -eq 1 ] && log "gateway $(gateway) not answering via wlan0: $(wlan_state)"
	if [ "$fail" -eq "$RESTART1" ] || [ "$fail" -eq "$RESTART2" ]; then
		wifi_restart "$fail"
	elif [ "$fail" -ge "$REBOOT_AFTER" ]; then
		up=$(cut -d. -f1 /proc/uptime)
		if [ "$up" -gt "$MIN_UPTIME_REBOOT" ]; then
			save_and_reboot "$fail"
		elif [ $((fail % 60)) -eq 0 ]; then
			log "still failing after $fail min; no reboot, uptime $up s < $MIN_UPTIME_REBOOT s"
		fi
	fi
done

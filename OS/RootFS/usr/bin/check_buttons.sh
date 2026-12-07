#!/bin/ash

GOHEISHAMON_BIN=/usr/bin/GoHeishaMon_MIPSUPX
GOHEISHAMON_COMM=$(basename "$GOHEISHAMON_BIN" | cut -c1-15)
# GoHeishaMon sets its mtime on every valid packet from the heat pump
HEARTBEAT=/tmp/goheishamon.packet
# written every minute by wifi-watchdog.sh: minutes without a gateway reply via wlan0
WIFI_STATE=/tmp/wifi-watchdog.fail

logger -t check_buttons.sh "Init GPIOs"

# LED
echo 2 > /sys/class/gpio/export  # middle blue
echo 3 > /sys/class/gpio/export  # bottom green
echo 13 > /sys/class/gpio/export  # middle green
echo 15 > /sys/class/gpio/export  # middle red

# link
echo 10 > /sys/class/gpio/export

# buttons
echo 0 > /sys/class/gpio/export
echo 1 > /sys/class/gpio/export
echo 16 > /sys/class/gpio/export

# initial purple LED
echo high > /sys/class/gpio/gpio2/direction
echo low > /sys/class/gpio/gpio13/direction
echo high > /sys/class/gpio/gpio15/direction

sleep 1

# middle LED: gpio2 blue, gpio13 green, gpio15 red (high = on)
mid_led() {
    echo $1 > /sys/class/gpio/gpio2/direction
    echo $2 > /sys/class/gpio/gpio13/direction
    echo $3 > /sys/class/gpio/gpio15/direction
}

bottom_led=0
mid_red=0
while true; do
    # press == `hi`
    ButtonReset=`awk '/gpio-0 /{print $5}' /sys/kernel/debug/gpio`
    # press == `hi`
    ButtonWPS=`awk '/gpio-1 /{print $5}' /sys/kernel/debug/gpio`
    # press == `lo`
    ButtonCheck=`awk '/gpio-16 /{print $5}' /sys/kernel/debug/gpio`

    # Wi-Fi down: wifi-watchdog.sh counts minutes without a gateway reply via wlan0 in
    # $WIFI_STATE; ignored when stale (watchdog not running)
    wifi_fail=0
    wifi_time=$(date -r "$WIFI_STATE" +%s 2>/dev/null)
    if [ -n "$wifi_time" ] && [ $(( $(date +%s) - wifi_time )) -le 180 ]; then
        wifi_fail=$(cat "$WIFI_STATE" 2>/dev/null)
    fi

    # GoHeishaMon running: matched by the start of the process name, so a test binary
    # from /tmp also counts, even renamed (e.g. GoHeishaMon_MIPSUPX.8589412); comm
    # holds the first 15 characters. `ps | grep` raced with grep matching itself and
    # made the LED blink.
    running=0
    grep -qs "^$GOHEISHAMON_COMM" /proc/[0-9]*/comm && running=1

    # Middle LED: white = GoHeishaMon runs, off = it doesn't. While the Wi-Fi is down it
    # alternates with red every loop (1 s): red/white or red/off.
    if [ "${wifi_fail:-0}" -gt 0 ] 2>/dev/null; then
        mid_red=$((1 - mid_red))
    else
        mid_red=0
    fi
    if [ "$mid_red" = 1 ]; then
        mid_led low low high      # red
    elif [ "$running" = 1 ]; then
        mid_led high high high    # white
    else
        mid_led low low low       # off
    fi

    if [ "$ButtonReset" = 'hi' ] && [ "$ButtonWPS" = 'lo' ] && [ "$ButtonCheck" = 'hi' ] ; then
        # yellow LED
        echo low > /sys/class/gpio/gpio2/direction
        echo high > /sys/class/gpio/gpio13/direction
        echo high > /sys/class/gpio/gpio15/direction
        logger -t check_buttons.sh "Restart GoHeishaMon"
        /etc/init.d/goheishamon restart
    fi

    # fw side switch
    if [ "$ButtonReset" = 'hi' ] && [ "$ButtonWPS" = 'hi' ] && [ "$ButtonCheck" = 'lo' ] ; then
        # red LED
        echo low > /sys/class/gpio/gpio2/direction
        echo low > /sys/class/gpio/gpio13/direction
        echo high > /sys/class/gpio/gpio15/direction
        fwupdate sw > /dev/null 2>&1
        sync
        reboot
    fi

    # Bottom LED blinks (1 s on, 1 s off: one loop each) while heat-pump packets
    # arrive and is off when none came for more than 3 s. It used to mirror
    # gpio10, which follows the ttyS0 console, not the heat-pump link (ttyUSB0).
    heartbeat=$(date -r "$HEARTBEAT" +%s 2>/dev/null)
    if [ -n "$heartbeat" ] && [ $(( $(date +%s) - heartbeat )) -le 3 ]; then
        bottom_led=$((1 - bottom_led))
    else
        bottom_led=0
    fi
    if [ "$bottom_led" = 1 ]; then
        echo high > /sys/class/gpio/gpio3/direction
    else
        echo low > /sys/class/gpio/gpio3/direction
    fi

    sleep 1
done

exit 0

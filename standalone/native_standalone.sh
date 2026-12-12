#!/bin/sh
# Native Kindle-only calendar and mail dashboard.
ROOT=/mnt/us/kindle-calendar/standalone
TOUCH=/mnt/us/kindle-calendar/native/native_touch_v2
FB=/mnt/us/libkh/bin/fbink
LOG=/mnt/us/kindle-calendar/standalone.log
FIFO=/tmp/enzo-standalone-taps
UI_STOPPED=0
GALLERY_ACTIVE=0

say() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG"; }
restore() {
    trap - EXIT INT TERM
    [ -n "$TOUCH_PID" ] && kill "$TOUCH_PID" 2>/dev/null
    [ -n "$POWER_PID" ] && kill "$POWER_PID" 2>/dev/null
    rm -f "$FIFO"
    if [ "$GALLERY_ACTIVE" = 1 ]; then
        lipc-set-prop com.lab126.blanket load screensaver 2>/dev/null
    fi
    if [ "$UI_STOPPED" = 1 ]; then
        killall -CONT awesome 2>/dev/null
        lipc-set-prop com.lab126.pillow disableEnablePillow enable 2>/dev/null
        lipc-set-prop com.lab126.appmgrd start app://com.lab126.booklet.home 2>/dev/null
        say 'Kindle interface restored'
    fi
}
trap restore EXIT INT TERM

if [ ! -f "$ROOT/private/config.lua" ] || [ ! -x "$TOUCH" ] ||
    [ ! -x "$FB" ] || [ ! -x "$ROOT/render_frame_arm" ]; then
    say 'Standalone files missing'
    exit 1
fi
if ! "$TOUCH" --probe >/dev/null 2>&1; then
    say 'Touch device unavailable'
    exit 1
fi
rm -f "$FIFO"
mkfifo "$FIFO" || exit 1

MAIN_PID=$$
(
    while kill -0 "$MAIN_PID" 2>/dev/null; do sleep 5; done
    killall -CONT awesome 2>/dev/null
    lipc-set-prop com.lab126.pillow disableEnablePillow enable 2>/dev/null
    lipc-set-prop com.lab126.blanket load screensaver 2>/dev/null
) >/dev/null 2>&1 &

lipc-set-prop com.lab126.pillow disableEnablePillow disable 2>/dev/null
killall -STOP awesome 2>/dev/null
UI_STOPPED=1
say 'Kindle-only calendar starting'
if [ -f "$ROOT/gallery.lua" ] && [ -f "$ROOT/gallery/gallery-01.pgm" ] &&
    command -v lipc-wait-event >/dev/null 2>&1; then
    if lipc-set-prop com.lab126.blanket unload screensaver >/dev/null 2>&1; then
        GALLERY_ACTIVE=1
        say 'Gallery sleep events enabled'
        lipc-wait-event -m com.lab126.powerd goingToScreenSaver,outOfScreenSaver > "$FIFO" &
        POWER_PID=$!
    else
        say 'Gallery unavailable: blanket module'
    fi
fi
MAIL_PRIVATE=/var/local/enzo-calendar
mkdir -p "$MAIL_PRIVATE"
if [ -f "$ROOT/private/mail-auth.conf" ]; then
    if cp "$ROOT/private/mail-auth.conf" "$MAIL_PRIVATE/mail-auth.conf"; then
        chmod 600 "$MAIL_PRIVATE/mail-auth.conf"
        rm -f "$ROOT/private/mail-auth.conf"
        say 'Mail account configured on device'
    fi
fi
if [ -f "$ROOT/private/mail-probe.flag" ]; then
    curl --version | head -n 2 >> "$LOG" 2>&1
    openssl version >> "$LOG" 2>&1
    rm -f "$ROOT/private/mail-probe.flag"
fi
"$TOUCH" > "$FIFO" &
TOUCH_PID=$!
lua "$ROOT/app.lua" < "$FIFO" >> "$LOG" 2>&1
RESULT=$?
say "Kindle-only calendar exited: $RESULT"
exit "$RESULT"

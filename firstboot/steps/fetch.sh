#!/bin/sh
# SPDX-License-Identifier: MIT
# OCFS first boot, the fetch: a printer whose user data has no OpenCreator gets
# OpenCreator's file tree and its Kalico from their own repositories, at the commits this
# OCFS version was built and tested with (the seed's `pins`, from sources.lock). The
# package carries neither (docs/plan.md Q55). Started in the background by S98ocfsnetwork
# while /usr/data/ocfs/stack-fetch.pending exists (firstboot.sh leaves that note).
#
# OpenCreator is what joins a printer to its network; without it this step does it:
#
#   wired   every USB Ethernet adapter is asked for an address (DHCP)
#   Wi-Fi   the networks the printer has saved (/usr/prog/wifi/wpa_supplicant.conf, where
#           OpenCreator keeps them), or the one named by the file ocfs-wifi.txt on a USB
#           stick (docs/first-network.md): its two lines, ssid= and password=, are written
#           into that same file, readable by root only. The password is never written to
#           the console, a log or a command line.
#   clock   the printer has no clock of its own: set from the network, for HTTPS
#
# Then both repositories are fetched, one commit each, by the commit's own id: git
# checks what it gets against that id, and this step checks the result again. Anything
# else is refused. When both are there, the printer restarts and the next boot installs
# from them (firstboot/steps/install.sh).
#
# The screen says what the printer is waiting for (firstboot/pictures).
# Log: /usr/data/ocfs/fetch.log.   OCFS_FETCH_TEST=1: no restart at the end (tests).
set -u

SHARE=${OCFS_SHARE:-/usr/share/ocfs}
SEED=$SHARE/seed
PINS=$SEED/stack/pins
PICS=$SHARE/firstboot/pictures
DATA=${OCFS_DATA:-/usr/data}
FETCH=$DATA/ocfs/fetch
PENDING=$DATA/ocfs/stack-fetch.pending
LOG=$DATA/ocfs/fetch.log
LOCK=/tmp/ocfs-fetch.lock
WIFI_DIR=${OCFS_WIFI_DIR:-/usr/prog/wifi}
WPA_CONF=$WIFI_DIR/wpa_supplicant.conf
WIFI_FILE=ocfs-wifi.txt
STICK=/tmp/ocfs-stick
CONSOLE=${OCFS_CONSOLE:-/dev/console}

say() {
    echo "$(date '+%F %T') $*" >> "$LOG"
    echo "ocfs fetch: $*" > "$CONSOLE" 2>/dev/null
    return 0
}
shown=
show() {  # PICTURE: once per change
    [ "$shown" = "$1" ] && return 0
    shown=$1
    command -v cmd_jpeg_display >/dev/null 2>&1 && [ -f "$PICS/$1.jpeg" ] &&
        cmd_jpeg_display "$PICS/$1.jpeg" >/dev/null 2>&1
    return 0
}

# ---- the Wi-Fi file ---------------------------------------------------------------------
# wifi_from_file FILE: the network named in FILE written into $WPA_CONF. Says what it did
# without the name or the password. 0 when the configuration was written.
wifi_from_file() {
    # (the values stay in shell variables and go to the file by the shell's own printf: no
    # other program is given the password)
    ssid=$(tr -d '\r' < "$1" | sed -n 's/^[[:space:]]*ssid[[:space:]]*=[[:space:]]*//p' | head -n 1)
    pass=$(tr -d '\r' < "$1" | sed -n 's/^[[:space:]]*password[[:space:]]*=//p' | head -n 1)
    if [ -z "$ssid" ]; then
        say "Wi-Fi: $WIFI_FILE has no line 'ssid=...': not used"; unset pass; return 1
    fi
    case $ssid in *\"*|*\\*) say "Wi-Fi: the network's name in $WIFI_FILE holds a quote or a backslash: not used"; unset pass; return 1 ;; esac
    old=$(umask); umask 077
    mkdir -p "$WIFI_DIR"
    new=$WPA_CONF.ocfs-new
    rm -f "$new"
    if [ -f "$WPA_CONF" ] && [ ! -f "$WIFI_DIR/.ocfs-made" ]; then
        # the printer's own saved networks stay; this one is added
        cat "$WPA_CONF" > "$new"
    else
        printf 'ctrl_interface=/var/run/wpa_supplicant\nupdate_config=1\n' > "$new"
        : > "$WIFI_DIR/.ocfs-made"
    fi
    if [ -n "$pass" ]; then
        # (written as the passphrase itself, as the screen's Wi-Fi page saves one;
        # wpa_passphrase would make a key of it, but takes the passphrase only from a
        # terminal or from its command line, where other programs could read it)
        n=${#pass}
        if [ "$n" -lt 8 ] || [ "$n" -gt 63 ]; then
            rm -f "$new"; umask "$old"; unset pass
            say "Wi-Fi: the password in $WIFI_FILE is not usable (8 to 63 characters): not used"
            return 1
        fi
        printf 'network={\n\tssid="%s"\n\tpsk="%s"\n}\n' "$ssid" "$pass" >> "$new"
    else
        printf 'network={\n\tssid="%s"\n\tkey_mgmt=NONE\n}\n' "$ssid" >> "$new"
    fi
    unset pass
    chmod 600 "$new" && mv "$new" "$WPA_CONF"
    rc=$?
    umask "$old"; sync
    [ "$rc" = 0 ] || { say "Wi-Fi: cannot write the Wi-Fi configuration"; return 1; }
    say "Wi-Fi: the network named in $WIFI_FILE is saved (the password is not shown). Wipe the stick or delete the file: it holds your password"
    return 0
}

# look on every USB stick partition for the file; a stick is read once per plugging
seen_sticks=
stick_check() {
    now_sticks=
    for dev in /dev/sd[a-z] /dev/sd[a-z][0-9]*; do
        [ -b "$dev" ] || continue
        now_sticks="$now_sticks $dev"
        case " $seen_sticks " in *" $dev "*) continue ;; esac
        mkdir -p "$STICK"
        if mount -o ro "$dev" "$STICK" 2>/dev/null; then
            if [ -f "$STICK/$WIFI_FILE" ]; then
                say "Wi-Fi: a USB stick with $WIFI_FILE"
                if wifi_from_file "$STICK/$WIFI_FILE"; then
                    killall wpa_supplicant 2>/dev/null   # started again below with the new file
                fi
            fi
            umount "$STICK" 2>/dev/null
        fi
    done
    seen_sticks=$now_sticks
}

# ---- the network ------------------------------------------------------------------------
wired_up() {
    for path in /sys/class/net/eth* /sys/class/net/enx* /sys/class/net/usb*; do
        [ -e "$path" ] || continue
        i=${path##*/}
        ip link set "$i" up 2>/dev/null
        pid=/tmp/ocfs-udhcpc-$i.pid
        if [ ! -f "$pid" ] || ! kill -0 "$(cat "$pid")" 2>/dev/null; then
            udhcpc -i "$i" -b -p "$pid" >/dev/null 2>&1
        fi
    done
}
wifi_up() {
    grep -q '^8821cu ' /proc/modules 2>/dev/null ||
        insmod "$SEED/usershare/modules/8821cu.ko" power_on=PB07 2>/dev/null
    [ -e /sys/class/net/wlan0 ] || return 0
    grep -q 'network=' "$WPA_CONF" 2>/dev/null || return 0
    pidof wpa_supplicant >/dev/null 2>&1 ||
        wpa_supplicant -Dnl80211 -iwlan0 -c"$WPA_CONF" -B >/dev/null 2>&1
    pid=/tmp/ocfs-udhcpc-wlan0.pid
    if [ ! -f "$pid" ] || ! kill -0 "$(cat "$pid")" 2>/dev/null; then
        udhcpc -i wlan0 -b -p "$pid" >/dev/null 2>&1
    fi
}

# The clock: never before this OCFS version was built; then a time server, else the Date
# line of a web server's answer (plain HTTP: HTTPS needs the clock first).
clock_set() {
    floor=$(stat -c %Y /etc/ocfs-version 2>/dev/null || echo 0)
    [ "$(date +%s)" -ge "$floor" ] || date -s "@$floor" >/dev/null 2>&1
    [ -f /tmp/ocfs-clock-set ] && return 0
    if timeout 12 ntpd -n -q -p pool.ntp.org >/dev/null 2>&1; then
        : > /tmp/ocfs-clock-set; return 0
    fi
    for u in http://github.com/ http://www.google.com/ http://www.cloudflare.com/; do
        d=$(curl -sI -m 8 "$u" 2>/dev/null | tr -d '\r' | sed -n 's/^[Dd]ate: *[A-Za-z]*, *\(.*\) GMT$/\1/p' | head -n 1)
        [ -n "$d" ] || continue
        if date -u -D '%d %b %Y %H:%M:%S' -s "$d" >/dev/null 2>&1; then
            : > /tmp/ocfs-clock-set; return 0
        fi
    done
    return 1
}

online() {
    ip route 2>/dev/null | grep -q '^default' || return 1
    clock_set
    curl -fsSI -m 15 -o /dev/null https://github.com/ 2>/dev/null
}

# ---- the fetch --------------------------------------------------------------------------
# fetch_pin NAME URL COMMIT BRANCH: $FETCH/NAME.git holding exactly that commit
have_pin() { [ "$(git --git-dir="$FETCH/$1.git" rev-parse -q --verify HEAD 2>/dev/null)" = "$3" ]; }
fetch_pin() {
    have_pin "$@" && return 0
    d=$FETCH/$1.git
    rm -rf "$d"
    git init -q --bare "$d" >> "$LOG" 2>&1 || return 1
    git --git-dir="$d" fetch -q --depth 1 "$2" "$3:refs/heads/$4" >> "$LOG" 2>&1 || { rm -rf "$d"; return 1; }
    git --git-dir="$d" symbolic-ref HEAD "refs/heads/$4" || return 1
    if ! have_pin "$@"; then
        got=$(git --git-dir="$d" rev-parse -q --verify HEAD 2>/dev/null)
        say "REFUSED: $1: asked for commit $3, got '${got:-nothing}': removed"
        rm -rf "$d"
        return 1
    fi
    # every object of the commit is there and is what its id says
    if ! git --git-dir="$d" fsck --no-dangling >> "$LOG" 2>&1; then
        say "REFUSED: $1: the fetched commit does not check out (git fsck): removed"
        rm -rf "$d"
        return 1
    fi
    return 0
}

[ -f "$PENDING" ] || exit 0
[ -s "$PINS" ] || { say "FAILED: this root file system names no commits to fetch ($PINS)"; exit 1; }
mkdir "$LOCK" 2>/dev/null || exit 0     # one at a time
trap 'rmdir "$LOCK" 2>/dev/null' EXIT
mkdir -p "$FETCH"
export HOME=$DATA/ocfs GIT_TERMINAL_PROMPT=0
unset LD_LIBRARY_PATH

said=
tries=0
while :; do
    wired_up
    stick_check
    wifi_up
    if ! online; then
        show wait-network
        [ -n "$said" ] || { say "waiting for a network: plug in a USB Ethernet adapter, or a USB stick with the file $WIFI_FILE (the screen says so too)"; said=1; }
        sleep 5
        continue
    fi
    [ -z "$said" ] || say "the network is up"
    said=
    show fetching
    ok=1
    while read -r name url commit branch; do
        case $name in ''|'#'*) continue ;; esac
        say "fetching $name at $(echo "$commit" | cut -c1-8) from $url"
        fetch_pin "$name" "$url" "$commit" "$branch" </dev/null || { say "FAILED: $name could not be fetched (see $LOG)"; ok=; }
    done < "$PINS"
    [ -n "$ok" ] && break
    tries=$((tries + 1))
    show fetch-failed
    say "not finished (try $tries): tried again in two minutes"
    sleep 120
done

cp "$PINS" "$FETCH/complete" && rm -f "$PENDING"
sync
say "done: OpenCreator's files and Kalico are on the printer at the pinned commits; the printer restarts and installs them"
[ -n "${OCFS_FETCH_TEST:-}" ] || reboot
exit 0

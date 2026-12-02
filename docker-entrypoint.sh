#!/bin/sh
set -eu

# Compatible alias for anyone migrating from the previous RADIO_URL image.
STREAM_URL="${STREAM_URL:-${RADIO_URL:-}}"
: "${STREAM_URL:?Set the STREAM_URL environment variable to an http(s) radio stream URL}"

case "$STREAM_URL" in
    http://*|https://*) ;;
    *) echo "ERROR: STREAM_URL must start with http:// or https://" >&2; exit 1 ;;
esac

STATION_NAME="${STATION_NAME:-Internet Radio}"
STREAM_BITRATE_KBPS="${STREAM_BITRATE_KBPS:-128}"
MAX_LISTENERS="${MAX_LISTENERS:-80}"
RETRY_SECONDS="${RETRY_SECONDS:-20}"
IDLE_SECONDS="${IDLE_SECONDS:-60}"

validate_integer() {
    label="$1"
    value="$2"
    minimum="$3"
    maximum="$4"
    case "$value" in
        ''|*[!0-9]*) echo "ERROR: $label must be an integer" >&2; exit 1 ;;
    esac
    if [ "$value" -lt "$minimum" ] || [ "$value" -gt "$maximum" ]; then
        echo "ERROR: $label must be between $minimum and $maximum" >&2
        exit 1
    fi
}

validate_integer STREAM_BITRATE_KBPS "$STREAM_BITRATE_KBPS" 64 320
validate_integer MAX_LISTENERS "$MAX_LISTENERS" 1 1000
validate_integer RETRY_SECONDS "$RETRY_SECONDS" 5 600
validate_integer IDLE_SECONDS "$IDLE_SECONDS" 10 3600

[ -r /proc/net/tcp ] || { echo "ERROR: /proc/net/tcp is required to detect listeners" >&2; exit 1; }
. /usr/local/lib/radio-sockets.sh

# Per-instance state is optional, but persistent if /config is mapped in Unraid.
mkdir -p /config/music /config/playlists
chown -R mpd /config

# Use replacement with numeric values only, avoiding injection of URL text
# into MPD's configuration file. The URL is passed as a quoted MPC argument.
sed \
    -e "s/__STREAM_BITRATE_KBPS__/$STREAM_BITRATE_KBPS/g" \
    -e "s/__MAX_LISTENERS__/$MAX_LISTENERS/g" \
    /etc/mpd.conf > /tmp/mpd-radio.conf

echo "Starting MPD radio: $STATION_NAME" >&2
echo "Listener URL: http://<container-ip>:8000/; MPD control: loopback only" >&2
mpd --no-daemon --stderr /tmp/mpd-radio.conf &
mpd_pid=$!

shutdown() {
    trap - INT TERM
    echo "Stopping MPD radio: $STATION_NAME" >&2
    kill "$mpd_pid" 2>/dev/null || true
    wait "$mpd_pid" 2>/dev/null || true
    exit 0
}
trap shutdown INT TERM

mpc_cmd() { mpc -h 127.0.0.1 -p 6600 "$@"; }

# MPD starts asynchronously. Avoid attempting MPC commands too early.
startup=0
until mpc_cmd status >/dev/null 2>&1; do
    if ! kill -0 "$mpd_pid" 2>/dev/null; then
        echo "ERROR: MPD exited during startup" >&2
        wait "$mpd_pid" || true
        exit 1
    fi
    startup=$((startup + 1))
    if [ "$startup" -ge 30 ]; then
        echo "ERROR: MPD not ready after 30 seconds" >&2
        kill "$mpd_pid" 2>/dev/null || true
        wait "$mpd_pid" 2>/dev/null || true
        exit 1
    fi
    sleep 1
done

start_source() {
    echo "(Re)connecting $STATION_NAME" >&2
    mpc_cmd clear >/dev/null 2>&1 || return 1
    mpc_cmd add "$STREAM_URL" >/dev/null 2>&1 || return 1
    mpc_cmd play >/dev/null 2>&1 || return 1
}

# MPD opens its HTTP socket only after decoding audio. A short local file opens
# the socket even if the upstream station is unavailable during startup.
bootstrap_file=/config/music/mpd-radio-relay-bootstrap.wav
cp /usr/local/share/mpd-radio-relay/bootstrap.wav "$bootstrap_file"
chown mpd "$bootstrap_file"
mpc_cmd -w update mpd-radio-relay-bootstrap.wav >/dev/null
mpc_cmd clear >/dev/null
mpc_cmd add mpd-radio-relay-bootstrap.wav >/dev/null
mpc_cmd play >/dev/null
bootstrap_attempt=0
while :; do
    read_radio_sockets
    [ "$RADIO_HTTP_LISTENING" -eq 1 ] && break
    bootstrap_attempt=$((bootstrap_attempt + 1))
    if [ "$bootstrap_attempt" -ge 10 ]; then
        echo "ERROR: MPD's HTTP listener did not open" >&2
        exit 1
    fi
    sleep 1
done

# The always-on HTTP output stays reachable while upstream playback is idle.
start_source || echo "Initial radio start failed; will retry" >&2
last_listener_at="$(date +%s)"
next_retry_at=$((last_listener_at + RETRY_SECONDS))
stream_idle=0
had_listeners=0

while kill -0 "$mpd_pid" 2>/dev/null; do
    read_radio_sockets
    now="$(date +%s)"

    if [ "$RADIO_LISTENERS" -gt 0 ]; then
        last_listener_at="$now"
        if [ "$had_listeners" -eq 0 ]; then
            echo "Listener connected to $STATION_NAME" >&2
            next_retry_at=0
        fi
        had_listeners=1

        if [ "$stream_idle" -eq 1 ]; then
            stream_idle=0
            start_source || echo "Station unavailable; retrying later" >&2
            next_retry_at=$((now + RETRY_SECONDS))
        else
            status="$(mpc_cmd status 2>/dev/null || true)"
            case "$status" in
                *'[playing]'*) ;;
                *)
                    if [ "$now" -ge "$next_retry_at" ]; then
                        start_source || echo "Station unavailable; retrying later" >&2
                        next_retry_at=$((now + RETRY_SECONDS))
                    fi
                    ;;
            esac
        fi
    else
        if [ "$had_listeners" -eq 1 ]; then
            echo "No listeners for $STATION_NAME; stopping in ${IDLE_SECONDS}s" >&2
        fi
        had_listeners=0

        if [ "$stream_idle" -eq 0 ] && [ $((now - last_listener_at)) -ge "$IDLE_SECONDS" ]; then
            if mpc_cmd stop >/dev/null 2>&1; then
                stream_idle=1
                echo "Stopped idle upstream stream: $STATION_NAME" >&2
            else
                echo "Could not stop idle stream; retrying" >&2
            fi
        fi
    fi

    sleep 2 &
    wait "$!" || true
done

wait "$mpd_pid"

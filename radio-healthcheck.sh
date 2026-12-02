#!/bin/sh
set -eu

mpc -h 127.0.0.1 -p 6600 status >/dev/null
. /usr/local/lib/radio-sockets.sh
read_radio_sockets
[ "$RADIO_HTTP_LISTENING" -eq 1 ]

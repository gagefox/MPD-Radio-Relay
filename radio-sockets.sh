#!/bin/sh

# Read sockets in this container's network namespace without opening an HTTP
# connection (a health probe to port 8000 would wake an idle station).
read_radio_sockets() {
    RADIO_LISTENERS=0
    RADIO_HTTP_LISTENING=0

    for radio_tcp_table in /proc/net/tcp /proc/net/tcp6; do
        [ -r "$radio_tcp_table" ] || continue
        while read -r radio_tcp_slot radio_tcp_local radio_tcp_remote radio_tcp_state radio_tcp_rest; do
            case "$radio_tcp_local" in
                *:1F40)
                    case "$radio_tcp_state" in
                        01) RADIO_LISTENERS=$((RADIO_LISTENERS + 1)) ;;
                        0A) RADIO_HTTP_LISTENING=1 ;;
                    esac
                    ;;
            esac
        done < "$radio_tcp_table"
    done
}

# Self-contained MPD internet-radio to HTTP-MP3 relay.
# Does not require a sound card, systemd, PulseAudio, or PipeWire.
FROM debian:bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       mpd mpc ca-certificates libmp3lame0 \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /config/music /config/playlists \
    && chown -R mpd /config

COPY mpd.conf /etc/mpd.conf
COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod 0755 /usr/local/bin/docker-entrypoint.sh

ENV STATION_NAME="Internet Radio" \
    STREAM_URL="" \
    STREAM_BITRATE_KBPS="128" \
    MAX_LISTENERS="80" \
    RETRY_SECONDS="20"

EXPOSE 8000/tcp

# Check MPD's playback state. Source outages may still require the retry loop.
HEALTHCHECK --interval=60s --timeout=8s --start-period=45s --retries=3 \
    CMD mpc -h 127.0.0.1 -p 6600 status | grep -q '\[playing\]' || exit 1

STOPSIGNAL SIGTERM
ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]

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
COPY assets/bootstrap.wav /usr/local/share/mpd-radio-relay/bootstrap.wav
COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
COPY radio-healthcheck.sh /usr/local/bin/radio-healthcheck.sh
COPY radio-sockets.sh /usr/local/lib/radio-sockets.sh
RUN chmod 0755 /usr/local/bin/docker-entrypoint.sh /usr/local/bin/radio-healthcheck.sh

ENV STATION_NAME="Internet Radio" \
    STREAM_URL="" \
    STREAM_BITRATE_KBPS="128" \
    MAX_LISTENERS="80" \
    RETRY_SECONDS="20" \
    IDLE_SECONDS="60"

EXPOSE 8000/tcp

# The HTTP listener remains available when upstream playback is intentionally idle.
HEALTHCHECK --interval=60s --timeout=8s --start-period=45s --retries=3 \
    CMD /usr/local/bin/radio-healthcheck.sh

STOPSIGNAL SIGTERM
ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]

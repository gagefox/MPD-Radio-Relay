# MPD Radio Relay

A lightweight, headless Docker container that receives an HTTP(S) internet-radio stream and exposes it as a locally served **MP3 audio stream** using [Music Player Daemon (MPD)](https://www.musicpd.org/).

**One Docker image works with any number of stations.** Run a separate container for each station and provide its source URL through the `STREAM_URL` environment variable. This is useful for local audio distribution, browser-based radio players, and self-hosted networks where listener devices cannot access the upstream internet.

- No sound card, systemd, PipeWire, PulseAudio, or Docker Compose required.
- HTTP MP3 listener output on TCP **8000**; MPD control is bound to container loopback only.
- Starts the upstream station when an HTTP listener connects and stops it after an idle timeout.
- Configurable MP3 bitrate, connection limit, playback retry interval, and idle timeout.
- Persistent MPD data is supported through an optional `/config` volume.
- Works with Unraid's standard **Docker → Add Container** interface or other Docker hosts.
- Supports `linux/amd64` and `linux/arm64` image builds via GitHub Actions.

## Repository layout

```text
mpd-radio-relay/
├── .github/workflows/publish-image.yml  # Build and publish to GHCR
├── Dockerfile
├── docker-entrypoint.sh                  # Starts and monitors MPD
├── mpd.conf                              # Generated audio-output settings
├── examples/browser-player.html         # Optional standalone player example
├── .dockerignore
├── .gitignore
└── README.md
```

Local deployment files such as `unraid/`, `showpilot/`, `local/`, and `private/` are intentionally ignored by Git, because they may contain deployment-specific names, IP addresses, host paths, or URLs. You can keep an optional Unraid template under `unraid/`; it stays local and is not included in the published repository.

## Publish with GitHub Actions

1. Create a GitHub repository (for example, `mpd-radio-relay`) and push these project files to its `main` branch, including `.github/workflows/`.
2. The **Build and publish Docker image** workflow builds and publishes to GitHub Container Registry (GHCR). You can also start it under **Actions → Run workflow**.
3. The image name follows the repository owner and name: `ghcr.io/ACCOUNT/REPOSITORY:latest`. The workflow converts uppercase letters to lowercase automatically.
4. For anonymous image pulls, make the GHCR package **public** under its package settings. Otherwise authenticate Docker to GHCR.

The workflow uses GitHub's built-in `GITHUB_TOKEN` with `packages: write` and publishes `latest`, commit-SHA tags, and tags for Git versions like `v1.0.0`.

## Configure a container in Unraid

Open **Docker → Add Container** and configure the image as you would any third-party container:

| Unraid setting | Example / explanation |
|---|---|
| Name | `radio-station-a` |
| Repository | `ghcr.io/ACCOUNT/REPOSITORY:latest` |
| Network Type | Your existing custom Docker network, or `Bridge` |
| Container port | `8000/TCP` for HTTP MP3 listeners |
| `STREAM_URL` variable | Required upstream station URL, e.g. `https://example.org/live.mp3` |
| `STATION_NAME` variable | Optional log-friendly name such as `Station A` |
| `IDLE_SECONDS` variable | Optional idle timeout; the default is 60 seconds |
| Container path | `/config` (optional) |
| Host path for `/config` | One **unique** persistent directory per station; e.g. `/mnt/user/appdata/radio-relay/station-a` |
| Privileged / sound devices | Not required |

**Network options:** With a custom Docker network providing a dedicated IP to each container, connect to `http://CONTAINER_IP:8000/`. With Docker `Bridge`, map a distinct host port for each instance (e.g. host `8001 → container 8000` for station A and host `8002 → container 8000` for station B).

Do **not** publish container port `6600`: MPD's control interface is deliberately bound to `127.0.0.1` within the container.

To run several stations, create additional Unraid containers using **the same image**, unique names and storage paths, and different `STREAM_URL` values.

### Runtime environment variables

| Variable | Required | Default | Description |
|---|---|---|---|
| `STREAM_URL` | Yes | None | HTTP(S) internet-radio URL. |
| `STATION_NAME` | No | `Internet Radio` | Friendly station name in logs. |
| `STREAM_BITRATE_KBPS` | No | `128` | MP3 encoder bitrate, integer from 64 to 320. |
| `MAX_LISTENERS` | No | `80` | Maximum connected HTTP clients, integer from 1 to 1000. |
| `RETRY_SECONDS` | No | `20` | Interval for retrying stopped playback while listeners are connected, 5–600 seconds. |
| `IDLE_SECONDS` | No | `60` | Stop the upstream stream after this many seconds with no HTTP listeners, 10–3600 seconds. |

### Docker CLI example (non-Unraid hosts)

```sh
docker run -d \
  --name radio-station-a \
  --restart unless-stopped \
  -e STREAM_URL='https://example.org/live.mp3' \
  -e STATION_NAME='Station A' \
  -p 8001:8000 \
  -v /path/to/radio-station-a:/config \
  ghcr.io/ACCOUNT/REPOSITORY:latest
```

Replace the sample upstream URL, image name, and host directory with real values. Open `http://HOST_IP:8001/` to listen. For a second station, use a different container name, source URL, host port, and `/config` directory.

## Test and troubleshooting

```sh
# On the Docker host, inspect logs:
docker logs --tail 80 radio-station-a

# Check for an HTTP response and a growing audio stream:
curl --max-time 12 -o /dev/null -w 'HTTP: %{http_code} | Bytes: %{size_download}\n' http://HOST_IP:8001/
```

HTTP `200` with a nonzero byte count means the local relay is delivering data. `curl` commonly exits with a timeout after 12 seconds because the live stream is continuous. The test connection wakes an idle station; allow a few seconds for upstream audio to start.

The container plays a one-second local silence file to open MPD's HTTP listener, even if the station is unavailable at startup. It stores this 8 KB file in `/config/music/mpd-radio-relay-bootstrap.wav`. The upstream connection stops after `IDLE_SECONDS` with no listeners. A new HTTP connection starts the station again. MPD's control port stays private to the container. While idle, `mpc status` reports stopped and the container remains healthy; the health check tests MPD and its HTTP listening socket without opening a stream. Proxies and players must close their upstream HTTP connection when listeners leave. Avoid HTTP stream probes on a timer, since each probe wakes the station.

MPD may log `Failed to initialize io_uring: ... Operation not permitted` when the host or container blocks that optional feature. MPD falls back to regular file I/O, so this does not prevent radio playback. The included `mpd.conf` disables the unused WildMIDI decoder to avoid the separate missing `/etc/timidity/timidity.cfg` warning; rebuild or pull the updated image and recreate the container to apply that change. The `player: played` line can appear when playback ends or stops, including intentional idle stops; check `mpc status` while a listener is connected and use the HTTP check above to confirm data is flowing.

| Symptom | What to check |
|---|---|
| Container stops immediately | Missing or malformed `STREAM_URL`; inspect container logs. |
| Container is healthy but client cannot connect | Docker network, IP assignment, port mapping, or firewall rules. |
| Stream connects but is silent | Upstream source format/availability and MPD playback messages. |
| Station never goes idle | An HTTP client or proxy may be keeping the stream connection open; inspect connected clients and disable proxy buffering for live audio. |
| Listeners disconnect during use | Upstream station interruption, local network, or proxy timeout. |
| Image pull is denied | GHCR package visibility or credentials. |

An example basic HTML audio player is provided under `examples/browser-player.html`. When embedding a player in another site, use a listener URL reachable by that site's users and ensure the stream is allowed by any proxy, HTTPS, and browser policies. Most browsers restrict autoplay with audible sound until the user interacts.

## Operations, updates, and privacy

- Run one container per station, each with a separate runtime `STREAM_URL` and optional `/config` volume.
- When you update the image, the saved Unraid template and mounted data survive recreation, provided you retain the volumes and environment variables. Recheck runtime compatibility after updates.
- The application doesn't require modifying or installing services inside another container.
- The `.gitignore` prevents **new untracked** deployment-specific files from being committed, but does not remove files already tracked by Git. If you previously committed private files, untrack them before pushing and review Git history before publishing. Removing them from the latest commit does not erase older public commits.
- GitHub account names, commit author metadata, repository and package visibility, and workflow logs can reveal identity. If you want to publish pseudonymously, review those settings and use an appropriate GitHub no-reply commit email.
- HTTP MP3 streams do not include authentication or TLS by default. Restrict reachability or place a suitable reverse proxy in front of the stream where appropriate.
- Streaming a station locally does not necessarily grant permission to redistribute the broadcaster's content. Confirm the station's terms and applicable music licensing requirements before public use.

## References

- [MPD HTTP streaming output](https://mpd.readthedocs.io/en/stable/plugins.html)
- [GitHub: publishing Docker images via Actions](https://docs.github.com/en/actions/tutorials/publish-packages/publish-docker-images)
- [Unraid Docker management](https://docs.unraid.net/go/docker-management/)
- [GitHub Packages access and visibility](https://docs.github.com/en/packages/learn-github-packages/configuring-a-packages-access-control-and-visibility)

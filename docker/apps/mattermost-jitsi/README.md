# Mattermost + Jitsi

Mattermost Team Edition 12.0.1 + Jitsi (JWT-locked) on 192.168.20.33, deployed from
`/opt/mattermost-jitsi-stack/docker-compose.yml` (this file) with runtime env in
`/opt/data-etc/mattermost-jitsi/config.env` (never committed). Reverse-proxy routing lives
in the home-traefik repo: `chat.*` → `:8065`, `meet.*` → `:8080`.

## Persistence mounts (2026-10-31)

`mm-app` mounts `/mattermost/config`, `/mattermost/plugins` and `/mattermost/client/plugins`
from `/opt/data-docker/mattermost-jitsi/mattermost/` so custom plugins (jitsi, agents, …)
and their config survive container recreation. Without these, plugins vanish on recreate.

## Future work / known issues

- [ ] **ffmpeg not installed in the agents (mattermost-ai) plugin container**
      On startup the Agents plugin logs
      `ffmpeg not installed, transcriptions will be disabled.`
      → call transcriptions (Calls + Agents summaries) are currently unavailable.
      To enable: build/extend the Mattermost image with ffmpeg (e.g. Dockerfile
      `FROM mattermost/mattermost-team-edition:12.0.1` + `apt-get install -y ffmpeg`)
      shipped via this repo, or use a sidecar/packaged variant that bundles ffmpeg.
- [ ] **Jitsi plugin webapp UI crashes on Mattermost ≥ 12** (pre-existing, unrelated to
      the JWT/Jitsi backend routing): console error `i.render is not a function` in
      `jitsi_*_bundle.js`. Same class of fix as the calendar plugin needed
      (webapp bundling must be adapted to the current Mattermost client React/externals).
      The jitsi backend (JWT, token flow to `meet.*`) works independently of this UI.

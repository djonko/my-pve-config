# Headscale + Headplane + Authentik SSO (Docker)

Self-hosted Tailscale control server (Headscale) with a web UI (Headplane) and
single sign-on through an **existing** Authentik instance.

```
client ──443──> Traefik ──/admin*──> headplane:3000 ──HTTP API──> headscale:8080
                          └─/*──────> headscale:8080
                     authentik (existing) ──OIDC──> headscale + headplane
```

One OIDC client is used for **both** services (recommended by Headplane: the
`sub` claim stays identical, so users are automatically linked to their
Headscale identity).

---

## 0. Values to replace

| Placeholder | Meaning |
| --- | --- |
| `headscale.example.com` | public FQDN for Headscale **and** `/admin` |
| `tailnet.example.com` | MagicDNS base domain — **must differ** from `server_url` |
| `authentik.example.com` | your Authentik FQDN |

DNS: point `headscale.example.com` to the Docker host (DNS only, no proxy),
then open 443.

Requirements: Headscale >= 0.27, Docker + Compose, existing Authentik, Traefik
already serving `frontend-network` with `dynu-resolver` (as in
`docker/traefik` and `docker/authentik`).

---

## 1. Host layout

```bash
sudo mkdir -p /opt/data-docker/headscale/{config,headplane/data}
sudo chown -R "$USER":"$USER" /opt/data-docker/headscale

# DNS extra records file MUST exist before first start
echo '[]' | sudo tee /opt/data-docker/headscale/config/dns_records.json

# 32-char cookie secret for Headplane sessions
head -c 32 /dev/urandom | base64 | head -c 32; echo
```

```
/opt/data-docker/headscale/
├── config/
│   ├── config.yaml          # Headscale (ro in headscale, rw in headplane)
│   └── dns_records.json     # shared, edited by Headplane
├── data/                    # sqlite db, noise key
└── headplane/
    ├── config.yaml          # Headplane
    └── data/                # Headplane internal db
```

---

## 2. Authentik: application + provider

Admin → **Applications → Applications → New Application**, provider type
**OAuth2/OpenID Connect**.

- Client type: **Confidential**
- Redirect URIs (both, type `Strict` / `Authorization`):
  - `https://headscale.example.com/oidc/callback` (Headscale)
  - `https://headscale.example.com/admin/oidc/callback` (Headplane)
- Optional post-logout URI (only if `oidc.use_end_session: true` later):
  `https://headscale.example.com/admin/login?s=logout`
- Signing key: any · **Encryption key: empty**

Note **Client ID** / **Client Secret**. The issuer used below is:

```
https://authentik.example.com/application/o/<slug>/
```

> The trailing slash matters.

---

## 3. `/opt/data-docker/headscale/config/config.yaml` (Headscale 0.29.8)

```yaml
server_url: https://headscale.example.com
listen_addr: 0.0.0.0:8080
metrics_listen_addr: 127.0.0.1:9090
grpc_listen_addr: 127.0.0.1:50443
grpc_allow_insecure: false

# Traefik is in front: trust the Docker/RFC1918 ranges
trusted_proxies:
  - 10.0.0.0/8
  - 172.16.0.0/12
  - 192.168.0.0/16

noise:
  private_key_path: /var/lib/headscale/noise_private.key

prefixes:
  v4: 100.64.0.0/10
  v6: fd7a:115c:a1e0::/48
  allocation: sequential

derp:
  server:
    enabled: false            # public DERP map only, no UDP to publish
  urls:
    - https://controlplane.tailscale.com/derpmap/default
  auto_update_enabled: true
  update_frequency: 24h

database:
  type: sqlite
  sqlite:
    path: /var/lib/headscale/db.sqlite
    write_ahead_log: true

dns:
  magic_dns: true
  base_domain: tailnet.example.com     # MUST differ from server_url host
  override_local_dns: true
  nameservers:
    global:
      - 1.1.1.1
      - 1.0.0.1
  extra_records_path: /etc/headscale/dns_records.json

policy:
  mode: database

unix_socket: /var/run/headscale/headscale.sock
unix_socket_permission: "0770"

log:
  level: info
  format: text

oidc:
  only_start_if_oidc_is_available: true
  issuer: "https://authentik.example.com/application/o/<slug>/"
  client_id: "<client-id>"
  client_secret: "<client-secret>"
  scope: ["openid", "profile", "email"]
  email_verified_required: true
  allowed_domains:
    - example.com
  # allowed_groups:
  #   - /headscale
  pkce:
    enabled: true
    method: S256
```

---

## 4. `/opt/data-docker/headscale/headplane/config.yaml`

```yaml
server:
  host: "0.0.0.0"
  port: 3000
  base_path: "/admin"
  base_url: "https://headscale.example.com"   # no /admin here
  cookie_secret: "<32-char-secret>"
  cookie_secure: true
  cookie_max_age: 86400
  data_path: "/var/lib/headplane"

headscale:
  url: "http://headscale:8080"
  public_url: "https://headscale.example.com"
  config_path: "/etc/headscale/config.yaml"
  api_key: "<fill after first start, see step 6>"
  # dns_records_path omitted: same in-container path as dns.extra_records_path

integration:
  agent:
    enabled: true          # node version/OS sync (optional)
  docker:
    enabled: true          # allows editing DNS/tailnet settings from the UI
    container_label: "me.tale.headplane.target=headscale"
    socket: "unix:///var/run/docker.sock"

oidc:
  issuer: "https://authentik.example.com/application/o/<slug>/"
  client_id: "<client-id>"
  client_secret: "<client-secret>"
  use_pkce: true
  scope: "openid email profile"
  default_role: "member"   # the very first login becomes Owner
```

---

## 5. `docker-compose.yml`

The compose in this folder is the starting point; this is the full version
(Traefik labels, Docker integration, shared config). Put it here and adjust
paths/domains.

```yaml
name: headscale-app

services:
  headscale:
    image: ghcr.io/juanfont/headscale:v0.29.8
    container_name: headscale
    restart: unless-stopped
    read_only: true
    tmpfs:
      - /var/run/headscale
    command: serve
    volumes:
      - /opt/data-docker/headscale/config:/etc/headscale:ro
      - /opt/data-docker/headscale/data:/var/lib/headscale
      - /etc/localtime:/etc/localtime:ro
      - /etc/timezone:/etc/timezone:ro
    healthcheck:
      test: ["CMD", "headscale", "health"]
    networks:
      - frontend-network
    labels:
      # REQUIRED: lets Headplane find the container to restart after edits
      - "me.tale.headplane.target=headscale"
      - "traefik.enable=true"
      - "traefik.docker.network=frontend-network"
      - "traefik.http.routers.headscale.rule=Host(`headscale.example.com`)"
      - "traefik.http.routers.headscale.entrypoints=websecure"
      - "traefik.http.routers.headscale.tls=true"
      - "traefik.http.routers.headscale.tls.certresolver=dynu-resolver"
      - "traefik.http.routers.headscale.priority=1"
      - "traefik.http.routers.headscale.middlewares=headscale-cors"
      - "traefik.http.services.headscale.loadbalancer.server.port=8080"
      # CORS: needed by the Headplane frontend
      - "traefik.http.middlewares.headscale-cors.headers.accesscontrolallowheaders=*"
      - "traefik.http.middlewares.headscale-cors.headers.accesscontrolallowmethods=GET,POST,PUT,DELETE,OPTIONS"
      - "traefik.http.middlewares.headscale-cors.headers.accesscontrolalloworiginlist=https://headscale.example.com"
      - "traefik.http.middlewares.headscale-cors.headers.accesscontrolmaxage=100"
      - "traefik.http.middlewares.headscale-cors.headers.addvaryheader=true"

  headplane:
    image: ghcr.io/tale/headplane:latest
    container_name: headplane
    restart: unless-stopped
    depends_on:
      - headscale
    volumes:
      - /opt/data-docker/headscale/headplane/config.yaml:/etc/headplane/config.yaml:ro
      - /opt/data-docker/headscale/headplane/data:/var/lib/headplane
      # same host dir, SAME in-container path, writable here:
      - /opt/data-docker/headscale/config:/etc/headscale
      - /var/run/docker.sock:/var/run/docker.sock:ro
    healthcheck:
      test: ["CMD", "/bin/hp_healthcheck"]
      interval: 30s
      timeout: 5s
      start_period: 5s
      retries: 3
    networks:
      - frontend-network
    labels:
      - "traefik.enable=true"
      - "traefik.docker.network=frontend-network"
      - "traefik.http.routers.headplane.rule=Host(`headscale.example.com`) && PathPrefix(`/admin`)"
      - "traefik.http.routers.headplane.entrypoints=websecure"
      - "traefik.http.routers.headplane.tls=true"
      - "traefik.http.routers.headplane.tls.certresolver=dynu-resolver"
      - "traefik.http.routers.headplane.priority=10"
      - "traefik.http.services.headplane.loadbalancer.server.port=3000"

networks:
  frontend-network:
    external: true
```

### Alternative without Traefik (direct ports)

Replace the `labels:` blocks and `networks:` with a local bridge and publish:

```yaml
    ports:
      - "8080:8080"        # headscale
      # headplane:
      - "8082:3000"
```

Then use `networks: { proxy: { driver: bridge } }` and set
`headplane.server.base_url` / `cookie_secure` accordingly (plain HTTP =
`cookie_secure: false`).

---

## 6. First start

```bash
cd docker/apps/headscale
docker compose up -d headscale
docker compose logs -f headscale        # wait for "listening on 0.0.0.0:8080"

# create the API key Headplane needs (server-side operations, OIDC, agent)
docker compose exec headscale headscale apikeys create --expiration 999d
# paste the key into headplane/config.yaml -> headscale.api_key

docker compose up -d headplane
```

---

## 7. Verify

1. `https://headscale.example.com/health` → `{"status":"pass"}`.
2. `https://headscale.example.com/admin` → **Sign in with SSO** → Authentik.
   The **first** user becomes **Owner**; later users get `default_role`.
3. Join a client:
   ```bash
   tailscale up --login-server https://headscale.example.com
   ```
   Browser → Authentik → node appears in Headplane.
4. `/admin` → **DNS** / **Settings** tabs appear only if
   `integration.docker.enabled`, the socket mount and the
   `me.tale.headplane.target=headscale` label are all correct.

---

## 8. Gotchas

| Trap | Fix |
| --- | --- |
| Headplane shows Headscale config read-only | Mount `config.yaml` **rw** in Headplane at the **same** in-container path Headscale uses; keep the `me.tale.headplane.target=headscale` label |
| Login loop / "session cookie is empty" | `cookie_secure: true` + `server.base_url` must be the public **https** URL, **without** `/admin` |
| User signs in but sees no machines | Use the **same** Authentik client for Headscale and Headplane (different clients can change `sub`) |
| Headscale won't start | `dns.base_domain` must differ from the `server_url` host; `dns_records.json` must exist |
| "Invalid API Key" in Headplane | Key created before start or expired → `headscale apikeys create --expiration 999d` |
| OIDC discovery 404 | Authentik issuer needs the trailing slash: `.../application/o/<slug>/` |
| `/admin` served by Headscale | Set `traefik.http.routers.headplane.priority=10` (higher than headscale) |
| `allowed_groups` never matches | Authentik must expose the `groups` claim (profile scope mapping), values like `/headscale` |
| PKCE errors | Keep `pkce.method: S256` in Headscale and `use_pkce: true` in Headplane |
| `headscale` image tag `0` (old compose) | Pin a real version, e.g. `ghcr.io/juanfont/headscale:v0.29.8` |

---

## 9. Update / backup

```bash
# backup (stop is not required, sqlite WAL is safe to copy after a checkpoint)
sudo tar czf headscale-$(date +%F).tgz -C /opt/data-docker headscale

docker compose pull && docker compose up -d
```

Upgrade Headscale following `https://headscale.net/stable/setup/upgrade/`
(check release notes for config changes), then `docker compose up -d`.

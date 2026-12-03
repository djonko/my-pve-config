# Headscale + Headplane + Authentik SSO (Docker)

Self-hosted Tailnet control server (**Headscale 0.29.8**) with the **Headplane**
web UI, SSO through an **existing Authentik** instance, no Traefik labels —
routing lives in Traefik's `dynamic.yml`.

**Access model (this setup):**

| Client type | Joins with | Expires |
| --- | --- | --- |
| Phone / laptop | Tailscale client + OIDC (Authentik) | `node.expiry: 24h` → re-auth through OIDC every day |
| Servers / headless | pre-auth key (`tag:server`) | **never** (tagged nodes are exempt) |

References (source of truth):
- <https://headplane.net/install/docker>
- <https://headscale.net/0.29.8/setup/install/container/>
- <https://integrations.goauthentik.io/networking/headscale/>

---

## 0. Values to replace

| Placeholder | Meaning |
| --- | --- |
| `headscale.example.com` | public FQDN for Headscale **and** Headplane (`/admin`) |
| `tailnet.example.com` | MagicDNS base domain — **must differ** from `server_url` host |
| `authentik.example.com` | existing Authentik FQDN |

DNS: point `headscale.example.com` at the Docker host (A/AAAA, no A-01 needed —
certs come from the existing `dynu-resolver`).

Requirements: existing Traefik serving external network `frontend-network`,
existing Authentik over HTTPS, Docker Compose v2.

---

## 1. Topology

```
tailscale client ─────> HTTPS 443 ──> Traefik
                                        ├─ Host headscale.example.com & PathPrefix(/admin) ──> headplane:3000
                                        └─ Host headscale.example.com                          ──> headscale:8080
authentik (existing, https) <── OIDC (PKCE S256) ── headscale + headplane (ONE shared client)
```

- Both containers live on the external `frontend-network` and are reached by
  **container name** in `dynamic.yml`. No `ports:` published, **no Traefik
  labels** in the compose file — only the single functional label
  `me.tale.headplane.target=headscale` (Headplane needs it to find/restart
  Headscale; it is **not** a Traefik label).
- One Authentik OAuth2 client, confidential, with both callback URIs.
  Same `sub` claim ⇒ Headplane auto-links users to their Headscale user.

---

## 2. Host layout

```bash
sudo mkdir -p /opt/data-docker/headscale/{config,headplane/data}
sudo chown -R "$USER":"$USER" /opt/data-docker/headscale

# Must exist before first start (empty list). Headplane edits it, Headscale watches it.
echo '[]' | sudo tee /opt/data-docker/headscale/config/dns_records.json
```

```
/opt/data-docker/headscale/
├── config/
│   ├── config.yaml          # Headscale (mounted at /etc/headscale/config.yaml)
│   ├── dns_records.json     # extra DNS records, rw in headplane
│   └── policy.json          # tailnet ACL (huJSON, see §5)
├── data/                    # sqlite db + noise key
└── headplane/
    ├── config.yaml          # Headplane
    └── data/                # Headplane internal db
```

Generate a 32-char Headplane session secret:

```bash
head -c 32 /dev/urandom | base64 | head -c 32; echo
```

---

## 3. Authentik: one application + provider for both services

Admin → **Applications → New Application**, provider type **OAuth2/OpenID Connect**:

- Client type: **Confidential**
- Redirect URIs:
  - `https://headscale.example.com/oidc/callback` → `Strict` `Authorization` (Headscale)
  - `https://headscale.example.com/admin/oidc/callback` → `Strict` `Authorization` (Headplane)
  - *(authentik < 2026.5: redirect URIs are all Authorization type — add both, no post-logout.)*
- Signing key: any · **Encryption key: empty**

Note the **Client ID**, **Client Secret** and the application **slug**. Issuer:

```
https://authentik.example.com/application/o/<slug>/
```

> The trailing slash matters for OIDC discovery.

Optional, for access control: create group `/headscale` in Authentik, bind the
people who may use the tailnet to it, and set `oidc.allowed_groups`.

---

## 4. Headscale: `/opt/data-docker/headscale/config/config.yaml`

Complete file for `headscale/headscale:v0.29.8` (SQLite, MagicDNS, public DERP
map, OIDC+PKCE, 24 h node expiry):

```yaml
server_url: https://headscale.example.com
listen_addr: 0.0.0.0:8080
metrics_listen_addr: 127.0.0.1:9090
grpc_listen_addr: 127.0.0.1:50443
grpc_allow_insecure: false

# Traefik is in front: trust RFC1918 + Docker bridge ranges for X-Forwarded-For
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

# 1-DAY RULE: untagged (personal) nodes re-authenticate after 24 h.
# Tagged nodes (tag:server) are EXEMPT and never expire.
node:
  expiry: 24h

# DERP: public Tailscale map only, refreshed on a schedule.
derp:
  server:
    enabled: false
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
  base_domain: tailnet.example.com        # MUST differ from server_url host
  override_local_dns: true
  nameservers:
    global:
      - 1.1.1.1
      - 1.0.0.1
  extra_records_path: /etc/headscale/dns_records.json

policy:
  mode: file
  path: /etc/headscale/policy.json

log:
  level: info
  format: text

unix_socket: /var/run/headscale/headscale.sock
unix_socket_permission: "0770"

oidc:
  only_start_if_oidc_is_available: true
  issuer: "https://authentik.example.com/application/o/<slug>/"
  client_id: "<client-id>"
  client_secret: "<client-secret>"
  scope: ["openid", "profile", "email"]
  email_verified_required: true
  # use_expiry_from_token keeps node.expiry (24h) in charge — leave false
  use_expiry_from_token: false
  allowed_domains:
    - example.com
  # allowed_groups:
  #   - /headscale
  pkce:
    enabled: true
    method: S256
```

---

## 5. Tailnet policy: `/opt/data-docker/headscale/config/policy.json`

huJSON (comments allowed). Untagged = personal devices; `tag:server` = servers:

```json
{
  // tag:server devices are managed by the local user "servers-admin"
  "tagOwners": {
    "tag:server": ["servers-admin"]
  },

  "grants": [
    // everyone: DNS server, own devices, and all IPv6/IPv4 tailnet defaults
    { "src": ["*"], "dst": ["*"], "ip": ["*"] }
  ]
}
```

Reloader: Headscale auto-reloads the policy file on change (watched); no
restart needed.

---

## 6. Headplane: `/opt/data-docker/headscale/headplane/config.yaml`

```yaml
server:
  host: "0.0.0.0"
  port: 3000
  base_path: "/admin"
  # public HTTPS base URL, WITHOUT /admin
  base_url: "https://headscale.example.com"
  cookie_secret: "<32-char-secret>"
  cookie_secure: true
  cookie_max_age: 86400
  data_path: "/var/lib/headplane"

headscale:
  url: "http://headscale:8080"
  public_url: "https://headscale.example.com"
  config_path: "/etc/headscale/config.yaml"
  api_key: "<fill after first start — §8 step 4>"
  # dns_records_path omitted: in-container path matches dns.extra_records_path

integration:
  agent:
    enabled: true            # optional: node version/OS sync
  docker:
    enabled: true            # UI can edit DNS/tailnet settings & restart headscale
    container_label: "me.tale.headplane.target=headscale"
    socket: "unix:///var/run/docker.sock"

oidc:
  issuer: "https://authentik.example.com/application/o/<slug>/"
  client_id: "<client-id>"
  client_secret: "<client-secret>"
  use_pkce: true
  scope: "openid email profile"
  use_end_session: true
  # post_logout_redirect_uri defaults to <base_url>/admin/login?s=logout;
  # register that URI in the Authentik client if you enable it.
  default_role: "member"     # first OIDC login becomes Owner
```

---

## 7. `docker-compose.yml`

```yaml
name: headscale-app

services:
  headscale:
    image: docker.io/headscale/headscale:v0.29.8
    container_name: headscale
    restart: unless-stopped
    read_only: true
    tmpfs:
      - /var/run/headscale
    command: serve
    volumes:
      # shared config dir: ro here, rw in headplane — SAME in-container path
      - /opt/data-docker/headscale/config:/etc/headscale:ro
      - /opt/data-docker/headscale/data:/var/lib/headscale
      - /etc/localtime:/etc/localtime:ro
      - /etc/timezone:/etc/timezone:ro
    healthcheck:
      test: ["CMD", "headscale", "health"]
    networks:
      - frontend-network
    labels:
      # Required by Headplane's Docker integration (NOT a Traefik label)
      - "me.tale.headplane.target=headscale"

  headplane:
    image: ghcr.io/tale/headplane:latest
    container_name: headplane
    restart: unless-stopped
    depends_on:
      - headscale
    volumes:
      - /opt/data-docker/headscale/headplane/config.yaml:/etc/headplane/config.yaml:ro
      - /opt/data-docker/headscale/headplane/data:/var/lib/headplane
      # Headscale config READ-WRITE at the same in-container path
      - /opt/data-docker/headscale/config:/etc/headscale
      # read-only docker socket for container restarts
      - /var/run/docker.sock:/var/run/docker.sock:ro
    healthcheck:
      test: ["CMD", "/bin/hp_healthcheck"]
      interval: 30s
      timeout: 5s
      start_period: 5s
      retries: 3
    networks:
      - frontend-network

networks:
  frontend-network:
    external: true
```

No `ports:`, no `traefik.*` labels — routing is done in `dynamic.yml`:

---

## 8. Traefik `dynamic.yml` (you maintain this file)

Append to `/etc/traefik/dynamic_conf.yml` (your live file):

```yaml
http:
  middlewares:
    # CORS for the Headplane frontend calling the headscale API
    headscale-cors:
      headers:
        accessControlAllowHeaders: "*"
        accessControlAllowMethods: "GET,POST,PUT,DELETE,OPTIONS"
        accessControlAllowOriginList: "https://headscale.example.com"
        accessControlMaxAge: 100
        addVaryHeader: true

  routers:
    # /admin FIRST (higher priority) → Headplane
    headscale-headplane:
      rule: "Host(`headscale.example.com`) && PathPrefix(`/admin`)"
      service: headplane
      entryPoints:
        - websecure
      priority: 10
      tls:
        certResolver: dynu-resolver

    # everything else → Headscale
    headscale-main:
      rule: "Host(`headscale.example.com`)"
      service: headscale
      entryPoints:
        - websecure
      priority: 1
      middlewares:
        - headscale-cors
      tls:
        certResolver: dynu-resolver

  services:
    headplane:
      loadBalancer:
        servers:
          - url: "http://headplane:3000"
    headscale:
      loadBalancer:
        servers:
          - url: "http://headscale:8080"
```

Then `docker restart traefik` (or reload).

---

## 9. Start-up sequence

```bash
cd docker/apps/headscale

# 1. start headscale only (OIDC discovery must succeed — authentik must be up)
docker compose up -d headscale
docker compose logs -f headscale     # wait for "listening on 0.0.0.0:8080"

# 2. create the API key Headplane needs (OIDC, agent, UI changes)
docker compose exec headscale headscale apikeys create --expiration 999d
#    → paste the key into /opt/data-docker/headscale/headplane/config.yaml
#      (headscale.api_key)

# 3. start headplane
docker compose up -d headplane

# 4. create the local user that owns server (tagged) devices
docker compose exec headscale headscale users create servers-admin

# 5. pre-auth key for servers (single-use: one per server, or --reusable)
docker compose exec headscale headscale preauthkeys create \
  --user <ID-of-servers-admin> --tags tag:server --expiration 24h
```

Join devices:

```bash
# --- personal devices (phone/laptop): OIDC, re-auth every 24 h ---
tailscale up --login-server https://headscale.example.com
#    browser → Authentik login → node appears in Headplane

# --- servers / headless: pre-auth key, permanent (tagged ⇒ never expire) ---
sudo tailscale up --login-server https://headscale.example.com --authkey <KEY>
```

First SSO sign-in in `/admin` = **Owner** (keep it for your own account).

---

## 10. Verify

1. `curl -s https://headscale.example.com/health` → `{"status":"pass"}`.
2. `https://headscale.example.com/admin` → *Sign in with SSO* → Authentik →
   dashboard. (No CORS errors in the browser devtools when opening `/admin`.)
3. Join a laptop, a phone and one server; all appear in Headplane → **Machines**.
4. 1-day rule: `headscale nodes list` → `Expires` column shows ~24 h from now
   for personal nodes; **empty** for `tag:server` nodes. After expiry the
   client asks for re-login via the browser (OIDC) — nothing to do server-side.
5. Docker integration: `/admin` → **DNS** and **Settings** tabs appear, and
   editing e.g. a global nameserver restarts Headscale automatically
   (`watchtower`-style restart via the target label).
6. MagicDNS: from any joined node `nslookup some-node.tailnet.example.com`
   resolves to its tailnet IP.

Useful CLI checks:

```bash
docker compose exec headscale headscale configtest
docker compose exec headscale headscale nodes list --user all
docker compose exec headscale headscale preauthkeys list
```

---

## 11. Common pitfalls

| Symptom | Fix |
| --- | --- |
| `/admin` 404 or served by Headscale | priority: headplane router (`10`) > headscale router (`1`); rule `PathPrefix(`/admin`)` |
| Headplane login loop / "session cookie is empty" | `cookie_secure: true` **and** `server.base_url` = public HTTPS URL **without** `/admin` |
| CORS errors when opening `/admin` | add the `headscale-cors` middleware to the **headscale** router |
| OIDC discovery 404 / not found | issuer needs trailing slash: `https://authentik.example.com/application/o/<slug>/` |
| "Redirect URI mismatch" | both callbacks registered as `Strict` `Authorization` in Authentik |
| Headplane shows Headscale config read-only / DNS tab missing | mount `/opt/data-docker/headscale/config` **rw** at the *same* in-container path (`/etc/headscale`); keep `me.tale.headplane.target=headscale` label + socket mount |
| "Invalid API Key" in Headplane | `headscale apikeys create --expiration 999d`, paste into `headscale.api_key`, restart headplane |
| Users can't see their machines | same Authentik client for Headscale **and** Headplane (keeps `sub` stable) |
| Personal devices never expire | `node.expiry: 24h` must be set (0.29.x); `use_expiry_from_token: false`; devices must be untagged |
| Server node expired | ensure it carries `tag:server` at registration; tagged nodes are exempt from expiry |
| Pre-auth key rejected | keys are single-use and default to 1 h expiry (`--expiration` / `--reusable` as needed); generate a fresh one |
| `policy.json` not applied after edit | file mode is watched and hot-reloaded; check `policy.json` is huJSON-parseable on a reload error |
| `dns.base_domain` == `server_url` host | Headscale refuses to start — use a different domain (`tailnet.example.com`) |
| `dns_records.json` missing at first boot | create `[]` file before first start, or Headscale crashes on boot |
| Traefik can't reach `headscale` / `headplane` | both containers must be attached to `frontend-network` (external net from §7), and `dynamic.yml` service URLs must match container names |

---

## 12. Backups & updates

```bash
# whole-app backup (safe while running thanks to SQLite WAL)
sudo tar czf headscale-$(date +%F).tgz -C /opt/data-docker headscale

# updates
docker compose pull && docker compose up -d   # headplane
# headscale: pin image tag & follow https://headscale.net/stable/setup/upgrade/
```

Keep `ghcr.io/tale/headplane:latest` in sync with Headscale majors; both are
independent containers in this setup.

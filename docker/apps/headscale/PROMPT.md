# Prompt (rewritten request)

> Saved copy of the request that produced this folder's tutorial, rewritten as
> a clean, reusable prompt.

---

## Prompt

You are a senior DevOps engineer. Produce a step-by-step deployment guide for
running **Headscale + Headplane** in Docker, integrated with an **already
running Authentik** instance used as the OIDC identity provider.

### Context

- Docker + Docker Compose on a single Linux host.
- Existing Authentik is already deployed and reachable over HTTPS.
- Existing Traefik is already the edge reverse proxy (external Docker network
  `frontend-network`, DNS-01 cert resolver `dynu-resolver`).
- Persistent data lives under `/opt/data-docker/<app>/`.

### Requirements

1. Use these references as the source of truth:
   - https://headplane.net/install/docker
   - https://headscale.net/0.29.8/setup/install/container/
   - https://integrations.goauthentik.io/networking/headscale/

2. Explain the topology (Traefik → Headscale and `/admin` → Headplane).
3. Provide **complete, copy-pasteable Docker Compose files** and the full
   `config.yaml` for both Headscale and Headplane.
4. Configure Authentik: one OAuth2/OIDC provider (confidential client) shared by
   both services, with the two redirect URIs.
5. Wire up OIDC/PKCE, MagicDNS, DERP, SQLite storage, and the Headplane Docker
   integration (shared config volume + Docker socket + target label).
6. Give the exact start-up sequence, including generating the Headscale API key
   and injecting it into Headplane.
7. Include verification steps and a compact table of common pitfalls.
8. Keep prose minimal: short, useful descriptions only — no filler.
9. phone or personal computer should connect with tailscale client for 1 day but after each 1 day you need to reconnect through oicd
10. but server devices will have permanent connection with preauth keys
11. dont add traefik labels in docker file i am using trafik dynamic.yml file for routing and service declaration

### Deliverable

A single Markdown tutorial, written to
`docker/apps/headscale/README.md`, with placeholder domains
(`headscale.example.com`, `tailnet.example.com`, `authentik.example.com`) that
the reader replaces.

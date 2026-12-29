# Traefik (HTTPS for the tailnet app names)

One Traefik per app VM terminates HTTPS for the `*.ghostia.dev` app names:

| Name | VM | Backend | Login |
|---|---|---|---|
| <https://jellyfin.ghostia.dev> | 201 | `jellyfin:8096` | Jellyfin, or Keycloak (SSO plugin) |
| <https://seerr.ghostia.dev> | 201 | `seerr:5055` | Seerr (Jellyfin accounts) |
| <https://aurral.ghostia.dev> | 201 | `aurral:3001` | password, or Keycloak |
| <https://prometheus.ghostia.dev> | 202 | `oauth2-proxy:4180` → `prometheus:9090` | Keycloak group `admins` |

**Tailnet only.** The names are DNS-only Cloudflare records pointing to the VMs' Tailscale addresses
(`terraform/cloudflare/apps-dns.tf`), so nothing off the tailnet can reach them, and the tailnet policy
decides who may (`group:jellyfin-users`: port 443 only). Port 443 is also open on the LAN addresses, but
LAN clients keep using the plain `http://192.168.8.x:<port>` URLs.

- **DNS:** tailnet devices resolve `ghostia.dev` via split DNS to 1.1.1.1 (`terraform/tailnet/dns.tf`);
  the home router drops answers with 100.x addresses. With an exit node on, split DNS is bypassed.
- **Certificate:** one wildcard `*.ghostia.dev` from Let's Encrypt via DNS-01, with the Cloudflare token in
  1Password `cloudflare-dns-traefik/token` (the same token as `terraform/cloudflare`, reused by choice:
  rotate both together). Stored in `/opt/media-stack/config/traefik/acme.json` (mode 600); renewed
  automatically about 30 days before expiry. No port 80, nothing forwarded on the router.
- **Propagation check is off** (`traefik.yml`): the home network intercepts all outgoing port-53 DNS and
  refuses the non-recursive queries lego uses, so Traefik waits 60 s and lets Let's Encrypt verify.
- Same `dynamic.yml` on both VMs; a router whose backend is not on that VM just answers 502, and its name
  never points there.
- Hardened: runs as `PUID:PGID`, read-only root filesystem, all capabilities dropped, no Docker socket.

```sh
curl -s -o /dev/null -w '%{http_code}\n' https://jellyfin.ghostia.dev/health        # 200 (from the tailnet)
echo | openssl s_client -connect jellyfin.ghostia.dev:443 -servername jellyfin.ghostia.dev 2>/dev/null \
  | openssl x509 -noout -subject -enddate
ssh media@192.168.8.201 'docker logs --tail 20 traefik'
```

If a first issuance keeps failing after "Validations succeeded" (Let's Encrypt answered 404 for the new
certificate twice on VM 202 on 2026-12-29), copy the other VM's `acme.json` instead of retrying: every
attempt can count toward Let's Encrypt's 5 identical certificates per week.

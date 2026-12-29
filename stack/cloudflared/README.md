# cloudflared

Runs the Cloudflare Tunnel `media-lab` on VM 202. It only dials out to Cloudflare, so no port is
opened on the router. The tunnel, its ingress rules and the `sso.ghostia.dev` DNS record are managed in
[`terraform/cloudflare`](../../terraform/cloudflare/README.md). This container only holds the run token
(`TUNNEL_TOKEN`, from the 1Password item `media-stack`, field `cloudflared_tunnel_token`, written by
`terraform/cloudflare/store-token.sh`).

Single route: `sso.ghostia.dev` → `http://keycloak:8080`, with `/admin` and `/realms/master` answered 404
at the edge. Everything else (any other hostname) → 404. App UIs are **not** routed here: they stay on
the LAN and the tailnet.

```sh
ssh media@192.168.8.202 'docker logs --tail 20 cloudflared'   # "Registered tunnel connection" x4
```

Image `cloudflare/cloudflared:2026.12.2` (pinned, `--no-autoupdate`). Health: `cloudflared tunnel ready`
against its metrics port (`127.0.0.1:2000`, inside the container only).

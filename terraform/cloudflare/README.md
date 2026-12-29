# Terraform: Cloudflare Tunnel for sso.ghostia.dev

A separate Terraform root (own state, own credentials) that publishes **one** hostname of the lab:
`sso.ghostia.dev` → Keycloak on VM 202, through the Cloudflare Tunnel `media-lab`. App UIs are not
published; they stay on the LAN and the tailnet.

| File | Content |
|---|---|
| `versions.tf` | Terraform `>= 1.17`, [`cloudflare/cloudflare` 5.30.0](https://registry.terraform.io/providers/cloudflare/cloudflare/5.30.0) (pinned) |
| `tunnel.tf` | the tunnel (`config_src = "cloudflare"`), its ingress rules, the proxied CNAME `sso` → `<tunnel id>.cfargotunnel.com`, the run token (data source) |
| `variables.tf` | hostname, origin, blocked paths; `account_id`/`zone_id` come from the environment |
| `outputs.tf` | tunnel ID, URL, run token (sensitive) |
| `tf.sh` | runs `terraform` with the credentials from the repo-root `.env` |
| `store-token.sh` | copies the run token into 1Password (`media-stack` / `cloudflared_tunnel_token`) |

Ingress, in order: `sso.ghostia.dev` paths matching `^/$|^/(admin|realms/master)(/.*)?$` (bare root: the welcome page redirects to the admin URL) → `http_status:404`;
the rest of `sso.ghostia.dev` → `http://keycloak:8080`; anything else → `http_status:404`.

## Credentials

The 1Password Environment `cloudflare_terraform` is mounted as `.env` at the repo root (a named pipe, so
nothing is stored on disk; gitignored). `tf.sh` reads `api_token`, `account_id` and `zone_id` from it,
also from git worktrees (it uses the main checkout's `.env`; override with `CLOUDFLARE_ENV_FILE`).

API token (custom token, account and zone restricted to this account and `ghostia.dev`):

| Scope | Permission | Used |
|---|---|---|
| Account | Cloudflare Tunnel: Edit | tunnel, ingress, token |
| Zone | DNS: Edit | the `sso` record |
| Zone | Zone: Read | zone lookup |
| Account | Access: Apps and Policies: Edit; Access: Organizations, Identity Providers, and Groups: Edit | **not used** (no Cloudflare Access: only Keycloak is public). Can be removed from the token |

## Run

```sh
cd terraform/cloudflare
./tf.sh init
./tf.sh plan -out=cf.tfplan     # first time: 3 to add (tunnel, tunnel config, DNS record)
./tf.sh apply cf.tfplan         # only after reading the plan
rm -f cf.tfplan
./store-token.sh                # first apply, or after the tunnel is replaced
```

Then deploy VM 202 (`ansible-playbook playbooks/media-stack.yml --limit media-sec`) so `cloudflared`
gets the token.

## State

Local `terraform.tfstate` (gitignored). **It holds secrets** (the tunnel secret and run token). Backup:
1Password document `media-lab-cloudflare-tfstate` in vault Lab.

```sh
op document create terraform.tfstate --title media-lab-cloudflare-tfstate --vault xmjfgnsondcvlqa6bovelwdztm   # first time
op document edit media-lab-cloudflare-tfstate terraform.tfstate --vault xmjfgnsondcvlqa6bovelwdztm             # after every apply
op document get media-lab-cloudflare-tfstate --vault xmjfgnsondcvlqa6bovelwdztm --out-file terraform.tfstate   # restore; chmod 600
```

If the state is lost: delete the tunnel and the `sso` record in the dashboard and apply again (new
token → `store-token.sh` → deploy VM 202), or `terraform import` them.

## Access and app names

- `access.tf`: Cloudflare Access in front of `sso.ghostia.dev/admin` and `/realms/master`. Login is
  Keycloak itself (realm `lab`, client `cloudflare`, PKCE); only the group `admins` passes. The
  `lab` login pages stay outside the application, so there is no loop. The tunnel no longer 404s
  these paths (only the bare `/`), and it waits for Access in the apply order.
- `apps-dns.tf`: `jellyfin`, `seerr`, `aurral`, `prometheus` `.ghostia.dev` as DNS-only A records to the
  VMs' Tailscale addresses (tailnet only; Traefik serves them, `stack/traefik`).
- `tf.sh` also reads `keycloak_client_secret_cloudflare` from 1Password for the Access login provider.

# Keycloak

The lab's identity provider (OIDC), on VM 202 `media-sec`, with its own PostgreSQL (`keycloak-db`).

| | |
|---|---|
| Public URL | <https://sso.ghostia.dev>, through the Cloudflare Tunnel (`stack/cloudflared`, `terraform/cloudflare`). The **only** public hostname of the lab |
| Not public | `/admin/…` (admin console and admin API) and `/realms/master/…`: answered 404 at Cloudflare's edge |
| Admin console | `ssh -L 8080:localhost:8080 media@192.168.8.202`, then <http://localhost:8080/admin/> (port 8080 is bound to the VM's localhost only; `localhost` is also what the admin console needs for its browser crypto over plain HTTP) |
| Images | `quay.io/keycloak/keycloak:26.8.4`, `postgres:17.12-alpine` (pinned) |
| Data | `/opt/media-stack/config/keycloak-db` (PostgreSQL); Keycloak itself is stateless |
| Secrets | 1Password item `media-stack`: `keycloak_db_password`, `keycloak_admin_password` (created by `ansible/playbooks/secrets-init.yml`) |
| RAM | Keycloak heap capped at 512 MiB (container limit 900 MiB); PostgreSQL limit 256 MiB |

TLS ends at Cloudflare. `cloudflared` sends plain HTTP to `keycloak:8080` on the Compose network with
`X-Forwarded-*` headers, which Keycloak trusts only from Docker's `172.16.0.0/12`. Every URL Keycloak
generates is `https://sso.ghostia.dev` (`KC_HOSTNAME`), except the admin console's (`http://localhost:8080`).

## First start

1. Deploy (from `ansible/`): `ansible-playbook playbooks/media-stack.yml --limit media-sec`.
   The first `start` builds the server; healthy after 2–4 minutes:
   `ssh media@192.168.8.202 'docker ps --filter name=keycloak'`.
2. Open the SSH tunnel above and log in as `bootstrap-admin` with
   `op read op://xmjfgnsondcvlqa6bovelwdztm/media-stack/keycloak_admin_password`.
3. **master** realm → Users → create your permanent admin, set a password and give it the realm role
   `admin`. Log out, log in as that user, then delete `bootstrap-admin` (Keycloak flags it as temporary).
4. Realm **`lab`** (people and apps) comes from `playbooks/keycloak-realm.yml` (below); users log in
   there (`https://sso.ghostia.dev/realms/lab/account`). The master realm stays for Keycloak admins only.
5. Optional, in `lab`: Authentication → require OTP or WebAuthn.

### Realm, groups and app clients (Ansible)

```sh
cd ansible && ansible-playbook playbooks/keycloak-realm.yml
```

Runs `stack/keycloak/realm-lab.sh` inside the container (kcadm): realm `lab` (no self-registration,
brute-force protection), groups **`admins`** and **`media-users`**, a default `groups` claim (group names,
in ID/access token and userinfo), and confidential clients with PKCE S256. Each client secret comes from
1Password (`media-stack` / `keycloak_client_secret_<client>`, created by `secrets-init.yml`) and the same
value goes to the app. Rerunnable; nothing is deleted. Once `bootstrap-admin` is gone, pass your admin:
`-e keycloak_admin_user=<you> -e keycloak_admin_password_ref=op://...`.

| Client | App | Redirect URI |
|---|---|---|
| `prometheus` | oauth2-proxy (VM 202) | `https://media-sec.tail9d35ca.ts.net/oauth2/callback` |
| `jellyfin` | Jellyfin SSO plugin (VM 201) | `https://media-apps.tail9d35ca.ts.net/sso/OID/redirect/keycloak` |
| `aurral` | Aurral native OIDC (VM 201) | `https://media-apps.tail9d35ca.ts.net:10000/sso/callback` |

Seerr has no Keycloak login on purpose (tailnet + its own login only).

### People

Admin console → realm `lab` → Users → Add user (username, email, email verified) → Credentials → set a
password → Groups → join **`admins`** (you: Prometheus, Jellyfin admin, Aurral admin) or
**`media-users`** (everyone else). A Jellyfin/Aurral account is created at the first SSO login.

## Checks

```sh
curl -s https://sso.ghostia.dev/realms/lab/.well-known/openid-configuration | jq .issuer   # "https://sso.ghostia.dev/realms/lab"
curl -s -o /dev/null -w '%{http_code}\n' https://sso.ghostia.dev/admin/                     # 404 (edge)
curl -s -o /dev/null -w '%{http_code}\n' https://sso.ghostia.dev/realms/master/             # 404 (edge)
```

Backups: the database lives on VM 202's disk only. Add VM 202 to `pve_snapshots_vmids`, or dump it:
`docker exec keycloak-db pg_dump -U keycloak keycloak | gzip > keycloak-$(date +%F).sql.gz`.

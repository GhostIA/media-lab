# oauth2-proxy (Prometheus login on the tailnet)

Keycloak login in front of Prometheus, on VM 202, for the **tailnet only**:

| From | URL | Login |
|---|---|---|
| tailnet | <https://media-sec.tail9d35ca.ts.net> (`tailscale serve` :443 → `127.0.0.1:4180` → `prometheus:9090`) | Keycloak, realm `lab`, group **`admins`** only |
| LAN | <http://192.168.8.202:9090> | none (unchanged) |

- Image `quay.io/oauth2-proxy/oauth2-proxy:v7.15.6-alpine`. Port 4180 is bound to the VM's localhost: only
  `tailscale serve` reaches it.
- Keycloak client `prometheus` (confidential, PKCE S256), created by `ansible/playbooks/keycloak-realm.yml`.
- Secrets (1Password item `media-stack`): `keycloak_client_secret_prometheus` (same value as in Keycloak) and
  `oauth2_proxy_cookie_secret`.
- Who gets in: members of the Keycloak group `admins` (`groups` claim). Anyone else who logs in gets a 403.

```sh
ssh media@192.168.8.202 'docker logs --tail 20 oauth2-proxy'
curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' https://media-sec.tail9d35ca.ts.net/   # 302 to sso.ghostia.dev
```

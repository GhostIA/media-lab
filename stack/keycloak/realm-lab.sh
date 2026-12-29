#!/bin/bash
# Create or update realm "lab" in Keycloak (runs INSIDE the keycloak container, via
# ansible/playbooks/keycloak-realm.yml). Idempotent: existing objects are updated, never deleted.
# Input (environment, never argv): KC_ADMIN_USER KC_ADMIN_PASSWORD; for a client also CLIENT_ID,
# CLIENT_SECRET, REDIRECT_URIS (JSON array), POST_LOGOUT_URIS ("##"-separated, Keycloak's format) and
# HOME_URL (optional).
# Without CLIENT_ID: realm, groups and the "groups" client scope. With CLIENT_ID: that client only.
set -euo pipefail
kc() { /opt/keycloak/bin/kcadm.sh "$@" --config /tmp/kcadm.config; }
log() { echo "realm-lab: $*"; }
trap 'rm -f /tmp/kcadm.config' EXIT

kc config credentials --server http://localhost:8080 --realm master \
  --user "$KC_ADMIN_USER" --password "$KC_ADMIN_PASSWORD" >/dev/null

if [ -z "${CLIENT_ID:-}" ]; then
  # 1. realm: no self-registration, brute-force protection, login by username or email
  if kc get realms/lab --fields realm >/dev/null 2>&1; then
    log "realm lab exists"
  else
    kc create realms -s realm=lab -s enabled=true >/dev/null
    log "realm lab created"
  fi
  kc update realms/lab -s registrationAllowed=false -s loginWithEmailAllowed=true \
    -s bruteForceProtected=true -s sslRequired=external -s displayName="media-lab"

  # 2. groups (membership goes into the "groups" claim; apps decide with it)
  for g in admins media-users; do
    if [ -z "$(kc get groups -r lab -q search="$g" -q exact=true --fields id --format csv --noquotes)" ]; then
      kc create groups -r lab -s name="$g" >/dev/null
      log "group $g created"
    fi
  done

  # 3. client scope "groups" with a group-membership mapper, default for every client
  scope_id=''   # no awk/grep in the image: plain bash
  while IFS=, read -r sid sname; do
    if [ "$sname" = groups ]; then scope_id=$sid; fi
  done < <(kc get client-scopes -r lab --fields id,name --format csv --noquotes)
  if [ -z "$scope_id" ]; then
    scope_id=$(kc create client-scopes -r lab -s name=groups -s protocol=openid-connect \
      -s 'attributes."include.in.token.scope"=true' -i)
    kc create "client-scopes/$scope_id/protocol-mappers/models" -r lab -s name=groups \
      -s protocol=openid-connect -s protocolMapper=oidc-group-membership-mapper \
      -s 'config."claim.name"=groups' -s 'config."full.path"=false' \
      -s 'config."id.token.claim"=true' -s 'config."access.token.claim"=true' \
      -s 'config."userinfo.token.claim"=true' >/dev/null
    log "client scope groups created"
  fi
  kc update "realms/lab/default-default-client-scopes/$scope_id" >/dev/null 2>&1 || true

  exit 0
fi

# 4. one confidential OIDC client (authorization code + PKCE S256), secret from 1Password
attrs=(-s enabled=true -s protocol=openid-connect -s publicClient=false
       -s clientAuthenticatorType=client-secret -s secret="$CLIENT_SECRET"
       -s standardFlowEnabled=true -s directAccessGrantsEnabled=false
       -s implicitFlowEnabled=false -s serviceAccountsEnabled=false
       -s "redirectUris=$REDIRECT_URIS" -s 'webOrigins=["+"]'
       -s 'attributes."pkce.code.challenge.method"=S256'
       -s "attributes.\"post.logout.redirect.uris\"=${POST_LOGOUT_URIS:-+}"
       -s "baseUrl=${HOME_URL:-}")   # "Home URL" in the console and the account page's app links
id=$(kc get clients -r lab -q clientId="$CLIENT_ID" --fields id --format csv --noquotes)
if [ -z "$id" ]; then
  kc create clients -r lab -s clientId="$CLIENT_ID" "${attrs[@]}" >/dev/null
  log "client $CLIENT_ID created"
else
  kc update "clients/$id" -r lab "${attrs[@]}"
  log "client $CLIENT_ID updated"
fi

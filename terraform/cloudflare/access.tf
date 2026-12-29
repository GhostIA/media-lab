# Cloudflare Access in front of Keycloak's admin pages on sso.ghostia.dev (/admin, /realms/master).
# Login to Access is Keycloak itself, realm "lab" (client "cloudflare"), whose pages stay public and
# outside this application, so there is no loop. Only members of the Keycloak group "admins" pass;
# Keycloak's own master-realm admin login comes after that.

locals {
  kc_lab = "https://${var.sso_hostname}/realms/lab/protocol/openid-connect"
}

resource "cloudflare_zero_trust_access_identity_provider" "keycloak" {
  account_id = var.account_id
  name       = "Keycloak (sso.ghostia.dev, realm lab)"
  type       = "oidc"
  config = {
    client_id        = "cloudflare"
    client_secret    = var.keycloak_access_client_secret
    auth_url         = "${local.kc_lab}/auth"
    token_url        = "${local.kc_lab}/token"
    certs_url        = "${local.kc_lab}/certs"
    scopes           = ["openid", "email", "profile"]
    claims           = ["groups"] # Keycloak's default "groups" claim (group names, ID token)
    email_claim_name = "email"
    pkce_enabled     = true
  }
}

resource "cloudflare_zero_trust_access_policy" "keycloak_admins" {
  account_id = var.account_id
  name       = "Keycloak group admins"
  decision   = "allow"
  include = [
    {
      oidc = {
        claim_name           = "groups"
        claim_value          = "admins"
        identity_provider_id = cloudflare_zero_trust_access_identity_provider.keycloak.id
      }
    },
  ]
}

resource "cloudflare_zero_trust_access_application" "keycloak_admin" {
  account_id = var.account_id
  name       = "Keycloak admin (sso.ghostia.dev)"
  type       = "self_hosted"
  destinations = [
    { type = "public", uri = "${var.sso_hostname}/admin" },
    { type = "public", uri = "${var.sso_hostname}/realms/master" },
  ]
  allowed_idps              = [cloudflare_zero_trust_access_identity_provider.keycloak.id]
  auto_redirect_to_identity = true
  session_duration          = "12h"
  policies = [
    { id = cloudflare_zero_trust_access_policy.keycloak_admins.id, precedence = 1 },
  ]
}

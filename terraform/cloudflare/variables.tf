# account_id and zone_id come from the 1Password Environment (TF_VAR_*, set by tf.sh). They are not
# secret, but they are kept out of the repo with the token they belong to.
variable "account_id" {
  description = "Cloudflare account ID"
  type        = string
}

variable "zone_id" {
  description = "Zone ID of ghostia.dev"
  type        = string
}

variable "tunnel_name" {
  description = "Name of the Cloudflare Tunnel run by cloudflared on VM 202"
  type        = string
  default     = "media-lab"
}

# The ONLY public hostname. Every app UI stays on the LAN / tailnet.
variable "sso_hostname" {
  description = "Public hostname of Keycloak"
  type        = string
  default     = "sso.ghostia.dev"
}

# cloudflared reaches Keycloak by its Compose service name (same project network).
variable "keycloak_origin" {
  description = "Keycloak as seen from the cloudflared container"
  type        = string
  default     = "http://keycloak:8080"
}

# Answered with 404 at Cloudflare's edge, before reaching Keycloak: the bare root (Keycloak's welcome
# page redirects to the admin console URL), the admin console and admin API, and the master realm
# (where the Keycloak admins log in). The admin console is reached only through an SSH tunnel to
# VM 202 (localhost:8080). Cloudflare matches `path` as a regular expression.
variable "blocked_path_regex" {
  description = "Paths of sso_hostname that are never served publicly"
  type        = string
  default     = "^/$|^/(admin|realms/master)(/.*)?$"
}

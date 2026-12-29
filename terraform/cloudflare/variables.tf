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
# page redirects to the admin console). /admin and /realms/master are NOT blocked here any more: the
# Access application in access.tf guards them (Keycloak group admins). Regular expression.
variable "blocked_path_regex" {
  description = "Paths of sso_hostname that are never served publicly"
  type        = string
  default     = "^/$"
}

# Secret of the Keycloak client "cloudflare" (realm lab): the same 1Password value that
# ansible/playbooks/keycloak-realm.yml gives to Keycloak. tf.sh reads it (op read).
variable "keycloak_access_client_secret" {
  description = "Client secret of Keycloak client cloudflare (Access login)"
  type        = string
  sensitive   = true
}

# Tailnet-only app names (apps-dns.tf): name -> Tailscale IP of the VM that serves it.
variable "tailnet_apps" {
  description = "ghostia.dev app names and the 100.x address they resolve to"
  type        = map(string)
  default = {
    jellyfin   = "100.100.60.120" # VM 201 media-apps
    seerr      = "100.100.60.120"
    aurral     = "100.100.60.120"
    prometheus = "100.100.159.30" # VM 202 media-sec
  }
}

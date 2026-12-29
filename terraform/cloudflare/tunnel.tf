# Cloudflare Tunnel "media-lab": cloudflared on VM 202 dials out to Cloudflare; nothing listens on the
# home connection. Ingress is managed here (config_src = "cloudflare"), not in a local config file.

resource "cloudflare_zero_trust_tunnel_cloudflared" "media_lab" {
  account_id = var.account_id
  name       = var.tunnel_name
  config_src = "cloudflare"
}

resource "cloudflare_zero_trust_tunnel_cloudflared_config" "media_lab" {
  # Access must guard /admin and /realms/master before the tunnel stops answering them with 404.
  depends_on = [cloudflare_zero_trust_access_application.keycloak_admin]

  account_id = var.account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.media_lab.id

  config = {
    ingress = [
      # 1. bare root: the welcome page only redirects to the admin console
      {
        hostname = var.sso_hostname
        path     = var.blocked_path_regex
        service  = "http_status:404"
      },
      # 2. everything else on sso.ghostia.dev: Keycloak. /admin and /realms/master pass only after
      #    Cloudflare Access (access.tf) let the request through.
      {
        hostname = var.sso_hostname
        service  = var.keycloak_origin
      },
      # 3. catch-all (required last rule): any other hostname routed to this tunnel gets a 404
      {
        service = "http_status:404"
      },
    ]
  }
}

resource "cloudflare_dns_record" "sso" {
  zone_id = var.zone_id
  name    = var.sso_hostname
  type    = "CNAME"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.media_lab.id}.cfargotunnel.com"
  proxied = true
  ttl     = 1 # automatic (required for proxied records)
  comment = "Keycloak via Cloudflare Tunnel media-lab (terraform/cloudflare)"
}

# The token cloudflared runs with. store-token.sh copies it into 1Password (media-stack item).
data "cloudflare_zero_trust_tunnel_cloudflared_token" "media_lab" {
  account_id = var.account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.media_lab.id
}

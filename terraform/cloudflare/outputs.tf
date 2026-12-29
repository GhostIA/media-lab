output "tunnel_id" {
  description = "Cloudflare Tunnel ID"
  value       = cloudflare_zero_trust_tunnel_cloudflared.media_lab.id
}

output "sso_url" {
  description = "Public Keycloak URL"
  value       = "https://${var.sso_hostname}"
}

output "tunnel_token" {
  description = "cloudflared run token (copied to 1Password by store-token.sh)"
  value       = data.cloudflare_zero_trust_tunnel_cloudflared_token.media_lab.token
  sensitive   = true
}

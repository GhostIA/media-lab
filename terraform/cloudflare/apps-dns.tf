# App names under ghostia.dev that resolve to the VMs' Tailscale (100.x) addresses: reachable ONLY
# from the tailnet (Traefik on the VM terminates HTTPS with a *.ghostia.dev certificate). DNS only,
# never proxied: Cloudflare cannot reach 100.x, and nothing here is on the internet.
resource "cloudflare_dns_record" "tailnet_app" {
  for_each = var.tailnet_apps

  zone_id = var.zone_id
  name    = "${each.key}.ghostia.dev"
  type    = "A"
  content = each.value
  proxied = false
  ttl     = 300
  comment = "tailnet only (Tailscale IP), terraform/cloudflare"
}

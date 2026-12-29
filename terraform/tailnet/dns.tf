# Split DNS: tailnet devices resolve ghostia.dev through Cloudflare's resolvers directly. The app
# names (jellyfin/seerr/aurral/prometheus.ghostia.dev, terraform/cloudflare/apps-dns.tf) point to
# 100.x addresses, and the home router (192.168.8.1) drops DNS answers with private addresses
# (rebinding protection). Only ghostia.dev changes; other lookups keep their usual resolvers.
resource "tailscale_dns_split_nameservers" "ghostia_dev" {
  domain      = "ghostia.dev"
  nameservers = ["1.1.1.1", "1.0.0.1"]
}

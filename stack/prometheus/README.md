# Prometheus

Metrics on VM 202 `media-sec`: <http://192.168.8.202:9090> (no login on the LAN; a Keycloak login for remote access comes with the Tailscale UI change).

| | |
|---|---|
| Images | `prom/prometheus:v3.16.0`, `prom/node-exporter:v1.13.1` (pinned) |
| Targets | itself, and `node-exporter` (`:9100`, host network) on VM 200, 201 and 202 |
| Storage | `/opt/media-stack/config/prometheus`, kept 30 days or 5 GB, whichever comes first |
| Config | `stack/prometheus/prometheus.yml`; after a change, deploy and `docker restart prometheus` |

Check the targets: Status → Target health, or
`curl -s 'http://192.168.8.202:9090/api/v1/targets?state=active' | jq '.data.activeTargets[] | {scrapeUrl, health}'`.
NFS filesystems are not collected by node-exporter (a hung NFS server would hang the scrape).

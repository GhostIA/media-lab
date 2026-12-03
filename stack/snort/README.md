# Snort 3 (IDS)

Alert-only intrusion detection on VM 200 and VM 201: each instance watches its own VM's `eth0`
(including container traffic, which leaves through it). It never blocks anything. It does **not** see the
rest of the LAN: that would need port mirroring on the switch/router.

| | |
|---|---|
| Image | `ciscotalos/snort3` pinned by digest (Snort 3.10.0.0; the image has no version tags) |
| Rules | the image's Snort 3 community ruleset, `HOME_NET` = `192.168.8.0/24` |
| Network | `network_mode: host`, runs as root with `NET_ADMIN`/`NET_RAW` (packet capture) |
| Limits | 512 MiB RAM, 1 CPU |
| Alerts | one line per alert in `docker logs snort` (rotated: 3 × 10 MB) |

```sh
ssh media@192.168.8.200 'docker logs --tail 50 snort'
ssh media@192.168.8.201 'docker logs --tail 50 snort'
```

Torrent traffic on VM 200 triggers some community rules (P2P policy rules); that is expected noise.
Upgrade: pick a newer digest of `ciscotalos/snort3:latest`, update `compose.yaml`, deploy.

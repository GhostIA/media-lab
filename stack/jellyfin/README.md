# Jellyfin

Media server on VM 201 (`media-apps`, `192.168.8.201`, node intel-e50e6c). It reads `/data/media`
over NFS from VM 200, at the same `/data` path as everywhere else; its config and transcode cache stay
on VM 201's local disk.

| Item | Value |
|---|---|
| Image | `lscr.io/linuxserver/jellyfin:12.4ubu2604-ls60` (upstream Jellyfin v12.4 on Ubuntu 26.04, LSIO build 60) |
| Web UI | <http://192.168.8.201:8096> (own port; no proxy yet, ready for a later OIDC layer) |
| Health | `curl -fsS http://192.168.8.201:8096/health` returns `Healthy` |
| Discovery | `7359/udp` (lets LAN clients find the server) |
| Config | `${CONFIG_ROOT}/jellyfin` -> `/config` (cache in `/config/cache`, on the VM OS disk) |
| Media | `${DATA_ROOT}` -> `/data` (libraries under `/data/media`) |
| Secrets | none; the admin user is created in the first-run wizard (store its password in 1Password item `media-stack`, never in git) |

## Deploy

Normally through `stack/deploy.sh`. By hand on the VM:

```sh
cd /opt/media-stack/stack
docker compose -f compose.yaml -f jellyfin/compose.yaml up -d jellyfin
docker compose -f compose.yaml -f jellyfin/compose.yaml ps jellyfin   # running (healthy)
```

To upgrade, bump the pinned tag in `stack/jellyfin/compose.yaml` (check
<https://hub.docker.com/r/linuxserver/jellyfin/tags> for the newest `<version>ubu<ubuntu>-ls<n>` tag),
then `pull` and `up -d` again. Back up `${CONFIG_ROOT}/jellyfin` first (stop the container, the SQLite
databases are in `/config/data`).

## First-run wizard

Open <http://192.168.8.201:8096>; the wizard starts automatically.

1. **Language**: English (or your preference).
2. **User**: create the admin account. Save the password in 1Password (`media-stack` item, vault
   `xmjfgnsondcvlqa6bovelwdztm`, field e.g. `jellyfin-admin-password`).
3. **Media libraries**: add these four (each with one folder):

   | Library name | Content type | Folder |
   |---|---|---|
   | Movies | Movies | `/data/media/movies` |
   | Shows | Shows | `/data/media/tv` |
   | Anime | Shows | `/data/media/anime` |
   | Music | Music | `/data/media/music` |

   Defaults are fine. For **Anime**, optionally enable the AniDB/AniList metadata plugins later
   (Dashboard -> Plugins -> Catalog) and move them above TheTVDB/TMDb in the library's metadata
   fetcher order. Leave "Enable real time monitoring" on: Sonarr/Radarr/Lidarr hardlink files into
   these folders and Jellyfin picks them up.
4. **Metadata language / country**: as preferred (e.g. English / United States).
5. **Remote access**: keep "Allow remote connections" on (needed for LAN clients). Leave
   automatic port mapping (UPnP) **off**; external access will go through the future OIDC proxy.
6. Finish and log in.

After the wizard:

- Dashboard -> Playback -> Transcoding: **Intel QuickSync (QSV)** with the codecs listed below. The transcode path defaults to `/config/cache/transcodes`, which is correct.
- Dashboard -> Networking: when a reverse proxy is added later, put its IP in "Known proxies" and set
  the base URL there if it serves Jellyfin on a sub-path. Nothing to change now.
- Optional: in Sonarr/Radarr/Lidarr add a "Jellyfin / Emby" connection (Settings -> Connect) with an
  API key from Dashboard -> API Keys (store the key in 1Password) so libraries refresh on import.

## Transcoding: Intel Quick Sync

VM 201 runs on intel-e50e6c and owns its UHD 630 (full passthrough, PVE PCI mapping `igpu`,
`hostpci0: mapping=igpu,pcie=1`, see `terraform/vm201.tf`). PVE rebinds the iGPU from `i915` to
`vfio-pci` when the VM starts; no host kernel options were needed. The VM is pinned to that node
(no live migration).

- **Guest kernel:** `linux-image-amd64`. Debian's `linux-image-cloud-amd64` has no `i915`, so `/dev/dri`
  disappears if the VM ever boots it. `playbooks/media-host.yml` does the swap
  (`media_host_full_kernel: true`, reboots the VM if a cloud kernel is still installed).
- **Container:** `/dev/dri` plus the VM's render gid (991) in `compose.yaml`.
- **Dashboard -> Playback -> Transcoding:** QSV; decode H264, HEVC, HEVC 10bit, MPEG2, VC1, VP8, VP9,
  VP9 10bit; hardware encoding and HEVC encoding on. Keep **AV1 encoding, AV1 decoding and HEVC RExt
  off**: the UHD 630 cannot do them and playback fails (`FFmpeg exited with code ...`).
- **Check:** `docker exec jellyfin /usr/lib/jellyfin-ffmpeg/vainfo --display drm --device /dev/dri/renderD128`

`Device creation failed` in an `FFmpeg.Transcode-*.log` means QSV is on but the GPU is missing. Quick
workaround: set Hardware acceleration to None (software does about 4x realtime at 720p on 4 cores).

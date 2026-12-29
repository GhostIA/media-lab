# Runbook: *arr media stack

Operator guide for the media stack on the `media` Proxmox cluster: Jellyfin, Sonarr (TV + anime),
Radarr, Lidarr, Aurral, Prowlarr and qBittorrent in one Docker Compose project, split over two VMs:
VM 200 (data disk, downloaders, *arrs) and VM 201 (the apps that only read or request media).
How it was built: [arr-batch-kickstart.md](arr-batch-kickstart.md), then moved to Ansible + Terraform
([iac-batch-kickstart.md](iac-batch-kickstart.md)). Repo rules: [CLAUDE.md](../CLAUDE.md).
Playbook reference (prerequisites, inventory, every playbook and tag): [ansible/README.md](../ansible/README.md).

`ansible` / `ansible-playbook` commands run from `ansible/`, `terraform` from `terraform/`, everything
else from anywhere on the Mac.

## 1. Architecture

```
Mac (repo checkout, op CLI, gh)
 │  ssh media@192.168.8.200 / .201     ansible <node> -a '<cmd>'  (PVE nodes, from ansible/)
 │  ansible-playbook (ansible/)        terraform (terraform/, VM 200 + VM 201 definitions)
 ▼
VM 200 "media-stack"  (Debian 13, 192.168.8.200, home node intel-a163f8 / 192.168.8.123)
 ├─ data disk 3T (ext4 /data), NFS-exported to VM 201 only
 └─ compose project "media-stack", services of this VM only (media_stack_host_services)
     ├─ qbittorrent  :8080   radarr + sonarr downloads /data/torrents/{movies,tv,anime}
     ├─ qbittorrent-lidarr :8081  lidarr downloads    /data/torrents/music
     ├─ sonarr       :8989   TV + anime               /data  (torrents -> media, hardlinks)
     ├─ radarr       :7878   movies                   /data
     ├─ lidarr       :8686   music                    /data
     └─ cleanuparr   :11011  queue cleanup: stalled/failed/malware/orphaned downloads (qbittorrent + *arrs)

VM 201 "media-apps"   (Debian 13, 192.168.8.201, node intel-e50e6c / 192.168.8.218)
 ├─ /data = NFSv4.2 mount of 192.168.8.200:/data (same path everywhere; configs stay local, never NFS)
 └─ compose project "media-stack", services of this VM only
     ├─ jellyfin     :8096   media server            reads  /data/media
     ├─ aurral       :3001   music discovery/requests  /data  (library /data/media/aurral; Lidarr plugin -> 192.168.8.200:8686)
     ├─ prowlarr     :9696   indexers -> app sync to sonarr/radarr/lidarr at 192.168.8.200
     ├─ flaresolverr (8191, internal only)  Cloudflare solver, Prowlarr indexer proxy (tag flaresolverr)
     ├─ seerr        :5055   requests (Jellyfin login) -> radarr / sonarr at 192.168.8.200
     └─ snort, node-exporter :9100 (also on VM 200)  IDS alert-only on eth0 / metrics

VM 202 "media-sec"    (Debian 13, 192.168.8.202, node intel-91c45d, 2 vCPU / 3 GiB, terraform/vm202.tf)
 ├─ /data = read-only NFS mount of 192.168.8.200:/data (export is ro for this VM too)
 └─ compose project "media-stack", services of this VM only
     ├─ prometheus   :9090   metrics, scrapes node-exporter :9100 on VM 200/201/202
     ├─ clamav-scan          nightly 02:30 scan of /data, report only (stack/clamav-scan/README.md)
     ├─ keycloak  127.0.0.1:8080  identity provider; public ONLY as https://sso.ghostia.dev (stack/keycloak)
     ├─ keycloak-db          PostgreSQL for Keycloak (not published)
     ├─ cloudflared          Cloudflare Tunnel media-lab, outbound only (terraform/cloudflare)
     └─ oauth2-proxy :4180   prepared, not running (to be reworked for Keycloak)

Container names resolve only inside one VM (one Docker network per VM): across VMs use IP:port.

Both VMs: OS disk 32G (ext4 /); VM 200's data disk too. All on PVE storage "media-ec" (RBD)
  └─ Ceph EC 2+1 pool media-ec-data (host failure domain), 4 OSDs on 1ecbc8, 177e78, 91c45d, d1babf
```

`/data` layout (TRaSH Guides). One filesystem, mounted at the same path `/data` in every container,
so an import is a hardlink (instant, no extra space) instead of a copy:

```
/data
├── torrents/{movies,tv,anime,music}   qBittorrent categories write here (seeding stays here)
└── media/{movies,tv,anime,music}      *arr root folders; Jellyfin libraries read here
```

Owner `1000:1000` (`media`), dirs `2775`, containers run with `PUID=1000 PGID=1000 UMASK=002`.

## 2. VM facts

VM 201 `media-apps` (`terraform/vm201.tf`): node intel-e50e6c (iGPU passthrough), `192.168.8.201/24`, 4 vCPU / 3 GiB,
OS disk 32G only (no data disk), `/data` over NFS from VM 200, login `ssh media@192.168.8.201`; same
`/opt/media-stack/{stack,config}` layout. Runs Jellyfin, Aurral, Prowlarr, FlareSolverr, Seerr. VM 200:

| Item | Value |
|---|---|
| VMID / name | `200` / `media-stack` (defined in `terraform/`, `prevent_destroy`) |
| Node | intel-a163f8 (`192.168.8.123`), home node. HA (`terraform/ha.tf`) restarts it on intel-d1babf, then intel-1ecbc8 / intel-177e78, after a node failure (~2-4 min; memory-limited, see [terraform/README.md](../terraform/README.md#high-availability-hatf)) |
| OS | Debian 13 (trixie) cloud-init image, docker-ce + compose plugin |
| IP | `192.168.8.200/24`, gateway `192.168.8.1` (static, via cloud-init) |
| Sizing | 4 vCPU, 3.5 GiB RAM (5 GiB until the Jellyfin/Aurral/Seerr/Prowlarr/FlareSolverr move to VM 201) |
| Disks | OS 32G + data 3T (thin), both on `media-ec`; data disk is ext4 mounted at `/data`, NFS-exported to `192.168.8.201` |
| Login | `ssh media@192.168.8.200` (key `~/.ssh/id_ed25519.pub`; `media` is uid/gid 1000, in `docker` group) |
| Stack checkout | `/opt/media-stack/stack` (synced from `stack/` by `playbooks/media-stack.yml`, not a git clone) |
| App configs | `/opt/media-stack/config/<service>` |
| Media + downloads | `/data/{torrents,media}/{movies,tv,anime,music}` |
| Shared env | `stack/.env.example`: `PUID=1000 PGID=1000 UMASK=002 TZ=America/Chicago DATA_ROOT=/data CONFIG_ROOT=/opt/media-stack/config` |
| Secrets on VM | `/opt/media-stack/stack/<svc>/secrets.env` (mode 600, rendered from 1Password by `playbooks/media-stack.yml`, gitignored) |

## 3. Service URLs

LAN only, plain HTTP, one port per app (so an auth proxy can be put in front later, see section 10).

| Service | URL | Health check (from the Mac) | Expect |
|---|---|---|---|
| Jellyfin | http://192.168.8.201:8096 | `curl -fsS http://192.168.8.201:8096/health` | `Healthy` |
| Sonarr | http://192.168.8.200:8989 | `curl -fsS http://192.168.8.200:8989/ping` | `{"status":"OK"}` |
| Radarr | http://192.168.8.200:7878 | `curl -fsS http://192.168.8.200:7878/ping` | `{"status":"OK"}` |
| Lidarr | http://192.168.8.200:8686 | `curl -fsS http://192.168.8.200:8686/ping` | `{"status":"OK"}` |
| Aurral | http://192.168.8.201:3001 | `curl -fsS http://192.168.8.201:3001/api/health/live` | `{"status":"ok"}` |
| Prowlarr | http://192.168.8.201:9696 | `curl -fsS http://192.168.8.201:9696/ping` | `{"status":"OK"}` |
| Seerr | http://192.168.8.201:5055 | `curl -fsS http://192.168.8.201:5055/api/v1/status` | JSON with `"version"` |
| Cleanuparr | http://192.168.8.200:11011 | `curl -fsS -o /dev/null -w '%{http_code}\n' http://192.168.8.200:11011/health` | `200` |
| qBittorrent | http://192.168.8.200:8080 | `curl -fsS -o /dev/null -w '%{http_code}\n' http://192.168.8.200:8080/` | `200` |
| qBittorrent (Lidarr) | http://192.168.8.200:8081 | `curl -fsS -o /dev/null -w '%{http_code}\n' http://192.168.8.200:8081/` | `200` |
| Prometheus | http://192.168.8.202:9090 | `curl -fsS http://192.168.8.202:9090/-/healthy` | `Prometheus Server is Healthy.` |
| node-exporter | http://192.168.8.20{0,1,2}:9100/metrics | `curl -fsS -o /dev/null -w '%{http_code}\n' http://192.168.8.200:9100/metrics` | `200` |
| Keycloak | https://sso.ghostia.dev (public; admin console https://sso.ghostia.dev/admin/ behind Cloudflare Access) | `curl -fsS https://sso.ghostia.dev/realms/lab/.well-known/openid-configuration` | JSON with `"issuer"` |
| Snort / ClamAV | no UI | `docker logs snort` (VM 200, 201), `docker logs clamav-scan` (VM 202) | see their READMEs |

Tailnet (HTTPS via Traefik on VMs 201/202, `stack/traefik`; the names resolve to Tailscale addresses only, so
they work on the tailnet and nowhere else; the LAN URLs above keep working without SSO):

| App | Tailnet URL | Login |
|---|---|---|
| Jellyfin | https://jellyfin.ghostia.dev | Jellyfin login, or Keycloak via the SSO plugin |
| Seerr | https://seerr.ghostia.dev | Seerr's own login, which uses Jellyfin accounts (no Keycloak, by choice) |
| Aurral | https://aurral.ghostia.dev | password, or Keycloak (native OIDC) |
| Prometheus | https://prometheus.ghostia.dev | Keycloak group `admins` (oauth2-proxy) |

`group:jellyfin-users` on the tailnet reach only port 443 of the media VMs. Tailnet devices resolve
`ghostia.dev` through split DNS (1.1.1.1, `terraform/tailnet/dns.tf`), because the home router drops answers
with 100.x addresses. While a device uses an exit node, split DNS is bypassed and the names do not resolve.

All at once:

```sh
for u in 200:8989/ping 200:7878/ping 200:8686/ping 200:11011/health 200:8080/ 200:8081/ \
         201:8096/health 201:9696/ping 201:5055/api/v1/status 201:3001/api/health/live 201:8191/; do
  printf '%-26s ' "$u"; curl -fsS -m 5 -o /dev/null -w '%{http_code}\n' "http://192.168.8.${u%%:*}:${u#*:}" || echo FAIL
done
```

Container state on each VM (each runs only its own services of the one `media-stack` project):

```sh
ssh media@192.168.8.200 'docker ps --format "{{.Names}} {{.Status}}"'
ssh media@192.168.8.201 'docker ps --format "{{.Names}} {{.Status}}"'
```

## 4. Bring-up from scratch

Prerequisites: [ansible/README.md](../ansible/README.md) section 1 (ansible-core, collections,
Terraform, `op whoami`), the cluster is up (`ansible-playbook playbooks/ceph.yml --tags status` is
`HEALTH_OK`; cluster bring-up is in ansible/README.md section 4), the Terraform API token exists
(`playbooks/pve-terraform-token.yml`), and `192.168.8.200` does not answer `ping` (nothing else holds the IP).

| # | Step | Command |
|---|---|---|
| 1 | Download the Debian 13 cloud image, create VM 200 (disks on `media-ec`, cloud-init user/IP/key), boot it | `cd terraform && terraform init && op run --env-file .env.op -- terraform apply` |
| 2 | Install Docker + rsync, format (only if blank, with explicit confirmation) and mount `/data`, create the `/data` tree and `/opt/media-stack` | `ansible-playbook playbooks/media-host.yml -e confirm_format=/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi1` (the flag is only needed for a new, blank data disk) |
| 3 | Check VM and `/data` | `ansible intel-a163f8 -a 'qm status 200'`, `ssh media@192.168.8.200 'df -h /data; ls /data/*'` |
| 4 | Create the 1Password item `media-stack` with generated API keys / password (only missing fields) | `ansible-playbook playbooks/secrets-init.yml` |
| 5 | Sync `stack/`, render `secrets.env`, `docker compose up` | `ansible-playbook playbooks/media-stack.yml` |
| 6 | qBittorrent passwords, save path, queue limits (10 downloads / 10 uploads / 15 active), categories `movies tv anime music` (`qbittorrent`) and `music` (`qbittorrent-lidarr`); Prowlarr app sync to Sonarr/Radarr/Lidarr + download client | `ansible-playbook playbooks/qbt-prowlarr-config.yml` |
| 7 | Root folders: Sonarr `/data/media/tv` + `/data/media/anime`, Radarr `/data/media/movies`, Lidarr `/data/media/music`; download client qBittorrent (`qbittorrent:8080`, user `admin`) in Sonarr (category `tv`) and Radarr (`movies`); `qBittorrent (Lidarr)` (`qbittorrent-lidarr:8081`) in Lidarr (`music`) | `ansible-playbook playbooks/arr-config.yml` |
| 8 | Jellyfin first-run wizard (below) | browser |
| 9 | Add indexers in Prowlarr (manual, below) | browser |

Every playbook is safe to rerun and must report `changed=0` on a converged host; run it with
`--check --diff` first. `media-stack.yml` only recreates containers whose definition changed, and
never runs `docker compose down` (a removed service must be taken down by hand).

Order matters for 5-7: the stack must be up before the API playbooks run, and the *arrs must be up
before Prowlarr syncs to them.

**Jellyfin first-run wizard** (http://192.168.8.201:8096):

1. Language, then create the admin user. Store it in 1Password yourself (it is not generated by
   `playbooks/secrets-init.yml`).
2. Add libraries:

   | Library | Content type | Folder |
   |---|---|---|
   | Movies | Movies | `/data/media/movies` |
   | Shows | Shows | `/data/media/tv` |
   | Anime | Shows | `/data/media/anime` |
   | Music | Music | `/data/media/music` |

3. Leave "Allow remote connections" on (needed for LAN clients), finish, sign in.

**Indexers in Prowlarr:** Indexers → Add Indexer → pick and test each one → Save. Then
Settings → Apps → Sync App Indexers (or wait for the automatic sync) and confirm they appear under
Settings → Indexers in Sonarr, Radarr and Lidarr. Indexer credentials stay in Prowlarr's config only;
if you want them in 1Password, store them there by hand.

## 5. First login per app

The *arrs start with `<APP>__AUTH__METHOD=Forms` and `<APP>__AUTH__REQUIRED=DisabledForLocalAddresses`,
so from the LAN they open without a login prompt. Set a user/password on first visit if the app asks
(Settings → General → Authentication); keep it in 1Password. API keys are fixed by
`<APP>__AUTH__APIKEY` from 1Password, so do not regenerate them in the UI (the env var wins on restart
and anything synced with the old key breaks).

Credentials live in 1Password item **`media-stack`** in vault **Lab** (`xmjfgnsondcvlqa6bovelwdztm`):

| Field | Used by |
|---|---|
| `sonarr_api_key` | Sonarr API, Prowlarr app sync |
| `radarr_api_key` | Radarr API, Prowlarr app sync |
| `lidarr_api_key` | Lidarr API, Prowlarr app sync |
| `prowlarr_api_key` | Prowlarr API |
| `aurral_api_key` | Aurral admin API key (`AURRAL_API_KEY`, 64 hex) |
| `qbittorrent_password` | qBittorrent web UI (user `admin`), Radarr/Sonarr/Prowlarr download client |
| `qbittorrent_lidarr_password` | qBittorrent (Lidarr) web UI on :8081 (user `admin`), Lidarr download client |

Read one value (prints it, so only in your own terminal):

```sh
op read "op://xmjfgnsondcvlqa6bovelwdztm/media-stack/sonarr_api_key"
```

Use one without printing it:

```sh
curl -fsS -H "X-Api-Key: $(op read 'op://xmjfgnsondcvlqa6bovelwdztm/media-stack/sonarr_api_key')" \
  http://192.168.8.200:8989/api/v3/system/status
```

| App | First login |
|---|---|
| Jellyfin | Admin user from the wizard (section 4) |
| Sonarr / Radarr / Lidarr / Prowlarr | No prompt from the LAN; API key in the field above |
| Aurral | Create the admin account in the browser on first start; Lidarr plugin setup in [stack/aurral/README.md](../stack/aurral/README.md) |
| qBittorrent | User `admin`, password `qbittorrent_password` (set by `playbooks/qbt-prowlarr-config.yml`) |

## 6. Sonarr: TV vs anime

One Sonarr instance, two root folders:

| | TV | Anime |
|---|---|---|
| Root folder | `/data/media/tv` | `/data/media/anime` |
| Series Type (when adding a series) | Standard | **Anime** (absolute episode numbers) |
| Quality profile | default HD profile | separate anime profile (e.g. `Anime`, dual-audio/fansub releases allowed) |
| qBittorrent category | `tv` → `/data/torrents/tv` | `anime` → `/data/torrents/anime` |
| Jellyfin library | Shows | Anime |

When adding an anime series: choose root folder `/data/media/anime`, Series Type **Anime** and the anime
profile. `playbooks/arr-config.yml` creates one Sonarr download client (qBittorrent, category `tv`), so
anime grabs also land in `/data/torrents/tv`; imports still go to `/data/media/anime` by root folder.
Optional, not automated: to keep anime torrents under the qBittorrent category `anime`, add a second
download client in Sonarr (Settings → Download Clients, qBittorrent, category `anime`, tag `anime`)
and give anime series the `anime` tag. A series
added to the wrong root folder can be moved with Series → Edit → Root Folder (Sonarr moves the files).

## 7. Backup and restore

What needs backing up: **app configs** (`/opt/media-stack/config`, small: databases, settings, Jellyfin
metadata). Secrets are in 1Password; the stack definition is in git. Media is re-downloadable and is
**not** backed up (see below).

**Option A: tar the configs** (consistent: stop the stack first, SQLite databases are open while running).

```sh
ssh media@192.168.8.200 'docker compose -p media-stack stop
  sudo tar -C /opt/media-stack -czf /tmp/media-config-$(date +%F).tgz config; rc=$?
  docker compose -p media-stack start            # always restart, even if tar failed
  ls -lh /tmp/media-config-*.tgz; exit $rc'
scp 'media@192.168.8.200:/tmp/media-config-*.tgz' ~/Backups/      # copy off the VM (off Ceph)
ssh media@192.168.8.200 'sudo rm -f /tmp/media-config-*.tgz'
```

Restore onto a fresh VM (after section 4 steps 1-4):

```sh
scp ~/Backups/media-config-YYYY-MM-DD.tgz media@192.168.8.200:/tmp/
ssh media@192.168.8.200 'set -e
  docker compose -p media-stack stop 2>/dev/null || true
  sudo tar -C /opt/media-stack -xzf /tmp/media-config-YYYY-MM-DD.tgz
  sudo chown -R 1000:1000 /opt/media-stack/config'
cd ansible && ansible-playbook playbooks/media-stack.yml
```

API keys come back from 1Password via the env vars, so the restored configs and the keys match.

**Option B: `vzdump` of VM 200 without the data disk.** Exclude the 3T disk from backups in
Terraform, not with `qm set` (Terraform owns VM 200's config and would revert a manual change): set
`backup = false` on the data disk in `terraform/`, then `terraform plan` must show only an in-place
update of VM 200 (never a replace), and apply. Then (from `ansible/`):

```sh
ansible intel-a163f8 -m ansible.builtin.shell -a 'qm config 200 | grep -E "^(scsi|virtio|sata)[0-9]"'   # data disk shows backup=0
ansible intel-a163f8 -a 'vzdump 200 --mode snapshot --compress zstd --storage <backup-storage>'
```

`media-ec` only holds `images,rootdir`, so `<backup-storage>` must be a storage with `backup`
content that is **not** on the same Ceph pool (e.g. a PBS or an NFS share off-cluster). None exists
yet: until one does, use option A. Restore: `qmrestore <archive> 200 --storage media-ec`, then
re-attach or recreate the data disk.

**What media loss means on EC 2+1.** The data disk is RBD on the EC 2+1 pool `media-ec-data`: each
object is 2 data + 1 parity chunk on 3 different hosts.

| Event | Result |
|---|---|
| One OSD host down / one OSD dead | No data loss; Ceph rebuilds onto the remaining OSDs. With `min_size 2` I/O keeps running, but with **no redundancy left** until recovery finishes |
| Second OSD/host failure before recovery completes | PGs on both lose data: the RBD image (and the ext4 on it) is damaged; treat `/data` as lost |
| Only 4 OSD hosts | After one permanent loss, 3 hosts remain = exactly k+m, so the pool is still placeable but has no spare host |

Ceph redundancy is not a backup. If `/data` is lost: recreate the data disk (`terraform/`), rerun
`ansible-playbook playbooks/media-host.yml` for the filesystem and tree, restore configs, and let the *arrs re-search
(they still know every series/movie/album that was monitored: Wanted → Missing → Search All).

## 8. Upgrade procedure

Images are pinned (`lscr.io/linuxserver/<app>:<version>`), never `latest`.

1. Pick the new tag from the image's tags page / release notes (read breaking changes, especially
   database migrations).
2. Back up configs (section 7, option A). An *arr database migration cannot be undone by rolling the
   tag back.
3. Bump the tag in `stack/<svc>/compose.yaml` on a branch, open a PR, merge.
4. Deploy from `main` (compose recreates only the service whose tag changed):
   ```sh
   cd ansible && ansible-playbook playbooks/media-stack.yml --check --diff
   ansible-playbook playbooks/media-stack.yml
   ```
5. Verify: health check from section 3, `docker compose -p media-stack ps` shows it `running`
   (`healthy` where a healthcheck exists), and the app's System → Status shows the new version.
6. Rollback: revert the tag commit, rerun `playbooks/media-stack.yml`. If the new version migrated the database,
   also restore `/opt/media-stack/config/<svc>` from the backup taken in step 2 (stop the service first).

VM OS updates: `ssh media@192.168.8.200 'sudo apt-get update && sudo apt-get -y upgrade'`; reboot if
the kernel changed (containers come back by their restart policy).

## 9. Troubleshooting

| Symptom | Check / fix |
|---|---|
| Imports copy instead of hardlink (slow, double space) | Source and target must be on the same filesystem under the single `/data` mount, with the same path in qBittorrent and the *arrs. No per-folder mounts like `/downloads` or `/tv`. Test: `ssh media@192.168.8.200 'touch /data/torrents/tv/t && ln /data/torrents/tv/t /data/media/tv/t && stat -c %i /data/torrents/tv/t /data/media/tv/t; rm -f /data/torrents/tv/t /data/media/tv/t'` (same inode twice) |
| *arr "Access denied" / "folder not writable" | Everything is owned by `1000:1000`, dirs `2775`, `PUID=1000 PGID=1000 UMASK=002`. Fix: `ssh media@192.168.8.200 'sudo chown -R 1000:1000 /data /opt/media-stack/config && sudo find /data -type d -exec chmod 2775 {} +'` |
| Container restarting | `ssh media@192.168.8.<200|201> 'docker logs --tail 100 <svc>'` (on the VM that runs it) |
| Jellyfin/Aurral hang on media, `/data` on VM 201 blocks | NFS from VM 200. `ssh media@192.168.8.200 'sudo dmesg | grep nfsd; cat /proc/fs/nfsd/max_block_size'`: `RPC fragment too large` means nfsd's max block shrank below the client's mount (happens when VM 200's RAM changes); the `media_host` role pins it to 1 MiB (`media_host_nfs_max_block_size`), rerun `playbooks/media-host.yml --limit media-stack`. Right after nfsd starts, writes wait out a 90 s NFSv4 grace period |
| A service on VM 201 can't reach one on VM 200 (or back) | Container names resolve only within one VM. Use `192.168.8.200:<port>` / `192.168.8.201:<port>` for anything that crosses VMs |
| Deploy fails at secrets | `op whoami`; check the field exists in item `media-stack`; rerun `ansible-playbook playbooks/secrets-init.yml` (only adds missing fields) |
| *arr can't reach qBittorrent / Prowlarr sync fails | Rerun `ansible-playbook playbooks/qbt-prowlarr-config.yml`, then check the *arr's download client (Settings → Download Clients → Test) |
| `/data` slow or I/O errors | Ceph health: `ansible-playbook playbooks/ceph.yml --tags status` (expect `HEALTH_OK`, 4 OSDs up/in) |
| VM won't start | `ansible intel-a163f8 -a 'qm status 200'`, then `ansible intel-a163f8 -a 'qm start 200'`; Ceph must have quorum (3 MONs) |
| Node drops off the network, loses quorum, everything on it goes down | Look for `e1000e ... Detected Hardware Unit Hang` in the previous boot: `ansible <node> -m shell -a 'journalctl -k -b -1 \| grep -c "Hardware Unit Hang"'` (intel-a163f8 logged 238 on 2026-11-21). Fix: TSO/GSO off, `ansible-playbook playbooks/pve-nic.yml` (add the NIC to `pve_nic_offload_off` in `inventory/hosts.yml`); check with `ethtool -k <nic> \| grep segmentation` |
\| Playbook run reports `changed` on a working host | Do not "fix" the host: run with `--check --diff`, read the diff, fix the role |

**osd.1 pending sectors.** osd.1 (Seagate 4TB HDD on intel-177e78, serial `W8002A8K`) had 48 pending
sectors when it was added. Check it regularly; a rising count means replace the disk before it fails:

```sh
ansible intel-177e78 -m ansible.builtin.shell -a 'smartctl -A $(lsblk -dnpo NAME,SERIAL | awk "\$2==\"W8002A8K\"{print \$1}") | grep -Ei "pending|realloc|uncorrect"'
ansible-playbook playbooks/ceph.yml --tags status
```

## 10. Follow-ups

| Item | Notes |
|---|---|
| Jellyfin HW transcoding | Done 2026-12-02: VM 201 has the UHD 630 of intel-e50e6c (PCI mapping `igpu`), Jellyfin uses QSV. See [stack/jellyfin/README.md](../stack/jellyfin/README.md) |
| OIDC reverse proxy | Started 2026-12-03: oauth2-proxy for Prometheus on VM 202 (inactive). Plan changed to Keycloak (follow-up PR) ([stack/oauth2-proxy/README.md](../stack/oauth2-proxy/README.md)). For the media apps: oauth2-proxy + Caddy or Traefik with Auth0 in front of each port; then bind the app ports to localhost / the proxy network only and switch the *arrs to `External` auth or keep Forms behind the proxy. Apps need no changes beyond that |
| EC `min_size` | Currently 2 on `media-ec-data`: stays writable with one host down but with zero margin. Decide between availability (2) and safety (3 = pause I/O until recovery) |
| VPN for qBittorrent | If wanted: route only the qBittorrent container through a VPN container (e.g. gluetun, `network_mode: service:gluetun`), move port 8080 to the VPN container, and update the *arr download client host. Preferred now that the lab is on Tailscale: a Tailscale sidecar (`tag:media` key, `mullvad` nodeAttr) with a Mullvad exit node. **Never the Vultr exit node** (DMCA notices get Vultr accounts suspended). See [terraform/tailnet/README.md](../terraform/tailnet/README.md) |
| Off-cluster backup storage | Add a PBS or NFS backup target so section 7 option B can run on a schedule |

# ansible/: cluster and media stack as code

Ansible for the 5-node Proxmox cluster `media` (repos, cluster join, Ceph), the media-stack VM host
and the media stack on it; Terraform in [`../terraform/`](../terraform/) defines VM 200 itself.
Together they replace the old `pve-tools/*.sh` and `stack/*.sh` scripts.
Operator runbook: [docs/media-stack.md](../docs/media-stack.md). Design and contract:
[docs/iac-batch-kickstart.md](../docs/iac-batch-kickstart.md).

**Run everything from `ansible/`** (that is where `ansible.cfg` is picked up); Terraform runs from
`terraform/`.

## 1. Prerequisites (on the Mac)

| Need | Check / install |
|---|---|
| ansible-core ≥ 2.22 on Python ≤ 3.14 | `ansible --version`. Python 3.15 breaks ansible-core's dataclasses patch: pin the venv/pipx interpreter to 3.14 |
| Collections (pinned) | `ansible-galaxy collection install -r requirements.yml` |
| ansible-lint (for changes) | `ansible-lint --version` |
| Terraform ≥ 1.17 | `terraform version` |
| 1Password CLI with desktop integration | `op whoami` (lookups and `op run` resolve secrets at runtime) |
| SSH key `~/.ssh/id_ed25519` | Its `.pub` must be in root's `authorized_keys` on the nodes: run `playbooks/ssh-keys.yml` once (below). The VM's `media` user gets the same key from cloud-init |

Smoke test: `ansible all -m ansible.builtin.ping` (7 hosts: 5 nodes + `media-stack` + `media-apps`).

## 2. Inventory and shared vars

`inventory/hosts.yml`:

| Group | Hosts | Connection |
|---|---|---|
| `pve_nodes` | intel-1ecbc8 `192.168.8.234`, intel-a163f8 `.123`, intel-177e78 `.162`, intel-91c45d `.196`, intel-d1babf `.194` | `root`, key auth |
| `ceph_mons` | intel-1ecbc8, intel-a163f8, intel-177e78 (MON + MGR) | as `pve_nodes` |
| `ceph_osds` | OSD nodes, each with host var `ceph_osd_serials` (disk serials) | as `pve_nodes` |
| `media_vms` | `media-stack` `192.168.8.200` (VM 200: data disk, NFS server, downloaders and *arrs), `media-apps` `192.168.8.201` (VM 201: `/data` over NFS, Jellyfin/Aurral/Prowlarr/FlareSolverr/Seerr) | user `media`, `become: true`; per-host `media_stack_host_services`, `media_host_data_source`, `media_host_nfs_clients` |

Shared vars live in `inventory/group_vars/all.yml` (next to the inventory, so every playbook
loads them): `op_vault` (1Password vault Lab), LAN `192.168.8.0/24`
and gateway `.1`, `pve_api_node` (`192.168.8.234`), `ceph_pool` (`media-ec`), VM facts (VMID 200,
IP `.200`), stack paths (`/data`, `/opt/media-stack/{config,stack}`), PUID/PGID 1000, UMASK 002, TZ.

Ad-hoc commands replace `pvessh.sh`:

```sh
ansible intel-a163f8 -a 'qm status 200'                         # one node
ansible pve_nodes -a 'pveversion'                               # all nodes
ansible intel-a163f8 -m ansible.builtin.shell -a 'qm config 200 | grep ^scsi'   # pipes need shell
```

## 3. How to run

| Playbook | Hosts | Tags | What it changes | Old script |
|---|---|---|---|---|
| `playbooks/ssh-keys.yml` | `pve_nodes` (run_once) | | Adds `~/.ssh/id_ed25519.pub` to root's `/etc/pve/priv/authorized_keys` (cluster-wide file); password login stays as fallback | `pvessh.sh` / `askpass.sh` password login |
| `playbooks/pve-repos.yml` | `pve_nodes` | | No-subscription deb822 repos (PVE + Ceph tentacle), enterprise repos disabled, apt cache | `fix-repos.sh` |
| `playbooks/pve-nic.yml` | `pve_nodes` (hosts with `pve_nic_offload_off`) | | TSO/GSO off on the listed e1000e NICs (intel-a163f8, intel-91c45d: `eno1`): `ethtool -K` now, `post-up` line in `/etc/network/interfaces` for boot. No network restart. Workaround for "e1000e Detected Hardware Unit Hang" (2026-11-21: 238 hangs on intel-a163f8, node lost quorum) | (new) |
| `playbooks/tailscale.yml` | `pve_nodes` (serial 1), `media_vms` | | Tailscale from the official apt repo (deb822 `tailscale.sources`), `tailscaled` enabled, and `tailscale up` once with the group's tagged, pre-authorized key (`tag:pve` / `tag:media`, read with `terraform -chdir=../terraform/tailnet output -raw pve_auth_key` / `media_auth_key` on the Mac, no_log). Flags `--accept-dns=false --accept-routes=false`, hostname = inventory name, no exit node, no Tailscale SSH. Skips `up` when already logged in with the same tags; re-asserts the DNS/routes flags; **fails** on a host that uses an exit node without `tailscale_allow_exit_node: true` and LAN access. See [terraform/tailnet/README.md](../terraform/tailnet/README.md) | (new) |
| `playbooks/pve-snapshots.yml` | `pve_nodes` | | `/usr/local/sbin/pve-auto-snapshot` + `/etc/cron.d/pve-auto-snapshot`: daily 03:15 disk snapshot (`auto-YYYYMMDD-HHMM`) of VMs 200 and 201 on whichever node holds them, keeps the newest 7 `auto-*` (manual snapshots untouched); logs in `journalctl -t pve-auto-snapshot`. Same Ceph pool as the disks, so **not a backup** | (new) |
| `playbooks/inventory-report.yml` | `pve_nodes` | | Nothing (read-only readiness report) | `inventory.sh` |
| `playbooks/pve-cluster.yml` | `pve_nodes` | | Joins a node to cluster `media` via the PVE API; skipped when the node is already clustered | `join.sh` |
| `playbooks/ceph.yml` | `pve_nodes` / `ceph_mons` / `ceph_osds` | `install`, `init`, `mons`, `pool`, `status` (all run by default); `osds` (tagged `never`) | Ceph packages, `ceph.conf`, MON/MGR, EC 2+1 pool + PVE storage `media-ec`; `status` is read-only. `osds` zaps and creates OSDs: **destructive**, needs `--tags osds -e confirm_destroy=<serial>` | `ceph-setup.sh` |
| `playbooks/pve-terraform-token.yml` | `pve_api_node` (192.168.8.234) | | API user/token `terraform@pve!media` with a scoped role (VMs 200 and 201, their nodes, the storages); token secret stored in 1Password item `pve-terraform` | (new) |
| `terraform/` (not a playbook) | PVE API | | Debian 13 cloud image + VM 200 (`bpg/proxmox` 0.123.1), `prevent_destroy` | `vm-media-stack.sh image` / `create` / `start` |
| `playbooks/media-host.yml` | `media_vms` | | docker-ce + compose plugin, rsync, qemu-guest-agent, `/opt/media-stack`, docker requires `/data`. `media_host_data_source: disk` (VM 200): data disk (formatted **only if blank and confirmed** with `-e confirm_format=<disk>`), fstab mount, `/data` tree, NFS export to `media_host_nfs_clients`. `nfs` (VM 201): NFSv4.2 mount of VM 200's `/data` at the same path | `vm-media-stack.sh bootstrap` |
| `playbooks/secrets-init.yml` | `localhost` | | Creates 1Password item `media-stack` / adds missing fields only; never overwrites | `stack/secrets-init.sh` |
| `playbooks/media-stack.yml` | `media_vms` | | Syncs `stack/` to `/opt/media-stack/stack` on each VM, renders `<svc>/secrets.env` (0600) from 1Password for that VM's services, `docker compose up` of exactly that VM's `media_stack_host_services` (never `down`, never another VM's services) | `stack/deploy.sh` |
| `playbooks/arr-config.yml` | `localhost` → app APIs | | Root folders: Sonarr `/data/media/tv` + `/data/media/anime`, Radarr `/data/media/movies`, Lidarr `/data/media/music` (only adds missing); download client qBittorrent (`qbittorrent:8080`, user `admin`) with category Sonarr `tv`, Radarr `movies`; Lidarr gets its own `qBittorrent (Lidarr)` (`qbittorrent-lidarr:8081`, `music`) (adds, or fixes it when settings differ or its test fails) | `stack/{sonarr,radarr,lidarr}/configure.sh`, manual download-client setup |
| `playbooks/qbt-prowlarr-config.yml` | `localhost` → app APIs | | For each qBittorrent instance (`qbittorrent`, `qbittorrent-lidarr`): password, prefs/save path, queue limits, categories (`movies tv anime music` / `music`); Prowlarr apps (Sonarr, Radarr, Lidarr) + qBittorrent download client | `stack/{qbittorrent,prowlarr}/configure.sh` |

Usage pattern, every playbook:

```sh
cd ansible
ansible-playbook playbooks/<name>.yml --check --diff    # dry run first; review every diff
ansible-playbook playbooks/<name>.yml                   # apply
ansible-playbook playbooks/<name>.yml                   # rerun: must report changed=0
```

Limit to hosts with `-l <host>`, to phases with `--tags`. Each playbook's header comment documents
its variables.

Terraform (VM 200), see [terraform/README.md](../terraform/README.md):

```sh
cd terraform
terraform init
op run --env-file .env.op -- terraform plan     # must say "No changes" against the live VM
op run --env-file .env.op -- terraform apply
```

`.env.op` holds only `op://` references to the `pve-terraform` token; state is local
(`terraform.tfstate`, gitignored, no secrets): back it up after each apply. VM 200 has
`prevent_destroy`, so a plan that would replace it fails instead.

## 4. Bring-up order from scratch

| # | Step | Command (from `ansible/` unless noted) |
|---|---|---|
| 1 | Root SSH key on the nodes | `ansible-playbook playbooks/ssh-keys.yml` |
| 2 | Repos, NIC offload workaround, then readiness report | `ansible-playbook playbooks/pve-repos.yml`, `ansible-playbook playbooks/pve-nic.yml`, `ansible-playbook playbooks/inventory-report.yml` |
| 3 | Cluster join | `ansible-playbook playbooks/pve-cluster.yml` |
| 4 | Ceph install, config, MON/MGR | `ansible-playbook playbooks/ceph.yml --tags install,init,mons` |
| 5 | OSDs (destructive, per disk) | `ansible-playbook playbooks/ceph.yml --tags osds -l <node> -e confirm_destroy=<serial>` |
| 6 | EC pool + storage, check health | `ansible-playbook playbooks/ceph.yml --tags pool,status` |
| 7 | Terraform API token | `ansible-playbook playbooks/pve-terraform-token.yml` |
| 8 | VM 200 | `cd terraform && op run --env-file .env.op -- terraform apply` |
| 9 | VM host: docker, `/data` (new blank data disk: confirm the format) | `ansible-playbook playbooks/media-host.yml -e confirm_format=/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi1` |
| 10 | App secrets in 1Password | `ansible-playbook playbooks/secrets-init.yml` |
| 11 | Deploy the stack | `ansible-playbook playbooks/media-stack.yml` |
| 12 | qBittorrent + Prowlarr app sync | `ansible-playbook playbooks/qbt-prowlarr-config.yml` |
| 13 | *arr root folders + qBittorrent download client (needs the qBittorrent password from step 12) | `ansible-playbook playbooks/arr-config.yml` |
| 14 | Tailscale (optional; after the bootstrap and apply in [terraform/tailnet/README.md](../terraform/tailnet/README.md)) | `ansible-playbook playbooks/tailscale.yml` |

Then the manual steps in [docs/media-stack.md](../docs/media-stack.md) section 4 (Jellyfin wizard,
indexers). On the existing cluster steps 1-13 are converge runs: each must report `changed=0`,
and `terraform plan` must show no changes.

## 5. Converge expectation and safety rules

- The cluster and VM are live. A playbook run against them is expected to report **`changed=0`**;
  any change on a working setup is a bug in the role, not in the host. Always `--check --diff` first.
- `ceph.yml --tags osds` is the only path that touches OSD disks. It is tagged `never` and refuses
  without `-e confirm_destroy=<exact serial>`. Never run it against an existing OSD.
- `media-host.yml` formats the VM's data disk **only when `blkid` finds no signature at all and
  you pass `-e confirm_format=<disk>`** (the by-id path
  `/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi1` or the `/dev/sdX` it resolves to). A blank
  disk without it stops the play before anything is written. It never reformats `/data`.
- `media-stack.yml` never runs `docker compose down`; a removed service must be taken down by hand.
- Moving a service between VMs: change `media_stack_host_services` in the inventory, `docker stop
  <svc>` on the old VM, copy `/opt/media-stack/config/<svc>` with ownership kept (`tar --numeric-owner
  -p` over ssh), deploy with `--limit <new vm> -e '{"media_stack_services": ["<svc>"]}'`, then rename
  the old config dir to `<svc>.moved-YYYYMMDD`. Fix any URL that used the container name of a service
  on the other VM (container names resolve only inside one VM).
- Nothing here touches node boot disks or corosync config; `pve-cluster.yml` skips nodes that are
  already clustered.
- Terraform: never apply a plan that replaces or destroys VM 200.
- Tailscale: never set an exit node on a PVE node. Corosync, Ceph and NFS must stay on the LAN.
  A lab host opts in by setting the host var `tailscale_allow_exit_node: true` and running
  `tailscale set --exit-node=<name> --exit-node-allow-lan-access=true` (VMs only). Without the
  host var, `tailscale.yml` fails on that host.

## 6. Secrets

All secrets stay in 1Password vault **Lab** (`xmjfgnsondcvlqa6bovelwdztm`) and are resolved at
runtime (`community.general.onepassword` lookups, `op run`); tasks that touch them use `no_log`, and
resolved values only land on the target (mode 0600). Nothing secret is committed.

| 1Password item | Holds | Used by |
|---|---|---|
| `media-stack` | `sonarr_api_key`, `radarr_api_key`, `lidarr_api_key`, `prowlarr_api_key`, `aurral_api_key`, `qbittorrent_password`, `qbittorrent_lidarr_password` | `secrets-init.yml` (creates), `media-stack.yml`, `arr-config.yml`, `qbt-prowlarr-config.yml` |
| `pve-terraform` | token secret of `terraform@pve!media` | `pve-terraform-token.yml` (creates), `terraform/.env.op` |
| `tailscale-terraform` | Tailscale OAuth client (`client_id`, `client_secret`) and `policy_identities` (logins the policy names) | `terraform/tailnet/.env.op`. The lab auth keys are not in 1Password: `tailscale.yml` reads them from `terraform/tailnet`'s state (backup: document `media-lab-tailnet-tfstate`) |
| `Vultr` (vault `y2gzkuozzzojcdddk25gspbe3m`) | Vultr API key | `terraform/tailnet/.env.op` |
| one item per node (IDs were in `pve-tools/nodes.txt`) | root password | password fallback only (e.g. before `ssh-keys.yml` has run) |

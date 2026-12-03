# ClamAV

Virus scanning of `/data`, on VM 202 `media-sec`. Two services:

| Service | What it does |
|---|---|
| `clamav` | `clamd` + `freshclam` (signature updates every 2 h; database in `/opt/media-stack/config/clamav`). RAM limit 2 GiB (~1.1 GiB in use); `ConcurrentDatabaseReload no` so a signature reload does not double it |
| `clamav-scan` | `clamdscan /data` at start and every 24 h, through clamd's socket |

**Report only.** `/data` is read-only on VM 202 twice over (NFS export `ro` on VM 200 and `ro` mount),
so nothing is deleted or quarantined. Files over clamd's `MaxFileSize` (100 MB) are skipped, which in
practice means the videos and audio; it catches executables, archives, documents, scripts. A full pass
took 7 minutes on 2026-12-03.

```sh
ssh media@192.168.8.202 'docker logs clamav-scan | grep -E "FOUND|scan (started|finished)"'
```

Exit 0 = clean, 1 = something was `FOUND` (file and signature are on the line), 2 = an error.
Cleanuparr's malware blocker on VM 200 already stops the common fake-file torrents before download.

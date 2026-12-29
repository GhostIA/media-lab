# ClamAV (nightly scan)

Virus scanning of `/data` on VM 202 `media-sec`, once a night at **02:30** (`SCAN_AT` in
`compose.yaml`). One container, `clamav-scan`, that sleeps between runs. Each run:

1. `freshclam` updates the signatures in `/opt/media-stack/config/clamav`;
2. a standalone `clamscan` loads them (~1.1 GiB RAM, limit 1.5 GiB), scans `/data` and exits, which
   frees the memory.

There is no always-on `clamd`: before 2026-12-29 it held ~1 GiB all day, which VM 202 (3 GiB) now
needs for Keycloak.

**Report only.** `/data` is read-only on VM 202 twice over (NFS export `ro` on VM 200 and `ro` mount),
so nothing is deleted or quarantined. Files over 100 MB are skipped, which in practice means the videos
and audio; it catches executables, archives, documents, scripts. A full pass took 7 minutes on 2026-12-03.

```sh
ssh media@192.168.8.202 'docker logs clamav-scan | grep -E "FOUND|scan (started|finished)|next scan"'
ssh media@192.168.8.202 'docker exec clamav-scan sh /scan/scan.sh --once'   # scan now
```

Exit 0 = clean, 1 = something was `FOUND` (file and signature are on the line), 2 = an error.
Cleanuparr's malware blocker on VM 200 already stops the common fake-file torrents before download.

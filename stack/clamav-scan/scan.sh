#!/bin/sh
# Nightly virus scan of /data at SCAN_AT (default 02:30, container TZ). Each run: freshclam updates the
# signatures, then a standalone clamscan loads them itself (~1.1 GiB) and frees that memory when it
# exits. No clamd runs between scans. /data is read-only: report only, nothing is moved or deleted.
#   sh /scan/scan.sh          loop (the container's entrypoint)
#   sh /scan/scan.sh --once   one update + scan now (docker exec clamav-scan sh /scan/scan.sh --once)
SCAN_AT=${SCAN_AT:-02:30}
DB=/var/lib/clamav
log() { echo "$(date '+%F %T') $*"; }

scan() {
  # freshclam drops to user clamav; a fresh config dir is created root-owned by Docker
  chown -R clamav:clamav "$DB"
  log "freshclam"
  freshclam --stdout --datadir="$DB" || log "freshclam failed (exit $?), scanning with the current signatures"
  log "scan of /data started"
  # Files over 100M (in practice video and audio) are skipped; lost+found is root-only over NFS.
  clamscan --database="$DB" --recursive --infected --stdout \
    --exclude-dir='^/data/lost\+found' --max-filesize=100M --max-scansize=400M /data
  rc=$?
  log "scan finished: exit $rc (0 clean, 1 infected found, 2 error)"
}

if [ "${1:-}" = "--once" ]; then
  scan
  exit 0
fi

while :; do
  now=$(date +%s)
  next=$(date -d "today $SCAN_AT" +%s)
  [ "$next" -gt "$now" ] || next=$(date -d "tomorrow $SCAN_AT" +%s)
  log "next scan at $(date -d "@$next" '+%F %T')"
  sleep $((next - now))
  scan
done

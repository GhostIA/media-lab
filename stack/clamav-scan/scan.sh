#!/bin/sh
# Scan /data at container start, then every 24 h. clamd opens the files itself (the path goes over
# the socket). Files over clamd's MaxFileSize (100M) are skipped: in practice the video and audio.
while :; do
  echo "$(date '+%F %T') scan of /data started"
  clamdscan --infected --stdout /data
  rc=$?
  echo "$(date '+%F %T') scan finished: exit $rc (0 clean, 1 infected found, 2 error)"
  sleep 86400
done

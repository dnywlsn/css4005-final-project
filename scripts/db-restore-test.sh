#!/bin/bash
# Restore test: restore the newest logical backup from Cloud Storage into a NEW database and count the rows.
# Run on the DB primary (gcloud compute ssh <db-primary-name> --zone <zone> --tunnel-through-iap), then "sudo -i".
# The time it prints must be below the RTO (30 minutes).
set -euo pipefail
export PATH=$PATH:/snap/bin
BUCKET=${1:?usage: db-restore-test.sh <bucket-name>}

START=$(date +%s)
URL=$(gcloud storage ls "gs://$BUCKET/backups/" | sort | tail -1)
echo "newest backup: $URL"
gcloud storage cp "$URL" /tmp/restore.sql.gz

mysql -e "DROP DATABASE IF EXISTS campus_restore; CREATE DATABASE campus_restore;"
# the dump is made with --databases campus, so we rename the database in the dump
gunzip -c /tmp/restore.sql.gz | sed 's/`campus`/`campus_restore`/g' | mysql
echo "rows in items (restored):"; mysql -N -e "SELECT COUNT(*) FROM campus_restore.items;"
echo "rows in items (live):    "; mysql -N -e "SELECT COUNT(*) FROM campus.items;"
mysql -e "DROP DATABASE campus_restore;"
rm -f /tmp/restore.sql.gz
echo "restore took $(( $(date +%s) - START )) seconds (RTO limit: 1800 seconds)"

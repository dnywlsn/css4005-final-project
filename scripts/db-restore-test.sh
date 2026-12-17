#!/bin/bash
# Restore test: restore the newest logical backup from S3 into a NEW database and count the rows.
# Run on the DB primary (aws ssm start-session --target <db-primary-id>), then "sudo -i".
# The time it prints must be below the RTO (30 minutes).
set -euo pipefail
export PATH=$PATH:/snap/bin
BUCKET=${1:?usage: db-restore-test.sh <bucket-name> <region>}
REGION=${2:?usage: db-restore-test.sh <bucket-name> <region>}

START=$(date +%s)
KEY=$(aws s3 ls "s3://$BUCKET/backups/" --region "$REGION" | sort | tail -1 | awk '{print $4}')
echo "newest backup: $KEY"
aws s3 cp "s3://$BUCKET/backups/$KEY" /tmp/restore.sql.gz --region "$REGION"

mysql -e "DROP DATABASE IF EXISTS campus_restore; CREATE DATABASE campus_restore;"
# the dump is made with --databases campus, so we rename the database in the dump
gunzip -c /tmp/restore.sql.gz | sed 's/`campus`/`campus_restore`/g' | mysql
echo "rows in items (restored):"; mysql -N -e "SELECT COUNT(*) FROM campus_restore.items;"
echo "rows in items (live):    "; mysql -N -e "SELECT COUNT(*) FROM campus.items;"
mysql -e "DROP DATABASE campus_restore;"
rm -f /tmp/restore.sql.gz
echo "restore took $(( $(date +%s) - START )) seconds (RTO limit: 1800 seconds)"

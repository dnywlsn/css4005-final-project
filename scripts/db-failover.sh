#!/bin/bash
# Failover drill, step 2 and 3.
# Step 1 (by hand): stop the primary:  gcloud compute instances stop <db-primary-name> --zone <zone>
# Step 2 (on the REPLICA, as root): promote it:     bash scripts/db-failover.sh promote
# Step 3 (on the k3s server node):  point the app to the new primary:
#                                    bash scripts/db-failover.sh repoint <replica-private-ip>
set -euo pipefail
export PATH=$PATH:/snap/bin:/usr/local/bin

case "${1:-}" in
  promote)
    mysql -e "STOP REPLICA; RESET REPLICA ALL;"
    mysql -e "SET PERSIST super_read_only = OFF; SET PERSIST read_only = OFF;"
    mysql -e "SELECT @@read_only AS read_only, @@super_read_only AS super_read_only;"
    echo "replica is now a primary: $(date -u +%T) UTC"
    ;;
  repoint)
    NEW=${2:?give the private ip of the promoted replica}
    export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
    NEWURL="mysql+pymysql://app_rw:\${DB_PASSWORD}@$NEW:3306/campus"
    kubectl -n campus patch configmap campus-app-config --type merge -p "{\"data\":{\"DB_URL\":\"$NEWURL\"}}"
    kubectl -n campus rollout restart deploy/campus-app
    kubectl -n campus rollout status deploy/campus-app --timeout=240s
    echo "app now uses $NEW: $(date -u +%T) UTC"
    ;;
  *)
    echo "usage: db-failover.sh promote | repoint <ip>"; exit 1 ;;
esac

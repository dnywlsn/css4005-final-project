#!/bin/bash
# DB failover drill for REPORT.md. Run in AWS CloudShell. Takes about 6 minutes. Output: /tmp/evidence4.txt
# It stops the MySQL primary, promotes the replica, points the app to it and measures the downtime.
export PATH=$PATH:~/bin
cd ~/css4005-final-project/terraform || exit 1
export TF_DATA_DIR=/tmp/tfdata
SERVER=$(terraform output -raw server_instance_id)
PRIMARY=$(terraform output -raw db_primary_instance_id)
REPLICA=$(terraform output -raw db_replica_instance_id)
ALB=$(terraform output -raw alb_dns_name)
cd ~/css4005-final-project
OUT=/tmp/evidence4.txt
: > $OUT

rs() {
  local B ID
  B=$(base64 -w0)
  ID=$(aws ssm send-command --instance-ids "$1" --document-name AWS-RunShellScript \
    --parameters commands="[\"echo $B | base64 -d | bash 2>&1\"]" --timeout-seconds 600 \
    --query Command.CommandId --output text)
  for i in $(seq 1 120); do
    sleep 4
    S=$(aws ssm get-command-invocation --command-id $ID --instance-id "$1" --query Status --output text)
    [ "$S" != "InProgress" ] && [ "$S" != "Pending" ] && break
  done
  aws ssm get-command-invocation --command-id $ID --instance-id "$1" --query StandardOutputContent --output text
}

{
echo "##### date: $(date -u)"
echo "--- rows on the replica before the drill"
rs $REPLICA <<'EOF'
export PATH=$PATH:/snap/bin
mysql -N -e "SELECT COUNT(*) FROM campus.items;"
EOF

# writer loop: one POST per second, logs time, HTTP code (201 = write worked)
( while true; do echo "$(date -u +%T) $(curl -sk -o /dev/null -m 4 -w '%{http_code}' -X POST https://$ALB/api/items -H 'content-type: application/json' -d '{"title":"failover test","description":"drill"}')"; sleep 1; done > /tmp/writes.txt ) &
LOOP=$!
sleep 10

T0=$(date -u +%T)
echo "STEP 1 stop the primary at $T0"
aws ec2 stop-instances --instance-ids $PRIMARY --query "StoppingInstances[0].CurrentState.Name" --output text
sleep 40

echo "STEP 2 promote the replica at $(date -u +%T)"
rs $REPLICA <<'EOF'
export PATH=$PATH:/snap/bin
mysql -e "STOP REPLICA; RESET REPLICA ALL;"
mysql -e "SET PERSIST super_read_only = OFF; SET PERSIST read_only = OFF;"
mysql -e "SELECT @@read_only AS read_only, @@super_read_only AS super_read_only;"
echo "replica is now a primary: $(date -u +%T) UTC"
EOF

echo "STEP 3 point the app to the replica at $(date -u +%T)"
rs $SERVER <<'EOF'
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
export PATH=$PATH:/usr/local/bin:/snap/bin
cd /opt/app-repo
bash scripts/db-failover.sh repoint 10.249.21.10
EOF
T3=$(date -u +%T)
echo "app repointed, finished at $T3"
sleep 15
kill $LOOP 2>/dev/null

echo "##### result"
echo "writes by code:"; awk '{print $2}' /tmp/writes.txt | sort | uniq -c
echo "first failed write: $(grep -v ' 201$' /tmp/writes.txt | head -1)"
echo "last failed write:  $(grep -v ' 201$' /tmp/writes.txt | tail -1)"
echo "last line:          $(tail -1 /tmp/writes.txt)"
OK=$(grep -c ' 201$' /tmp/writes.txt)
echo "successful writes during the drill: $OK"
echo "--- rows on the promoted replica after the drill"
rs $REPLICA <<'EOF'
export PATH=$PATH:/snap/bin
mysql -N -e "SELECT COUNT(*) FROM campus.items;"
mysql -N -e "SELECT COUNT(*) FROM campus.items WHERE title='failover test';"
EOF
curl -sk https://$ALB/readyz; echo
} 2>&1 | tee -a $OUT
echo; echo "DONE. File: $OUT"

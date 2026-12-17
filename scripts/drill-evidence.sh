#!/bin/bash
# Drills for REPORT.md: pod self-healing and node drain while the site is under a curl loop.
# Run in AWS CloudShell. Output: /tmp/evidence2.txt
export PATH=$PATH:~/bin
cd ~/css4005-final-project/terraform || exit 1
export TF_DATA_DIR=/tmp/tfdata
SERVER=$(terraform output -raw server_instance_id)
ALB=$(terraform output -raw alb_dns_name)
cd ~/css4005-final-project
OUT=/tmp/evidence2.txt
: > $OUT

rs() {
  local B ID
  B=$(base64 -w0)
  ID=$(aws ssm send-command --instance-ids "$1" --document-name AWS-RunShellScript \
    --parameters commands="[\"echo $B | base64 -d | bash 2>&1\"]" --timeout-seconds 600 \
    --query Command.CommandId --output text)
  for i in $(seq 1 60); do
    sleep 5
    S=$(aws ssm get-command-invocation --command-id $ID --instance-id "$1" --query Status --output text)
    [ "$S" != "InProgress" ] && [ "$S" != "Pending" ] && break
  done
  aws ssm get-command-invocation --command-id $ID --instance-id "$1" --query StandardOutputContent --output text
}

{
echo "##### date: $(date -u)"
# curl loop in the background: one request every 0.5 s, writes time + HTTP code
( while true; do echo "$(date -u +%T) $(curl -sk -o /dev/null -m 5 -w '%{http_code}' https://$ALB/readyz)"; sleep 0.5; done > /tmp/loop.txt ) &
LOOP=$!
sleep 5

echo "##### A. self-healing: delete one pod"
rs $SERVER <<'EOF'
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
export PATH=$PATH:/usr/local/bin
kubectl -n campus get pods -l app=campus-app -o wide
P=$(kubectl -n campus get pod -l app=campus-app -o name | head -1)
echo "deleting $P at $(date -u +%T)"
kubectl -n campus delete $P --wait=false
sleep 20
kubectl -n campus get pods -l app=campus-app -o wide
EOF

echo "##### B. node drain of zone b (agent-b)"
rs $SERVER <<'EOF'
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
export PATH=$PATH:/usr/local/bin
cd /opt/app-repo
echo "start $(date -u +%T)"
bash scripts/drill-node.sh ip-10-249-11-10
sleep 20
echo "--- pods after drain + 20 s"; kubectl -n campus get pods -o wide
kubectl -n campus describe pods -l app=campus-app | grep -A3 -i "FailedScheduling" | head -8
echo "--- uncordon"; kubectl uncordon ip-10-249-11-10
sleep 45
kubectl -n campus rollout restart deploy/campus-app >/dev/null
kubectl -n campus rollout status deploy/campus-app --timeout=180s
kubectl -n campus get pods -o wide
echo "end $(date -u +%T)"
EOF

kill $LOOP 2>/dev/null
echo "##### C. what the user saw during both drills (HTTP codes of the curl loop)"
echo "requests: $(wc -l < /tmp/loop.txt)"
echo "by code:"; awk '{print $2}' /tmp/loop.txt | sort | uniq -c
echo "non-200 lines:"; grep -v " 200$" /tmp/loop.txt | head -20
echo "first line: $(head -1 /tmp/loop.txt)   last line: $(tail -1 /tmp/loop.txt)"
} 2>&1 | tee -a $OUT
echo; echo "DONE. File: $OUT"

#!/bin/bash
# Load test + HPA for REPORT.md. Run in AWS CloudShell. Takes about 9 minutes. Output: /tmp/evidence3.txt
export PATH=$PATH:~/bin
cd ~/css4005-final-project/terraform || exit 1
export TF_DATA_DIR=/tmp/tfdata
SERVER=$(terraform output -raw server_instance_id)
ALB=$(terraform output -raw alb_dns_name)
cd ~/css4005-final-project
OUT=/tmp/evidence3.txt
: > $OUT
rm -f /tmp/codes.txt /tmp/hpa.txt

rs() {
  local B ID
  B=$(base64 -w0)
  ID=$(aws ssm send-command --instance-ids "$1" --document-name AWS-RunShellScript \
    --parameters commands="[\"echo $B | base64 -d | bash 2>&1\"]" --timeout-seconds 900 \
    --query Command.CommandId --output text)
  for i in $(seq 1 120); do
    sleep 5
    S=$(aws ssm get-command-invocation --command-id $ID --instance-id "$1" --query Status --output text)
    [ "$S" != "InProgress" ] && [ "$S" != "Pending" ] && break
  done
  aws ssm get-command-invocation --command-id $ID --instance-id "$1" --query StandardOutputContent --output text
}

gen() {
  local end=$((SECONDS+240))
  while [ $SECONDS -lt $end ]; do
    curl -sk -o /dev/null -m 10 -w '%{http_code} %{time_total}\n' -X POST https://$ALB/api/items \
      -H 'content-type: application/json' -d '{"title":"load team","description":"hackathon team"}'
    curl -sk -o /dev/null -m 10 -w '%{http_code} %{time_total}\n' "https://$ALB/api/items?limit=20"
  done
}

{
echo "##### date: $(date -u)"
# watcher on the k3s server: HPA, pods and CPU every 20 s for about 8 minutes
rs $SERVER > /tmp/hpa.txt <<'EOF' &
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
export PATH=$PATH:/usr/local/bin
for i in $(seq 1 24); do
  echo "== $(date -u +%T)"
  kubectl -n campus get hpa --no-headers
  kubectl -n campus get pods -l app=campus-app --no-headers | wc -l | sed 's/^/app pods: /'
  kubectl top pods -n campus -l app=campus-app --no-headers 2>/dev/null
  sleep 20
done
EOF
WATCH=$!
sleep 15
echo "load test starts $(date -u +%T): 40 parallel clients for 4 minutes (POST + GET)"
PIDS=""
for w in $(seq 1 40); do gen >> /tmp/codes.txt & PIDS="$PIDS $!"; done
wait $PIDS
echo "load test ends $(date -u +%T)"
echo "requests: $(wc -l < /tmp/codes.txt)"
echo "by code:"; awk '{print $1}' /tmp/codes.txt | sort | uniq -c
echo "latency (seconds), sorted p50 / p95 / max:"
awk '{print $2}' /tmp/codes.txt | sort -n | awk '{a[NR]=$1} END{printf "p50=%s p95=%s max=%s\n", a[int(NR*0.5)], a[int(NR*0.95)], a[NR]}'
wait $WATCH
echo "##### HPA and pods during and after the test"
cat /tmp/hpa.txt
echo "##### alarms now"
aws cloudwatch describe-alarms --alarm-name-prefix ci-aizhan-sagatova-4011 --query "MetricAlarms[].[AlarmName,StateValue]" --output text
} 2>&1 | tee -a $OUT
echo; echo "DONE. File: $OUT"

#!/bin/bash
# Collect evidence for REPORT.md. Run in AWS CloudShell. Output: /tmp/evidence1.txt
export PATH=$PATH:~/bin
cd ~/css4005-final-project/terraform || exit 1
export TF_DATA_DIR=/tmp/tfdata
SERVER=$(terraform output -raw server_instance_id)
PRIMARY=$(terraform output -raw db_primary_instance_id)
REPLICA=$(terraform output -raw db_replica_instance_id)
ALB=$(terraform output -raw alb_dns_name)
BUCKET=$(terraform output -raw bucket_name)
cd ~/css4005-final-project
OUT=/tmp/evidence1.txt
: > $OUT

# rs <instance> : run the script from stdin on the instance with SSM, print the output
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
echo "##### 1. app from outside"
curl -sk https://$ALB/healthz; echo; curl -sk https://$ALB/readyz; echo
curl -skI http://$ALB/ | head -3
echo "--- create 3 teams through the app"
for n in "Team Alpha:AI tutor for students" "Team Beta:Campus map app" "Team Gamma:Smart dorm laundry"; do
  curl -sk -X POST https://$ALB/api/items -H 'content-type: application/json' \
    -d "{\"title\":\"${n%%:*}\",\"description\":\"${n#*:}\"}"; echo
done
echo "--- password checker (weak and 16 chars no symbol)"
curl -sk https://$ALB/api/admin/check-password -H 'content-type: application/json' -d '{"password":"password123"}'; echo
curl -sk https://$ALB/api/admin/check-password -H 'content-type: application/json' -d '{"password":"Abcdefghijk12345"}'; echo

echo "##### 2. k3s server"
rs $SERVER <<'EOF'
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
export PATH=$PATH:/usr/local/bin:/snap/bin
echo "--- nodes"; kubectl get nodes -L topology.kubernetes.io/zone
echo "--- pods"; kubectl -n campus get pods -o wide
echo "--- hpa"; kubectl -n campus get hpa
echo "--- rollout history"; kubectl -n campus rollout history deploy/campus-app
echo "--- secrets inside a pod"
P=$(kubectl -n campus get pod -l app=campus-app -o name | head -1)
kubectl -n campus exec $P -- sh -c 'id; ls -l /secrets/'
echo "--- k3s service"; systemctl is-active k3s; ss -tulpn | head -15
echo "--- DB port from this node"
timeout 5 bash -c '</dev/tcp/10.249.20.10/3306' && echo "10.249.20.10:3306 reachable from the node"
echo "--- app_ro INSERT must fail, app_rw DROP must fail"
RO=$(aws ssm get-parameter --region us-east-1 --name /ci-aizhan-sagatova-4011/db/app_ro_password --with-decryption --query Parameter.Value --output text)
RW=$(aws ssm get-parameter --region us-east-1 --name /ci-aizhan-sagatova-4011/db/app_rw_password --with-decryption --query Parameter.Value --output text)
kubectl -n campus run mysqlcli1 --rm -i --restart=Never --image=mysql:8.0 --env MYSQL_PWD="$RO" -- mysql -h 10.249.20.10 -u app_ro -e "INSERT INTO campus.items(title) VALUES('x');" 2>&1 | grep -i "error"
kubectl -n campus run mysqlcli2 --rm -i --restart=Never --image=mysql:8.0 --env MYSQL_PWD="$RW" -- mysql -h 10.249.20.10 -u app_rw -e "DROP TABLE campus.items;" 2>&1 | grep -i "error"
EOF

echo "##### 3. MySQL primary"
rs $PRIMARY <<'EOF'
export PATH=$PATH:/snap/bin
echo "--- service and listen"; systemctl is-active mysql; ss -tlnp | grep 3306
echo "--- disks"; lsblk; df -h /var/lib/mysql
echo "--- server vars"; mysql -N -e "select @@server_id, @@gtid_mode, @@log_bin, @@read_only"
echo "--- users"; mysql -e "SELECT user,host FROM mysql.user WHERE user IN ('admin','app_rw','app_ro','repl')"
for u in $(mysql -N -e "SELECT CONCAT('\'',user,'\'@\'',host,'\'') FROM mysql.user WHERE user IN ('admin','app_rw','app_ro','repl')"); do mysql -e "SHOW GRANTS FOR $u" | grep -v "^Grants"; done
echo "--- password policy"
mysql -e "CREATE USER 'weak1'@'localhost' IDENTIFIED BY 'password123';" 2>&1
mysql -e "CREATE USER 'weak2'@'localhost' IDENTIFIED BY 'Abcdefghij1234';" 2>&1
mysql -e "CREATE USER 'ok'@'localhost' IDENTIFIED BY 'Abcdefghijk12345'; SELECT 'ok user created (16 chars, no symbol)';" 2>&1
mysql -e "DROP USER IF EXISTS 'ok'@'localhost';"
echo "--- backup now"; /usr/local/bin/mysql-backup.sh
cat /etc/cron.d/mysql-backup
aws s3 ls s3://ci-aizhan-sagatova-4011-files/backups/ --region us-east-1
echo "--- restore test"
START=$(date +%s)
KEY=$(aws s3 ls s3://ci-aizhan-sagatova-4011-files/backups/ --region us-east-1 | sort | tail -1 | awk '{print $4}')
echo "newest backup: $KEY"
aws s3 cp s3://ci-aizhan-sagatova-4011-files/backups/$KEY /tmp/restore.sql.gz --region us-east-1 --quiet
mysql -e "DROP DATABASE IF EXISTS campus_restore; CREATE DATABASE campus_restore;"
gunzip -c /tmp/restore.sql.gz | sed 's/`campus`/`campus_restore`/g' | mysql
echo "rows in items (restored):"; mysql -N -e "SELECT COUNT(*) FROM campus_restore.items;"
echo "rows in items (live):"; mysql -N -e "SELECT COUNT(*) FROM campus.items;"
mysql -e "DROP DATABASE campus_restore;"
rm -f /tmp/restore.sql.gz
echo "restore took $(( $(date +%s) - START )) seconds (RTO limit: 1800 seconds)"
EOF

echo "##### 4. MySQL replica"
rs $REPLICA <<'EOF'
export PATH=$PATH:/snap/bin
mysql -N -e "select @@server_id, @@gtid_mode, @@read_only, @@super_read_only"
mysql -E -e "SHOW REPLICA STATUS" | grep -E "Source_Host|Replica_IO_Running|Replica_SQL_Running|Seconds_Behind|Last_.*Error:"
echo "rows in items on the replica:"; mysql -N -e "SELECT COUNT(*) FROM campus.items;"
EOF

echo "##### 5. S3, ECR, alarms"
aws s3api get-bucket-versioning --bucket $BUCKET
aws s3api get-public-access-block --bucket $BUCKET --query PublicAccessBlockConfiguration
aws s3api get-bucket-encryption --bucket $BUCKET --query "ServerSideEncryptionConfiguration.Rules[0].ApplyServerSideEncryptionByDefault"
aws s3api get-bucket-lifecycle-configuration --bucket $BUCKET --query "Rules[].[ID,Status]" --output text
aws ecr describe-images --repository-name ci-aizhan-sagatova-4011-app --query "imageDetails[].[imageTags[0],imageScanStatus.status,imageScanFindingsSummary.findingSeverityCounts]" --output text
aws cloudwatch describe-alarms --alarm-name-prefix ci-aizhan-sagatova-4011 --query "MetricAlarms[].[AlarmName,StateValue]" --output text
aws ec2 describe-instances --filters "Name=tag:Project,Values=ci-aizhan-sagatova-4011" "Name=instance-state-name,Values=running" --query "Reservations[].Instances[].[Tags[?Key=='Name']|[0].Value,InstanceType,Placement.AvailabilityZone,PrivateIpAddress,PublicIpAddress,MetadataOptions.HttpTokens]" --output text
} 2>&1 | tee -a $OUT
echo; echo "DONE. File: $OUT"

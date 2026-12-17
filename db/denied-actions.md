# Evidence commands for the report (section 7)

Run them on the DB primary (aws ssm start-session --target <db-primary-id>, then `sudo -i`).
The passwords are in SSM Parameter Store: do not paste them into the report.

```bash
# weak password must be rejected by MySQL (min length 16)
mysql -e "CREATE USER 'weak1'@'localhost' IDENTIFIED BY 'password123';"          # ERROR 1819 (HY000): does not satisfy the current policy
mysql -e "CREATE USER 'weak2'@'localhost' IDENTIFIED BY 'Abcdefghij1234';"       # 14 chars -> rejected
mysql -e "CREATE USER 'ok'@'localhost' IDENTIFIED BY 'Abcdefghijk12345';"        # 16 chars, no symbol -> accepted
mysql -e "DROP USER 'ok'@'localhost';"

# denied action for app_ro (read only): INSERT must fail
APP_RO=$(aws ssm get-parameter --region eu-central-1 --name /ci-aizhan-sagatova-4011/db/app_ro_password --with-decryption --query Parameter.Value --output text)
mysql -u app_ro -p"$APP_RO" -h 10.249.20.10 -e "INSERT INTO campus.items(title) VALUES('x');"   # ERROR 1142: INSERT command denied

# denied action for app_rw: DROP must fail
APP_RW=$(aws ssm get-parameter --region eu-central-1 --name /ci-aizhan-sagatova-4011/db/app_rw_password --with-decryption --query Parameter.Value --output text)
mysql -u app_rw -p"$APP_RW" -h 10.249.20.10 -e "DROP TABLE campus.items;"                       # ERROR 1142: DROP command denied

# replication status (on the replica)
mysql -e "SHOW REPLICA STATUS\G" | grep -E "Replica_IO_Running|Replica_SQL_Running|Seconds_Behind_Source"
```

Note: the app_ro/app_rw users may connect only from the app subnets (10.249.10.% and 10.249.11.%),
so for these two commands run them from a k3s node (open a session to the server node instead).
App checker (weak password rejected):

```bash
curl -sk https://<alb-dns>/api/admin/check-password -H 'content-type: application/json' -d '{"password":"password123"}'
```

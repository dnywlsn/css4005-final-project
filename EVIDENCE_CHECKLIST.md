# Evidence checklist (what to capture for REPORT.md)

Do this only when the GCP trial credit ($300) is active. Region europe-west3. Resource names must show the prefix `ci-aizhan-sagatova-4011`.

## 0. Before the first apply
1. Account: Billing shows the $300 trial credit; Terraform creates the budget when `billing_account` is filled in.
2. Edit `terraform/terraform.tfvars`: `billing_account` and `app_owner` (your student ID). No CHANGE-ME may stay. `gcloud auth application-default login` first.
3. `cd terraform && terraform init && terraform validate && terraform plan` (screenshot of the plan summary).

## 1. Apply and screenshots
| # | What | Command or place | Report section |
|---|---|---|---|
| 1 | apply done, time | `time terraform apply` | 11 |
| 2 | VPC map, route tables, SG rules | console | 3 |
| 3 | DB port not reachable from outside | `nc -zv -w 5 10.249.20.10 3306` from a node (ok) and from laptop (fail) | 3 |
| 4 | nodes | IAP shell to the server (`gcloud compute ssh <server_name> --zone <zone> --tunnel-through-iap`): `sudo kubectl get nodes -L topology.kubernetes.io/zone` | 4 |
| 5 | pods in 2 zones | `sudo kubectl -n campus get pods -o wide` | 4 |
| 6 | first deploy | push to main, CI green (set the six repo variables from the Terraform outputs, see README) | 9 |
| 7 | site over HTTPS | open https://<lb_ip>, accept the warning | 5 |
| 8 | replication | on primary/replica: `sudo mysql -e "SHOW REPLICA STATUS\G"` | 7 |
| 9 | roles and denied actions | commands in `db/denied-actions.md` | 7 |
| 10 | backups, snapshots, lifecycle | `gcloud storage ls gs://<bucket>/backups/`, console snapshots, `gcloud storage buckets describe gs://<bucket> --format=json` (lifecycle, versioning) | 6, 7 |
| 11 | restore test | `bash scripts/db-restore-test.sh <bucket>` on the primary (note seconds) | 7 |
| 12 | failover drill | `scripts/db-failover.sh` (steps inside the file), note time | 7 |
| 13 | rolling update and rollback | change something, push, then `bash scripts/rollback.sh` | 4, 9 |
| 14 | node drain drill | `bash scripts/drill-node.sh <agent-b node name>` with a curl loop | 4, 13 |
| 15 | load test and HPA | `k6 run -e BASE_URL=https://<lb_ip> loadtest/k6.js` and `kubectl -n campus get hpa -w` | 5 |
| 16 | alarms | trigger one (load test), screenshot the email and OK | 12 |
| 17 | dashboard, Logs Insights query | console | 12 |
| 18 | CI red run | push a fake key on a branch, show gitleaks failing, then remove it | 9, 10 |
| 19 | cost | Cost Explorer and Pricing Calculator | 13 |
| 20 | destroy and teardown proof | `terraform destroy`, then screenshots of Compute Engine, disks, snapshots, Cloud NAT, load balancer, Cloud Storage, Artifact Registry | 13 |

## 2. Delete by hand after destroy
Snapshots created by the schedule (if any remain), and the project itself if you want to remove everything.

## 3. Finish
Fill in every **FILL IN** in REPORT.md, write section 14 in your own words, export REPORT.pdf, make the GitHub repository public, submit the link and the PDF.

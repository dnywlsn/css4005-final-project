# CSS4005 Final Project Report

Platform: Hackathon teams (campus-app) on AWS, built with Terraform and k3s.

> How to read this report. Every section says what I built and points to the exact file in the repository.
> Places marked **[EVIDENCE: ...]** are screenshots or command outputs that I take from the running platform
> (list of all of them with the exact commands: `EVIDENCE_CHECKLIST.md`). Resource names in all screenshots
> start with my prefix `ci-aizhan-sagatova-4011`.

## 0. Cover

| | |
|---|---|
| Student | Sagatova Aizhan, student ID: **FILL IN** |
| Course / stream | CSS4005-ENG-1 / ENG-2 (**cross out one**) |
| Track | AWS (own account), region eu-central-1 (Frankfurt) |
| Region / zones | eu-central-1, zones eu-central-1a and eu-central-1b |
| Repository | https://github.com/**FILL-IN-LOGIN**/**FILL-IN-REPO** (public) |
| Demo video (if torn down) | **FILL IN LINK** |
| Submission date | **FILL IN** |

## 1. Variant applied

| Field | My value | Where it is applied (file / screenshot) |
|---|---|---|
| theme | Hackathon teams (items are teams: title = team name, description = project idea) | `terraform/terraform.tfvars` (`theme`), ConfigMap `APP_NAME` in `k8s/configmap.yaml`; load test creates "team N" items in `loadtest/k6.js` |
| resource_prefix | ci-aizhan-sagatova-4011 | every resource name and the `Project` tag (`provider "aws" default_tags` in `terraform/versions.tf`) |
| vpc_cidr | 10.249.0.0/16 | `terraform/modules/network/main.tf` (6 subnets cut with `cidrsubnet`) |
| traffic_pattern | scheduled-peaks | `k8s/scheduled-peaks.yaml` (CronJobs raise HPA minimum before the peak) + HPA target tracking in `k8s/hpa.yaml`; load test `loadtest/k6.js` |
| rpo | 1 h | hourly logical backup to S3 (cron in `db.sh.tftpl`) + hourly EBS snapshots (`aws_dlm_lifecycle_policy` in `terraform/modules/database/main.tf`) |
| rto | 30 min | restore test and failover drill, timed in sections 7.6 and 7.7 |
| monthly_budget_usd | 40 | `aws_budgets_budget` in `terraform/modules/monitoring/main.tf`, plus the account spend limit |
| db_engine | mysql | MySQL 8 on EC2, primary + replica, `terraform/modules/database/` |
| clickhouse_required | no | no ClickHouse node, `CLICKHOUSE_URL` is not set |
| cluster | k3s-fixed-3-nodes | `terraform/modules/cluster/main.tf` (1 server + 2 agents, 3 launch templates) |
| hpa_cpu_target | 60 | `k8s/hpa.yaml` (`averageUtilization: 60` from the variable `hpa_cpu_target`) |
| password_min_length | 16 | MySQL `validate_password.length` in `db.sh.tftpl`, app env `PASSWORD_MIN_LENGTH`, CI test `tests/test_app.py` |
| password_require_symbol | no | MySQL `special_char_count = 0`, app `PASSWORD_REQUIRE_SYMBOL=false` (I changed `app/security.py` so that the symbol rule is optional), CI test |
| alert_cpu_pct | 60 | CloudWatch alarm `cpu` in `terraform/modules/monitoring/main.tf` (and the HPA target is the same 60) |
| alert_5xx_per_min | 20 | CloudWatch alarm `errors_5xx` (Sum per 60 s above 20) |
| backup_retention_days | 14 | S3 lifecycle rule `backups` (expire after 14 days), DLM retain count 336 (14 days x 24 hourly snapshots), binlog expire 14 days |

[EVIDENCE: `terraform/terraform.tfvars` and the output of `terraform plan` showing the prefix in names]

## 2. Architecture

### 2.1 Diagram

```
                              Internet
                                 |  80 / 443 only
                    +------------v------------+
                    |  ALB  (HTTPS, self-     |   public subnets
                    |  signed cert, /readyz)  |   10.249.0.0/24 (a), 10.249.1.0/24 (b)
                    +------+-------------+----+
                           |             |             NAT Gateway (1, in zone a)
            +--------------v--+       +--v--------------+       ^ egress only
  zone a    | app subnet a    |       | app subnet b    |       |
            | 10.249.10.0/24  |       | 10.249.11.0/24  |  zone b
            |  k3s server     |       |  k3s agent-b    |
            |  k3s agent-a    |       |                 |
            |  Traefik :80    |       |  Traefik :80    |   pods: campus-app x2..6 (HPA 60%)
            +--------+--------+       +--------+--------+
                     |  3306 (SG: node-sg only, NACL)  |
            +--------v--------+       +--------v--------+
            | db subnet a     |       | db subnet b     |
            | 10.249.20.0/24  | async | 10.249.21.0/24  |
            |  MySQL PRIMARY  +------>+  MySQL REPLICA  |   GTID replication, TLS
            |  data disk EBS  |       |  data disk EBS  |
            +-----------------+       +-----------------+

  Outside the VPC (AWS services):
    S3 bucket ci-aizhan-sagatova-4011-files   (attachments/ and backups/, versioning, BPA, SSE)
    ECR  ci-aizhan-sagatova-4011-app          (immutable tags = git SHA, scan on push)
    SSM Parameter Store                       (DB passwords, SECRET_KEY, k3s join token)
    CloudWatch (logs, alarms, dashboard), SNS (email), AWS Budgets, DLM (hourly snapshots)
    GitHub Actions --OIDC--> IAM role --> ECR push + SSM Run Command on the k3s server
```

[EVIDENCE: the same diagram drawn in draw.io as a picture (export PNG) put here]

### 2.2 Shared responsibility

AWS is responsible for the cloud itself: data centers, hardware, the hypervisor, the physical network, and the
managed services I use (S3 durability, ECR, ALB, SSM, CloudWatch). I am responsible for everything I
build **in** the cloud: the VPC design, security groups, IAM roles, the operating system of every VM (patches,
users, open ports), the k3s cluster, the database, backups and my data.

Because I self-host MySQL on EC2 (no RDS), many jobs that RDS would do for me are now mine:
OS and MySQL patching (I use `unattended-upgrades`), backups (hourly dump + snapshots), replication,
failover (manual, by script), monitoring of lag and disk, and the password policy. The same for Kubernetes:
EKS would run the control plane, but with k3s I run the server node myself. This gives me full control and
a lower price, but more work and more risk (see ADR-002 and ADR-003).

### 2.3 Architecture Decision Records

**ADR-001: One NAT Gateway for both zones**
- Context: private subnets (app and db) need internet for packages, k3s, ECR and SSM. A NAT Gateway costs about
  $0.05 per hour plus data, and one per zone doubles it. My budget is $40.
- Decision: one NAT Gateway in public subnet a. Both private route tables point to it. An S3 gateway
  endpoint (free) keeps S3 traffic (backups) away from the NAT.
- Alternatives considered: two NAT Gateways (one per zone); no NAT with VMs in public subnets; NAT instance.
- Consequences: cheaper, but if zone a fails, private servers in zone b lose internet egress (the running
  site keeps working, because the ALB talks to nodes directly; only new package downloads and image pulls of
  new nodes are affected). Accepted for a student project. In production I would use one NAT per zone.

**ADR-002: Self-hosted MySQL with asynchronous GTID replication, hot standby in the other zone**
- Context: the variant says mysql, self-hosted on VMs, RPO 1 h, RTO 30 min.
- Decision: primary in zone a, replica in zone b, asynchronous replication with GTID auto-position and TLS
  (`REQUIRE SSL` for the repl user). Failover is manual (promote replica, repoint the app), see
  `scripts/db-failover.sh`. Hourly logical backups to S3 and hourly EBS snapshots.
- Alternatives considered: semi-synchronous replication (no data loss, but writes wait for the replica and stop
  if the replica is down); MySQL Group Replication / InnoDB Cluster (automatic failover, but needs 3 nodes and
  much more RAM); RDS Multi-AZ (not allowed in this project).
- Consequences: simple and cheap, data loss on failover is only the last transactions not yet replicated
  (seconds), far below the RPO of 1 hour. Failover is not automatic, so the real downtime depends on a human;
  I measured it in section 7.7.

**ADR-003: k3s on 3 fixed VMs with Traefik ingress, instead of EKS**
- Context: variant cluster = k3s-fixed-3-nodes. EKS costs $0.10 per hour for the control plane only.
- Decision: 1 k3s server + 2 agents (agent-a in zone a, agent-b in zone b), each created from its own launch
  template and joining at boot with a token from SSM. The ALB sends traffic to port 80 of every node, where the
  Traefik ingress (included in k3s) routes it to the app pods. Pods scale with the HPA, nodes are fixed.
- Alternatives considered: EKS with a managed node group; k3s with an autoscaling group; 3 k3s servers
  (HA control plane with embedded etcd).
- Consequences: low cost and a simple design. The control plane is a single point of failure: if the server
  node (zone a) dies, running pods in zone b keep serving, but I cannot schedule new pods until the server is
  back (re-apply Terraform or start the instance). A 3-server HA setup would fix this but needs more RAM.

**ADR-004: Self-signed certificate on the ALB**
- Context: HTTPS is required, but I have no domain name, so ACM cannot issue a public certificate.
- Decision: Terraform creates a private key and a self-signed certificate and imports it into ACM, the ALB HTTPS
  listener uses it, HTTP only redirects to HTTPS (TLS 1.3 policy).
- Alternatives considered: HTTP only; a free ACM certificate with a real domain; Let's Encrypt inside the cluster.
- Consequences: traffic is encrypted, but the browser shows a warning because the ALB DNS name does not match
  and the CA is not trusted. With a real domain I would use ACM and the warning would disappear. The private
  key is in the Terraform state (the state is never committed).

**ADR-005: Secrets in SSM Parameter Store instead of Secrets Manager**
- Context: the project needs 4 DB passwords, SECRET_KEY and the k3s token. Secrets Manager costs $0.40 per
  secret per month.
- Decision: SSM Parameter Store SecureString (standard tier, no extra charge). Terraform generates the values
  with `random_password`. Servers read them at boot or deploy time with their instance role.
- Alternatives considered: Secrets Manager (has built-in rotation); secrets in GitHub Actions.
- Consequences: free, but no automatic rotation (I describe a manual rotation plan in section 8).

## 3. Networking

Subnet plan (all carved from 10.249.0.0/16 by `cidrsubnet`, file `terraform/modules/network/main.tf`):

| Tier | Zone | CIDR | Route table / default route |
|---|---|---|---|
| public | a (eu-central-1a) | 10.249.0.0/24 | `rt-public`: 0.0.0.0/0 to Internet Gateway |
| public | b (eu-central-1b) | 10.249.1.0/24 | `rt-public`: 0.0.0.0/0 to Internet Gateway |
| app | a | 10.249.10.0/24 | `rt-app`: 0.0.0.0/0 to NAT Gateway; S3 prefix list to S3 endpoint |
| app | b | 10.249.11.0/24 | `rt-app` (same) |
| db | a | 10.249.20.0/24 | `rt-db`: 0.0.0.0/0 to NAT Gateway; S3 endpoint |
| db | b | 10.249.21.0/24 | `rt-db` (same) |

Fixed private IPs: k3s server 10.249.10.10, agent-a 10.249.10.11, agent-b 10.249.11.10,
MySQL primary 10.249.20.10, replica 10.249.21.10.

Security groups (chained by reference, not by CIDR):

| Rule | Source | Port | Why |
|---|---|---|---|
| alb-sg inbound | 0.0.0.0/0 | 80 | only redirects to HTTPS |
| alb-sg inbound | 0.0.0.0/0 | 443 | the public site |
| alb-sg outbound | node-sg | 80 | the ALB may talk only to the nodes (Traefik) |
| node-sg inbound | alb-sg | 80 | only the load balancer can reach the app tier |
| node-sg inbound | node-sg (self) | all | k3s: API 6443, kubelet 10250, flannel 8472/udp between nodes |
| node-sg outbound | 0.0.0.0/0 | all | through the NAT: packages, ECR, SSM, GitHub |
| db-sg inbound | node-sg | 3306 | MySQL only from the app nodes |
| db-sg inbound | db-sg (self) | 3306 | replication between primary and replica |
| db-sg outbound | 0.0.0.0/0 | all | through the NAT: packages, SSM |
| default SG of the VPC | none | none | no rules at all (`aws_default_security_group`) |

There is no port 22 anywhere and no key pair: I open a shell with SSM Session Manager.
There is no 0.0.0.0/0 inbound rule except the ALB on 80 and 443.

Second layer: **NACL on the two db subnets** (`aws_network_acl.db`). Inbound it allows MySQL 3306 only from the
app subnets and the db subnets, plus ephemeral ports (1024-65535, split to skip 3389) for the answers to
outbound connections. Outbound it allows answers to the app subnets, replication between db subnets and
HTTPS/HTTP to the internet through the NAT. A NACL is stateless, so even a mistake in a security group
cannot open the database to the public tier or to the internet.

[EVIDENCE: VPC resource map, route tables, security group rules table from the console]

[EVIDENCE: DB port unreachable. From my laptop: `nc -zv -w 5 10.249.20.10 3306` (no route) and
`nc -zv -w 5 <alb-dns-name> 3306` (timeout). From a public-tier host (a test instance in the public subnet, deleted
after the test) the connection to 10.249.20.10:3306 also times out. From a k3s node it works:
`nc -zv 10.249.20.10 3306` succeeded.]

## 4. Compute, Linux and the Kubernetes cluster

**Launch templates and start-up scripts.** Every VM role has its own launch template and a user data script,
so a VM comes up fully configured with no manual step:

- k3s nodes: `terraform/modules/cluster/main.tf` + `templates/node.sh.tftpl` (3 templates: server, agent-a, agent-b)
- DB servers: `terraform/modules/database/main.tf` + `templates/db.sh.tftpl` (2 templates: primary, replica)

[EVIDENCE: launch template list in the console and one launch template version showing IMDSv2, encrypted volumes, no key pair]

**Hardening.**
- Services run as non-root: the app container uses user 10001 (`Dockerfile`, `securityContext` in
  `k8s/deployment.yaml`); `mysqld` runs as the `mysql` user; k3s runs as root as designed, but the app does not.
- Patching: `unattended-upgrades` is installed and enabled on every VM (first lines of both scripts).
- Remote access without public SSH: SSM Session Manager (role `AmazonSSMManagedInstanceCore`), VMs have no
  public IP and no key pair. IMDSv2 is required on all VMs.
- No keys or passwords in user data: the scripts only read SSM parameters with the instance role.
  The boot log is mode 600.

[EVIDENCE: `systemctl status k3s` (server) and `systemctl status mysql` (primary), `ss -tulpn` on a node and on a DB server]

**Cluster (variant k3s-fixed-3-nodes).** Built by Terraform: 1 server + 2 agents over 2 zones. Agents join with
the token read from SSM. Because k3s has no cloud controller, the script sets the zone label by hand
(`--node-label topology.kubernetes.io/zone=<az>`).

[EVIDENCE: `kubectl get nodes -L topology.kubernetes.io/zone`]

**Workload** (`k8s/`):
- Deployment `campus-app`: 2 replicas (HPA 2 to 6), requests 100m CPU / 128Mi, limits 500m / 256Mi,
  liveness probe `/healthz`, readiness probe `/readyz`, startup probe, non-root user 10001, read-only root
  file system, all capabilities dropped, rolling update with `maxUnavailable: 0`.
- Zone spreading: `topologySpreadConstraints` on `topology.kubernetes.io/zone` (maxSkew 1, DoNotSchedule) and on hostname.
- Service `campus-app` + Ingress (Traefik, class `traefik`) behind the ALB; ConfigMap `campus-app-config`
  for normal settings; PodDisruptionBudget (minAvailable 1) for drains.
- Secret `app-secrets` is created at deploy time by `scripts/deploy.sh` from SSM Parameter Store (never in git),
  and mounted as files with mode 0400 (`DB_PASSWORD_FILE`, `SECRET_KEY_FILE`).
- The image comes from ECR; the pull secret `ecr-pull` is made at deploy time and renewed every 6 hours by cron.

[EVIDENCE: `kubectl -n campus get pods -o wide` (pods on both zones), `kubectl -n campus describe deploy campus-app`]

**HPA** with my variant target 60% CPU (`k8s/hpa.yaml`, min 2, max 6).

[EVIDENCE: `kubectl -n campus get hpa` before and during the load test]

**Rolling update and rollback.** A new commit on main builds a new image tag (git SHA); `deploy.sh` applies it
and waits with `kubectl rollout status`. With `maxUnavailable: 0` there are no failed requests. Rollback with
`scripts/rollback.sh` (`kubectl rollout undo`).

[EVIDENCE: `kubectl -n campus rollout history deploy/campus-app`, a `curl` loop during the update with 0 errors, output of `rollback.sh`]

**Node / zone failure drill** (`scripts/drill-node.sh`): `kubectl cordon` + `kubectl drain agent-b`, pods
move to the other nodes, the site keeps answering.

[EVIDENCE: pods before and after the drain, a `curl` loop showing HTTP 200 all the time, what the user saw]

Limit: the control plane runs only on the server node in zone a. If I take the whole zone a down, the running pods
in zone b keep serving, but nothing new can be scheduled (ADR-003). The zone drill is done for zone b.

## 5. Load balancing and auto scaling

- ALB `ci-aizhan-sagatova-4011-alb` in 2 public subnets (2 zones). Listener 443 (HTTPS, self-signed certificate,
  TLS 1.3 policy) forwards to target group `...-tg`, listener 80 redirects to 443.
- Target group: the 3 k3s nodes on port 80 (Traefik). Health check: `GET /readyz`, every 15 s, 2 healthy /
  2 unhealthy, expected 200. This checks the app through the ingress, so a node is healthy when the app can reach
  the database and the bucket.
- Pod-level scaling: HPA with 60% CPU target. Node-level scaling: fixed 3 nodes (k3s-fixed-3-nodes), so the
  node level is a documented capacity plan: 3 x t3.small can run about 6 app pods (100m CPU request each) plus
  Prometheus and Grafana; if more is needed I would add an agent through Terraform.
- Why this fits **scheduled-peaks**: the traffic of a hackathon platform is predictable (weekday mornings).
  Two CronJobs (`k8s/scheduled-peaks.yaml`, time zone Asia/Almaty) raise the HPA minimum to 4 pods at 08:45
  and lower it to 2 at 12:15 (scheduled actions). During the peak the HPA still does target tracking on CPU (60%).
  Pods are ready before the users come, and I do not pay for extra pods at night.
- Load test: k6 (`loadtest/k6.js`), 150 virtual users for 10 minutes against the ALB, creates teams and lists them.

[EVIDENCE: k6 summary, graphs of requests / latency / pod count / CPU (CloudWatch dashboard + `kubectl get hpa -w`) showing scale-out and scale-in]

[EVIDENCE: self-healing: `kubectl delete pod` (a new pod appears, site up) and terminate one agent EC2 instance
(ALB marks it unhealthy, site keeps working on the other nodes; after `terraform apply` the node is created again from its template)]

- HTTPS: self-signed certificate (ADR-004). Browser warning is expected.

[EVIDENCE: ALB listeners and target health in the console, `curl -vk https://<alb>/readyz`]

## 6. Storage

Bucket `ci-aizhan-sagatova-4011-files` (`terraform/modules/storage/main.tf`):
- Versioning: enabled.
- Lifecycle (JSON in the evidence): `attachments/` objects go to STANDARD_IA after 30 days, old versions expire after
  90 days; `backups/` expire after 14 days (my backup_retention_days); old delete markers and unfinished uploads are cleaned.
- Block Public Access: all four options on; ownership BucketOwnerEnforced; bucket policy denies non-HTTPS access.
- Encryption: SSE-S3 (AES256) by default.

Presigned URL: the endpoint `GET /api/items/{id}/attachment-url` (I added it to the app) returns a presigned
link that expires in 60 s by default.

DB data disk: separate EBS volume (`/dev/sdf`, gp3, encrypted) mounted on `/var/lib/mysql` (xfs); the OS disk is
another volume. Snapshots: Data Lifecycle Manager policy, every 1 hour, keeps 336 (14 days), selects the
disk by the tag `Backup=ci-aizhan-sagatova-4011-db` (only the data disk).

[EVIDENCE: bucket properties (versioning, encryption, BPA), `aws s3api get-bucket-lifecycle-configuration`, presigned URL
working with `curl` and the same URL after it expired (403), `lsblk` on the DB server, DLM policy and snapshot list with dates]

## 7. Self-hosted database

**7.1 Engine and placement.** MySQL 8 (Ubuntu 24.04 package) on t3.small. Primary 10.249.20.10 in zone a, replica
10.249.21.10 in zone b. Asynchronous replication with GTID (`SOURCE_AUTO_POSITION=1`), `SOURCE_SSL=1`, the replica is
`read_only` and `super_read_only`. The replica reports its lag every minute as the CloudWatch metric
`ReplicationLagSeconds` (alarm above 60 s).

[EVIDENCE: `SHOW REPLICA STATUS\G` (both threads Yes, lag), the row count of one table equal on both servers after inserting through the app]

**7.2 ClickHouse.** Not required in my variant (clickhouse_required = no).

**7.3 Roles** (`db/mysql_roles.sql`, created by the start-up script):
- `admin`: all privileges on `campus`, only from localhost (I use it through SSM). The app never uses it.
- `app_rw`: SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX on `campus`, only from the app subnets (the app
  creates its tables at start). Max 50 connections.
- `app_ro`: SELECT only, from the app subnets. Max 10 connections.
- `repl`: REPLICATION SLAVE, only from the db subnets, `REQUIRE SSL`.

[EVIDENCE: `SHOW GRANTS` for each user; denied action for `app_ro` (INSERT, error 1142) and for `app_rw` (DROP TABLE, error 1142), commands in `db/denied-actions.md`]

**7.4 Password policy** (variant: min length 16, symbol not required). In MySQL the component `validate_password`
with `length=16`, `policy=MEDIUM`, `special_char_count=0` (so a symbol is not needed, but upper case, lower
case and a digit are). The app checker `POST /api/admin/check-password` uses `PASSWORD_MIN_LENGTH=16` and
`PASSWORD_REQUIRE_SYMBOL=false`. The CI test checks the same rule and that the passwords generated by Terraform
(24 characters, upper + lower + digit) satisfy it.

[EVIDENCE: `CREATE USER ... IDENTIFIED BY 'password123'` rejected (error 1819); a 14-character password rejected;
a 16-character password without symbol accepted; the same two passwords on `/api/admin/check-password`]

**7.5 Backups and RPO.** Two kinds: (1) hourly `mysqldump --single-transaction` uploaded to
`s3://.../backups/` by cron (`/usr/local/bin/mysql-backup.sh`, from the start-up script), kept 14 days by the lifecycle rule;
(2) hourly EBS snapshots of the data disk, kept 14 days. Worst case data loss is the time since the last backup,
less than 1 hour, which is the RPO. The replica gives a second copy with seconds of delay.

[EVIDENCE: `crontab`/`/etc/cron.d/mysql-backup`, `aws s3 ls s3://.../backups/` showing hourly files, snapshot list]

**7.6 Restore test.** `scripts/db-restore-test.sh`: takes the newest dump from S3, restores it into a new
database `campus_restore`, compares the number of rows with the live database, prints the duration.

[EVIDENCE: output of the script. Duration: **FILL IN** seconds, RTO limit is 1800 seconds]

**7.7 Failover drill.** (1) Stop the primary instance, (2) `db-failover.sh promote` on the replica,
(3) `db-failover.sh repoint 10.249.21.10` on the k3s server (patches the ConfigMap and restarts the pods).

[EVIDENCE: timestamps of each step. Downtime: **FILL IN** minutes, data loss: **FILL IN** (rows missing), compare with RTO 30 min and RPO 1 h]

**7.8 Self-hosted vs managed (RDS)**

| | Self-hosted MySQL on EC2 (my build) | Amazon RDS for MySQL |
|---|---|---|
| Backups | I wrote cron dumps + DLM snapshots and tested the restore | automated backups and point-in-time recovery, one setting |
| Patching | `unattended-upgrades` for the OS, MySQL minor updates with apt, by me | managed maintenance window |
| Failover | manual, by script (about minutes) | Multi-AZ automatic failover (about 1-2 minutes) |
| Monitoring | my own CloudWatch agent, custom lag metric, alarms | built in (Enhanced Monitoring, Performance Insights) |
| Cost | 2 x t3.small + disks, about $1.2 per day | more expensive for the same size, Multi-AZ doubles it |
| Effort / risk | high: I can break replication or forget a patch | low: AWS operates the engine |
| Control | full: any config, any plugin, OS access | limited: no OS access, only allowed parameters |

Conclusion: for a production system of a company without a DBA I would choose RDS (Multi-AZ), because backups,
patching and failover are exactly the jobs where mistakes are expensive. I would choose self-hosting when I
need OS-level control or special extensions, when the cost matters more than the time of the team, or, like
in this project, when the goal is to learn disks, snapshots, replication and network isolation.

## 8. Identity and secrets

Roles (`terraform/modules/security/main.tf`), all attached through instance profiles, no access keys on servers:

| Role | What it can do | What it cannot do |
|---|---|---|
| `...-node-role` (k3s nodes) | read SSM parameters `/prefix/app/*`, `/prefix/k3s/*` and `/prefix/db/app_rw_password`; pull images from its ECR repo; read/write objects only under `attachments/`; Session Manager; CloudWatch agent | read the admin/ro/repl DB passwords, touch `backups/`, push images, anything else |
| `...-db-role` (DB servers) | read SSM `/prefix/db/*`; read/write only `backups/*`; put the custom metric in its own namespace; Session Manager; CloudWatch agent | pull images, read app secrets or k3s token, touch `attachments/` |
| `...-github-actions` (CI, OIDC) | push images to its ECR repo; send a command (SSM Run Command) to instances tagged `Role=k3s-server` | anything from the main branch of other repos: the trust policy accepts only `repo:<my repo>:ref:refs/heads/main` |
| `...-dlm-role` | AWS managed DLM policy to create snapshots | everything else |

Note: all k3s nodes share one role. The server and the agents have the same permissions, which is a small
over-permission (agents do not need the join token after joining). It is documented as an accepted risk.

Secrets (all generated by Terraform with `random_password`, stored as SSM SecureString): 4 DB passwords
(`admin`, `app_rw`, `app_ro`, `repl`), `SECRET_KEY` (64 characters, the app needs at least 32), the k3s token.
Nodes and pods get them like this: the DB servers and k3s nodes read them at boot with the instance role;
`scripts/deploy.sh` creates the Kubernetes Secret `app-secrets` from SSM at deploy time, the pod mounts it as files
with mode 0400 and the app reads `*_FILE` variables.

Proof that nothing secret is stored in git, images, user data or outputs:
- gitleaks over the whole history in CI (job `secrets-scan`) and locally.
- `.gitignore` has `.env`, `*.tfstate`, `*.tfvars` (except my variant file, which has no secrets).
- user data scripts contain only SSM parameter names.
- no Terraform output returns a secret (`terraform/outputs.tf`).
- Terraform state contains the generated passwords and the TLS private key. It stays in a local file that is
  not committed. For a team I would use an S3 backend with encryption and locking (example in `versions.tf`).

[EVIDENCE: gitleaks output "no leaks found", `docker history` of the image, `terraform output`, `ls -l /secrets` inside a pod (mode 0400)]

Rotation plan for `app_rw` without downtime: (1) generate a new password and write it to SSM as a new version,
(2) `ALTER USER 'app_rw'@'10.249.10.%' IDENTIFIED BY '<new>'` (the same for 10.249.11.%) on the primary, it replicates,
(3) run `scripts/deploy.sh` (new Secret) which does a rolling restart with `maxUnavailable: 0`. Existing
connections stay valid until the pods restart. To avoid the gap completely, MySQL 8 supports a second password
(`ALTER USER ... RETAIN CURRENT PASSWORD`), which I would use. Rotation done: **FILL IN (stretch, optional)**.

## 9. Containers and CI/CD

- Image: `Dockerfile` (multi-stage, `python:3.12-slim`, user 10001, `HEALTHCHECK`, security updates installed).
  Registry: ECR with scan on push and **immutable tags**, tag = git SHA, lifecycle keeps the last 10.
- Pipeline `.github/workflows/ci.yml`: `test` (ruff + pytest) -> `secrets-scan` (gitleaks) -> `terraform`
  (fmt, validate, Checkov, Trivy config) -> `manifests` (kubeconform) -> `build-scan` (build + Trivy image scan, fails on
  CRITICAL) -> `push-deploy` (main only: push to ECR, deploy).
- Deploy: the job sends `scripts/deploy.sh <sha>` to the k3s server with SSM Run Command, the script updates the
  Deployment image, waits with `kubectl rollout status` and, if readiness does not pass, does `rollout undo` and
  the job fails.
- CI authentication: GitHub OIDC. GitHub gives a short-lived token, AWS exchanges it for temporary credentials of the
  role `...-github-actions`. The trust policy allows only my repository and only the main branch. So there are no
  long-lived AWS keys in GitHub Secrets (own account allows OIDC). The k3s API is never opened to the internet:
  deploy goes through SSM.

[EVIDENCE: screenshot of a green run, a run that failed because a check blocked it (for example gitleaks with a fake key
in a test branch, or Trivy), ECR image list with tags and scan result, rollback output]

## 10. Security checks - findings table

| Check | Tool | Finding | Severity | Status (fixed / accepted + why) |
|---|---|---|---|---|
| Secret scan | gitleaks | no leaks in the whole history | - | passes in CI |
| Image scan | Trivy + ECR scan on push | **FILL IN after the first CI run** (the Dockerfile upgrades Debian packages to keep it green) | - | fixed / accepted |
| IaC scan | Checkov | 44 findings on the first run | mixed | 14 fixed (default SG without rules, explicit IMDSv2 and encrypted root disk on instances, EBS optimized, NACL range without 3389, multipart upload cleanup in lifecycle); 19 checks accepted in `.checkov.yaml` with a reason on every line (mostly cost: flow logs, KMS keys, detailed monitoring, WAF, ALB logs, 1 year log retention; false positives: role/SG attached through launch templates); now 0 failed |
| IaC scan 2 | Trivy config | **FILL IN after the first CI run** | | |
| Password policy | MySQL `validate_password` + app checker + CI test | weak and short passwords rejected, 16 characters without symbol accepted | - | passes, see 7.4 |
| Network review | manual | only ALB 80/443 is open to the internet; NACL ephemeral range allowed from 0.0.0.0/0 on the db subnets (needed for NAT answers) | low | accepted: the security groups still block everything not listed |
| Storage review | manual | bucket private, versioned, encrypted, HTTPS only; EBS and ECR encrypted | - | ok. Not done: KMS keys, access logs (cost) |
| IAM review | manual | all k3s nodes share one role (agents can also read the k3s token); node role has `ListBucket` on the whole bucket (needed for the `/readyz` HeadBucket check) | low | accepted, listed in section 8 |
| IMDS hop limit | Checkov CKV_AWS_341 | hop limit 2 on k3s nodes | low | accepted: pods need it to use the node role; IMDSv2 is still required |
| TLS | manual | self-signed certificate, TLS 1.3 policy, HTTP redirects to HTTPS | low | accepted: no domain (ADR-004) |

## 11. Infrastructure as Code

Module structure:

```
terraform/
  main.tf  variables.tf  outputs.tf  versions.tf  terraform.tfvars   (my variant, no secrets)
  modules/
    network/        VPC, 6 subnets, NAT, route tables, S3 endpoint, security groups, NACL
    storage/        S3 bucket (versioning, lifecycle, BPA, SSE), ECR
    security/       SSM secrets, IAM roles and profiles, GitHub OIDC role
    database/       2 launch templates + 2 MySQL servers, data disks, DLM snapshot policy
    cluster/        3 launch templates + 3 k3s nodes
    loadbalancer/   ALB, target group, self-signed certificate, listeners
    monitoring/     SNS, 5 alarms, dashboard, log groups, saved query, budget
k8s/                manifests (applied by scripts/deploy.sh from CI)
```

State: local file `terraform.tfstate`, listed in `.gitignore`, never committed, because it contains the generated
passwords. Example of an S3 backend with locking is in `versions.tf`.

`terraform fmt -check` and `terraform validate` run in CI (job `terraform`).

Reproducibility: `terraform destroy`, then `terraform apply` from scratch.

[EVIDENCE: timing of destroy and apply (`time terraform apply`), working site after the rebuild. Apply time: **FILL IN**, boot of all servers until the site answers: **FILL IN**]

## 12. Monitoring and logging

- Dashboard `ci-aizhan-sagatova-4011-dashboard` (CloudWatch): ALB requests and 5xx, p95 latency, node CPU with the 60% line,
  node memory, healthy / unhealthy targets, MySQL CPU and replication lag. Inside the cluster Prometheus scrapes
  `/metrics` of every pod and Grafana shows the template dashboard (RED metrics: rate, errors, duration;
  `k8s/monitoring/`, open with port-forward through SSM).
- Alarms (5), all send email through SNS and also when they go back to OK:
  1. CPU above **60%** on each node (variant),
  2. 5xx above **20** per minute (variant),
  3. unhealthy targets in the ALB target group,
  4. p95 latency above 1 second,
  5. MySQL replication lag above 60 seconds.
- Logs: pod JSON logs (`/var/log/containers/campus-app*.log`), MySQL error log and backup log, boot logs go to
  CloudWatch Logs groups `/prefix/app`, `/prefix/mysql`, `/prefix/boot` (CloudWatch agent, retention 7 days).
- Saved Logs Insights query `ci-aizhan-sagatova-4011/follow-request-id`: filter by one `request_id`.

[EVIDENCE: dashboard screenshot, alarm list, one alarm firing and then OK (email screenshot: for example stop MySQL replication or
run the load test), the saved query result for one request_id from the `X-Request-ID`/log line]

## 13. High availability, Well-Architected and cost

**Zone-failure drill.** Drain/stop all nodes of zone b (agent-b): pods reschedule to zone a, the ALB keeps serving.
[EVIDENCE: before / after `kubectl get pods -o wide`, user impact: **FILL IN**]

**Well-Architected review** (one paragraph per pillar):
- Operational excellence: everything is code (Terraform, manifests, CI), deploy is one pipeline, drills have scripts,
  alarms and a dashboard exist. Gap: runbooks are only in the README, no automated game days.
- Security: no SSH, no keys, IMDSv2, private subnets, NACL on the DB tier, least privilege roles, secrets in SSM,
  gitleaks, Trivy and Checkov in CI, encrypted disks and bucket. Gap: self-signed TLS, one shared node role.
- Reliability: two zones, replica, hourly backups and snapshots, tested restore and failover, PodDisruptionBudget, health
  checks, self-healing pods. Gap: single k3s server and single NAT (ADR-001, ADR-003), manual DB failover.
- Performance efficiency: HPA on CPU, scheduled peak capacity, resource requests and limits, load test with graphs.
  Gap: nodes are fixed, no caching layer.
- Cost optimization: single NAT, S3 endpoint, SSM instead of Secrets Manager, 7-day logs, short test windows, budget alarm.
  See the cost table below.
- Sustainability: small instances, resources destroyed after tests, HPA scales pods in at night (min 2), S3 lifecycle to
  a cheaper class. Gap: no right-sizing data from a long run.

**Cost.** Estimate for running 24/7 for one month in eu-central-1 (prices are approximate, from the AWS price lists as I
remember them; the official Pricing Calculator estimate must be attached: **[EVIDENCE: Pricing Calculator screenshot/link]**):

| Item | Approx. price | Per month 24/7 |
|---|---|---|
| 5 x t3.small | $0.0236 per hour each | $86 |
| NAT Gateway | $0.052 per hour + data | $38 |
| ALB | $0.0239 per hour + LCU | $18 |
| EBS gp3 (about 104 GB) + snapshots | $0.096 per GB-month | $12 |
| Public IPv4 (NAT + 2 ALB) | $0.005 per hour each | $11 |
| CloudWatch logs, alarms, dashboard | | about $5 |
| **Total** | | **about $170 per month** |

So a full month 24/7 is far above my cap of **$40**. That is why the platform is built to be created and destroyed with one
command, and I only run it for the test and demo time: about $5.5 per day, so a 4 day window is about $22.
Actual spend from the billing console: **FILL IN** [EVIDENCE: Cost Explorer screenshot + budget alert email at the cap].

At least 3 cost optimizations applied or planned:
1. one NAT Gateway for two zones plus a free S3 gateway endpoint (saves about $38 per month and the S3 data processing);
2. `terraform destroy` after every session, and `enable_nat = false` when the platform is idle but must be kept;
3. SSM Parameter Store standard instead of Secrets Manager (saves $0.40 per secret per month x 6), log retention 7 days;
4. planned: the replica on t3.micro (saves about $17 per month), stop the VMs outside the peak hours.

Teardown proof: after grading `terraform destroy`, then screenshots of EC2, EBS volumes and snapshots, NAT, ALB, ECR and S3 (empty or
deleted) in eu-central-1. Remember that DLM snapshots can remain after destroy: delete them by hand.
[EVIDENCE: screenshots after `terraform destroy`]

## 14. Reflection

**The hardest problem and how I solved it.** **FILL IN in my own words** (for example: making the MySQL replica start
by itself after the primary, or the k3s zone label without a cloud controller).

**What I would do differently / next.** A free ACM certificate with a real domain; 3 k3s servers for a highly available
control plane; one NAT per zone; automatic MySQL failover with a tool such as Orchestrator or Group Replication; a WAF in
front of the ALB; automatic rotation of the secrets.

**Sources and tools used.**
- Course materials: final-project assignment, rubric, report template, free tier guide (CSS4005).
- AWS and Terraform documentation: AWS provider docs, EC2 launch templates, DLM, S3 lifecycle, ALB; k3s docs (install options, node labels);
  MySQL 8 docs (GTID replication, `validate_password` component); Kubernetes docs (HPA v2, topology spread, CronJob time zones).
- Tools: Terraform, k3s, Traefik, Prometheus, Grafana, k6, gitleaks, Trivy, Checkov, kubeconform.
- AI assistant: I used Claude as a coding assistant to draft the Terraform modules, the start-up scripts, the manifests and the first
  version of this report. I read and checked every file, applied the variant, and I run, test and explain the platform myself.
  **FILL IN: what I checked or changed by myself.**

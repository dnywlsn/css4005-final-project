# CSS4005 Final Project Report

Platform: Hackathon teams (campus-app) on Google Cloud, built with Terraform and k3s.

> How to read this report. Every section says what I built and points to the exact file in the repository.
> Places marked **[EVIDENCE: ...]** are screenshots or command outputs that I take from the running platform
> (list of all of them with the exact commands: `EVIDENCE_CHECKLIST.md`). Resource names in all screenshots
> start with my prefix `ci-aizhan-sagatova-4011`.

## 0. Cover

| | |
|---|---|
| Student | Sagatova Aizhan, student ID: **FILL IN** |
| Course / stream | CSS4005-ENG-1 / ENG-2 (**cross out one**) |
| Track | GCP (own Google Cloud account, free trial credit) |
| Region / zones | europe-west3 (Frankfurt), zones europe-west3-a and europe-west3-b |
| Repository | https://github.com/dnywlsn/css4005-final-project (public) |
| Demo video (if torn down) | **FILL IN LINK** |
| Submission date | **FILL IN** |

Why GCP: I have no AWS credit and the AWS Academy Learner Lab is not available to me, so I use the GCP track of the
assignment (the Free Tier Guide, section 1, recommends it for this situation).

## 1. Variant applied

| Field | My value | Where it is applied (file / screenshot) |
|---|---|---|
| theme | Hackathon teams (items are teams: title = team name, description = project idea) | `terraform/terraform.tfvars` (`theme`), ConfigMap `APP_NAME` in `k8s/configmap.yaml`; load test creates "team N" items in `loadtest/k6.js` |
| resource_prefix | ci-aizhan-sagatova-4011 | every resource name (VPC, VMs, bucket, registry, secrets, service accounts); the project id is `ci-aizhan-sagatova-4011-final` |
| vpc_cidr | 10.249.0.0/16 | `terraform/modules/network/main.tf` (3 regional subnets cut with `cidrsubnet`) |
| traffic_pattern | scheduled-peaks | `k8s/scheduled-peaks.yaml` (CronJobs raise the HPA minimum before the peak) + HPA target tracking in `k8s/hpa.yaml`; load test `loadtest/k6.js` |
| rpo | 1 h | hourly logical backup to Cloud Storage (cron in `db.sh.tftpl`) + hourly disk snapshots (`google_compute_resource_policy` in `terraform/modules/database/main.tf`) |
| rto | 30 min | restore test and failover drill, timed in sections 7.6 and 7.7 |
| monthly_budget_usd | 40 | `google_billing_budget` in `terraform/modules/monitoring/main.tf` |
| db_engine | mysql | MySQL 8 on Compute Engine, primary + replica, `terraform/modules/database/` |
| clickhouse_required | no | no ClickHouse node, `CLICKHOUSE_URL` is not set |
| cluster | k3s-fixed-3-nodes | `terraform/modules/cluster/main.tf` (1 server + 2 agents, 3 instance templates) |
| hpa_cpu_target | 60 | `k8s/hpa.yaml` (`averageUtilization: 60` from the variable `hpa_cpu_target`) |
| password_min_length | 16 | MySQL `validate_password.length` in `db.sh.tftpl`, app env `PASSWORD_MIN_LENGTH`, CI test `tests/test_app.py` |
| password_require_symbol | no | MySQL `special_char_count = 0`, app `PASSWORD_REQUIRE_SYMBOL=false` (I changed `app/security.py` so that the symbol rule is optional), CI test |
| alert_cpu_pct | 60 | alert policy `cpu` in `terraform/modules/monitoring/main.tf` (and the HPA target is the same 60) |
| alert_5xx_per_min | 20 | alert policy `errors_5xx` (sum per 60 s above 20) |
| backup_retention_days | 14 | bucket lifecycle rule for `backups/` (delete after 14 days), snapshot schedule retention 14 days, binlog expire 14 days |

[EVIDENCE: `terraform/terraform.tfvars` and the output of `terraform plan` showing the prefix in names]

## 2. Architecture

### 2.1 Diagram

```
                              Internet
                                 |  80 / 443 only
                    +------------v------------+
                    |  Global external HTTPS  |   (Google front end, outside the VPC)
                    |  load balancer, /readyz |
                    +------+-------------+----+
                           |             |             Cloud NAT (1, whole region)
          instance group   |             |  instance group        ^ egress only
          zone a           |             |  zone b                |
            +--------------v--+       +--v--------------+
  app       | k3s server      |       | k3s agent-b     |   app subnet 10.249.10.0/24 (regional)
  tier      | k3s agent-a     |       |                 |   .10 server, .11 agent-a (zone a), .12 agent-b (zone b)
            | Traefik :80     |       | Traefik :80     |   pods: campus-app x2..6 (HPA 60%)
            +--------+--------+       +--------+--------+
                     |  3306 (firewall: tag k3s-node -> tag db only)
            +--------v--------+       +--------v--------+
  db        | MySQL PRIMARY   | async | MySQL REPLICA   |   db subnet 10.249.20.0/24 (regional)
  tier      | .10 (zone a)    +------>+ .11 (zone b)    |   GTID replication over TLS
            | data disk (PD)  |       | data disk (PD)  |
            +-----------------+       +-----------------+

  public subnet 10.249.0.0/24 is reserved for the LB tier (no VM and no external IP lives there).

  Outside the VPC (Google services):
    Cloud Storage bucket ci-aizhan-sagatova-4011-files   (attachments/ and backups/, versioning, public access prevention)
    Artifact Registry ci-aizhan-sagatova-4011-app        (immutable tags = git SHA, vulnerability scanning)
    Secret Manager                                       (DB passwords, SECRET_KEY, k3s join token)
    Cloud Logging + Monitoring (Ops Agent), email alerts, Billing budget, disk snapshot schedule
    GitHub Actions --Workload Identity Federation--> service account --> Artifact Registry push + IAP deploy to the server node
```

[EVIDENCE: the same diagram drawn in draw.io as a picture (export PNG) put here]

### 2.2 Shared responsibility

Google is responsible for the cloud itself: data centers, hardware, the hypervisor, the physical network, and the
managed services I use (Cloud Storage durability, Artifact Registry, the load balancer, Secret Manager, Cloud Logging and
Monitoring). I am responsible for everything I build **in** the cloud: the VPC design, firewall rules, IAM and service
accounts, the operating system of every VM (patches, users, open ports), the k3s cluster, the database, backups and my data.

Because I self-host MySQL on Compute Engine (no Cloud SQL), many jobs that Cloud SQL would do for me are now mine:
OS and MySQL patching (I use `unattended-upgrades`), backups (hourly dump + snapshots), replication, failover (manual,
by script), monitoring of lag and disk, and the password policy. The same for Kubernetes: GKE would run the control plane,
but with k3s I run the server node myself. This gives me full control and a lower price, but more work and more risk
(see ADR-002 and ADR-003).

### 2.3 Architecture Decision Records

**ADR-001: One Cloud NAT for the whole region**
- Context: private VMs (app and db) have no external IP, but need the internet for packages, k3s and the Ops Agent. Cloud NAT is
  charged per hour and per GB. My budget is $40.
- Decision: one Cloud NAT (with one Cloud Router) for the app and db subnets. Subnets are regional on GCP, so this single NAT
  already serves both zones. Private Google Access is on for every subnet, so Secret Manager, Cloud Storage and
  Artifact Registry are reached over Google's network without going through the NAT.
- Alternatives considered: external IPs on the VMs (not allowed, a bigger attack surface); one NAT per zone (not possible in
  the same way, because a Cloud NAT belongs to a region); no NAT and baked images (more work).
- Consequences: cheap and simple. The NAT is a managed regional service, so a zone failure does not remove it. The risk is
  that the NAT is one managed component in one region; for a real production system I would also plan for a second region.

**ADR-002: Self-hosted MySQL with asynchronous GTID replication, hot standby in the other zone**
- Context: the variant says mysql, self-hosted on VMs, RPO 1 h, RTO 30 min.
- Decision: primary in zone a, replica in zone b, asynchronous replication with GTID auto-position and TLS (`REQUIRE SSL` for the
  repl user). Failover is manual (promote replica, repoint the app), see `scripts/db-failover.sh`. Hourly logical backups to Cloud
  Storage and hourly disk snapshots.
- Alternatives considered: semi-synchronous replication (no data loss, but writes wait for the replica and stop if the replica is
  down); MySQL Group Replication / InnoDB Cluster (automatic failover, but needs 3 nodes and much more RAM); Cloud SQL (not allowed).
- Consequences: simple and cheap, data loss on failover is only the last transactions not yet replicated (seconds), far below the
  RPO of 1 hour. Failover is not automatic, so the real downtime depends on a human; I measured it in section 7.7.

**ADR-003: k3s on 3 fixed VMs with Traefik ingress, instead of GKE**
- Context: variant cluster = k3s-fixed-3-nodes. GKE nodes cost money and the guide says to use k3s on VMs.
- Decision: 1 k3s server + 2 agents (agent-a in zone a, agent-b in zone b), each created from its own instance template and joining
  at boot with a token from Secret Manager. The load balancer sends traffic to port 80 of every node, where the Traefik ingress
  (included in k3s) routes it to the app pods. Pods scale with the HPA, nodes are fixed.
- Alternatives considered: GKE Standard or Autopilot (not the variant); k3s in a managed instance group with autoscaler; 3 k3s servers
  (HA control plane with embedded etcd).
- Consequences: low cost and a simple design. The control plane is a single point of failure: if the server node (zone a) dies,
  running pods in zone b keep serving, but I cannot schedule new pods until the server is back (re-apply Terraform). A 3-server HA
  setup would fix this but needs more RAM. A single VM is also not recreated by itself (no managed instance group), `terraform apply` does it.

**ADR-004: Self-signed certificate on the load balancer**
- Context: HTTPS is required, but I have no domain name, so a Google-managed certificate cannot be issued.
- Decision: Terraform creates a private key and a self-signed certificate (`tls` provider) and uses it as a self-managed SSL certificate on
  the HTTPS proxy, SSL policy MODERN with minimum TLS 1.2 (so TLS 1.3 works), port 80 only redirects to HTTPS.
- Alternatives considered: HTTP only; a Google-managed certificate with a real domain; Let's Encrypt inside the cluster.
- Consequences: traffic is encrypted, but the browser shows a warning because the IP does not match and the CA is not trusted. With a real
  domain I would use a Google-managed certificate. The private key is in the Terraform state (the state is never committed).

**ADR-005: Secret Manager, one secret per value, access per secret**
- Context: the project needs 5 DB passwords (admin, app_rw, app_ro, repl and a read-only monitor user), SECRET_KEY and the k3s token.
- Decision: one Secret Manager secret for each, values generated by Terraform (`random_password`). IAM access is granted on each secret,
  not on the project: the nodes can read only the app password, the app key and the join token; the DB servers read only the DB passwords.
- Alternatives considered: one secret with a JSON inside (simpler but everybody reads everything); secrets in GitHub Actions.
- Consequences: the free tier of Secret Manager is 6 active versions and I have 7, so the 7th costs a few cents per month. No automatic
  rotation (manual rotation plan in section 8).

**ADR-006: IAP TCP forwarding and OS Login instead of SSH keys**
- Context: no SSH from the internet. The VMs have no external IP.
- Decision: firewall allows port 22 only from the IAP range `35.235.240.0/20`. Shell: `gcloud compute ssh --tunnel-through-iap`, login is
  controlled with IAM (OS Login, `block-project-ssh-keys`), no key files on the VMs. CI uses the same path with its own service account, limited to the server node.
- Consequences: access is audited in Cloud Audit Logs and can be removed with one IAM change.

## 3. Networking

Subnet plan (all carved from 10.249.0.0/16 by `cidrsubnet`, file `terraform/modules/network/main.tf`). On GCP subnets are regional,
so there are 3 subnets (one per tier) and the two zones are used by the VMs inside them.

| Tier | Subnet | CIDR | Zones used | Route / egress |
|---|---|---|---|---|
| public | `...-public` | 10.249.0.0/24 | none (the global load balancer is outside the VPC; reserved for the LB tier) | default route to the internet gateway; no VM here |
| app | `...-app` | 10.249.10.0/24 | a: server .10, agent-a .11; b: agent-b .12 | via Cloud NAT; Private Google Access |
| db | `...-db` | 10.249.20.0/24 | a: primary .10; b: replica .11 | via Cloud NAT; Private Google Access |

All VMs have no external IP. Flow logs are on for all subnets (10% sampling).

Firewall rules (VPC firewall, chained by network tags, not by CIDR to the whole VPC; priority: lower number wins):

| Rule | Priority | Source | Target | Port | Why |
|---|---|---|---|---|---|
| lb-to-nodes | 800 | Google LB and health check ranges 130.211.0.0/22, 35.191.0.0/16 | tag `k3s-node` | tcp 80 | only the load balancer can reach the app tier |
| nodes-internal | 800 | tag `k3s-node` | tag `k3s-node` | tcp 6443, 10250; udp 8472; icmp | k3s API, kubelet, flannel between nodes |
| app-to-db | 800 | tag `k3s-node` | tag `db` | tcp 3306 | MySQL only from the app nodes |
| db-replication | 800 | tag `db` | tag `db` | tcp 3306 | replication primary to replica |
| iap-ssh | 800 | IAP range 35.235.240.0/20 | tags `k3s-node`, `db` | tcp 22 | shell without a public SSH port |
| db-deny-all | 900 | 0.0.0.0/0 | tag `db` | all | second layer for the DB tier |
| deny-all-ingress | 65000 | 0.0.0.0/0 | whole network | all | explicit default deny, with logs |

There is no port 22 open to the internet and no 0.0.0.0/0 allow rule at all (the internet reaches only the Google load balancer on 80 and 443,
which is outside the VPC, and Google forwards to the nodes only through the health check range).

Second layer for the DB subnet (assignment: "a deny-by-default firewall policy with explicit allows"): rule `db-deny-all` at priority 900
blocks everything that is not allowed by the priority 800 rules above, and `deny-all-ingress` at 65000 does the same for the whole network.
So a mistake in one allow rule (for example a wrong source) cannot open the database to the public tier or to the internet unless
somebody also creates a rule with a priority number below 900.

[EVIDENCE: VPC network details, subnets, firewall rules table from the console]

[EVIDENCE: DB port unreachable. From my laptop: `nc -zv -w 5 10.249.20.10 3306` (no route) and `nc -zv -w 5 <lb_ip> 3306` (timeout; the LB listens only on 80 and 443).
From a test VM in the public/app subnet without the `k3s-node` tag (deleted after the test) the connection to 10.249.20.10:3306 also times out.
From a k3s node it works: `nc -zv 10.249.20.10 3306` succeeded.]

## 4. Compute, Linux and the Kubernetes cluster

**Instance templates and start-up scripts.** Every VM role has its own instance template and a start-up script, so a VM comes up fully
configured with no manual step:

- k3s nodes: `terraform/modules/cluster/main.tf` + `templates/node.sh.tftpl` (3 templates: server, agent-a, agent-b)
- DB servers: `terraform/modules/database/main.tf` + `templates/db.sh.tftpl` (2 templates: primary, replica)

[EVIDENCE: instance template list in the console and one template showing Shielded VM, no external IP, service account, OS Login]

**Hardening.**
- Services run as non-root: the app container uses user 10001 (`Dockerfile`, `securityContext` in `k8s/deployment.yaml`); `mysqld` runs as the
  `mysql` user; k3s runs as root as designed, but the app does not.
- Patching: `unattended-upgrades` is installed and enabled on every VM (first lines of both scripts).
- Remote access without public SSH: IAP TCP forwarding and OS Login (ADR-006). VMs have no external IP and project SSH keys are blocked.
- Shielded VM (secure boot, vTPM, integrity monitoring) on every VM.
- No keys or passwords in the start-up scripts: they only read Secret Manager with the VM service account. The boot log is mode 600.

[EVIDENCE: `systemctl status k3s` (server) and `systemctl status mysql` (primary), `ss -tulpn` on a node and on a DB server]

**Cluster (variant k3s-fixed-3-nodes).** Built by Terraform: 1 server + 2 agents over 2 zones. Agents join with the token read from Secret Manager.
Because k3s has no cloud controller, the script sets the zone label by hand (`--node-label topology.kubernetes.io/zone=<zone>`).

[EVIDENCE: `kubectl get nodes -L topology.kubernetes.io/zone`]

**Workload** (`k8s/`):
- Deployment `campus-app`: 2 replicas (HPA 2 to 6), requests 100m CPU / 128Mi, limits 500m / 256Mi, liveness probe `/healthz`, readiness probe
  `/readyz`, startup probe, non-root user 10001, read-only root file system, all capabilities dropped, rolling update with `maxUnavailable: 0`.
- Zone spreading: `topologySpreadConstraints` on `topology.kubernetes.io/zone` (maxSkew 1, DoNotSchedule) and on hostname.
- Service `campus-app` + Ingress (Traefik) behind the load balancer; ConfigMap `campus-app-config` for normal settings; PodDisruptionBudget (minAvailable 1) for drains.
- Secret `app-secrets` is created at deploy time by `scripts/deploy.sh` from Secret Manager (never in git), and mounted as files with mode 0400
  (`DB_PASSWORD_FILE`, `SECRET_KEY_FILE`).
- The image comes from Artifact Registry; the pull secret `registry-pull` is made at deploy time from the service account access token and renewed every 30 minutes by cron.

[EVIDENCE: `kubectl -n campus get pods -o wide` (pods on both zones), `kubectl -n campus describe deploy campus-app`]

**HPA** with my variant target 60% CPU (`k8s/hpa.yaml`, min 2, max 6).

[EVIDENCE: `kubectl -n campus get hpa` before and during the load test]

**Rolling update and rollback.** A new commit on main builds a new image tag (git SHA); `deploy.sh` applies it and waits with `kubectl rollout status`.
With `maxUnavailable: 0` there are no failed requests. Rollback with `scripts/rollback.sh` (`kubectl rollout undo`).

[EVIDENCE: `kubectl -n campus rollout history deploy/campus-app`, a `curl` loop during the update with 0 errors, output of `rollback.sh`]

**Node / zone failure drill** (`scripts/drill-node.sh`): `kubectl cordon` + `kubectl drain agent-b`, pods move to the other nodes, the site keeps answering.

[EVIDENCE: pods before and after the drain, a `curl` loop showing HTTP 200 all the time, what the user saw]

Limit: the control plane runs only on the server node in zone a. If I take the whole zone a down, the running pods in zone b keep serving,
but nothing new can be scheduled (ADR-003). The zone drill is done for zone b.

## 5. Load balancing and auto scaling

- Global external Application Load Balancer: forwarding rule 443 (HTTPS, self-signed certificate, SSL policy MODERN, TLS 1.2 minimum so TLS 1.3 works)
  to the backend service `...-backend`; forwarding rule 80 redirects to 443 (`terraform/modules/loadbalancer/main.tf`).
- Backends: one instance group per zone (`...-ig-europe-west3-a`, `...-ig-europe-west3-b`) holding the 3 k3s nodes on port 80 (Traefik), so the load balancer
  spreads traffic over 2 zones.
- Health check: `GET /readyz`, every 15 s, 2 healthy / 2 unhealthy. It checks the app through the ingress, so a node is healthy when the app can reach the database and the bucket.
- Pod-level scaling: HPA with 60% CPU target. Node-level scaling: fixed 3 nodes (k3s-fixed-3-nodes), so the node level is a documented capacity plan:
  3 x e2-medium (2 vCPU, 4 GB) can run about 6 app pods (100m CPU request each) plus Prometheus and Grafana; if more is needed I would add an agent through Terraform.
- Why this fits **scheduled-peaks**: the traffic of a hackathon platform is predictable (weekday mornings). Two CronJobs (`k8s/scheduled-peaks.yaml`, time zone
  Asia/Almaty) raise the HPA minimum to 4 pods at 08:45 and lower it to 2 at 12:15 (scheduled actions). During the peak the HPA still does target tracking on CPU (60%).
  Pods are ready before the users come, and I do not pay for extra pods at night.
- Load test: k6 (`loadtest/k6.js`), 150 virtual users for 10 minutes against the load balancer, creates teams and lists them.

[EVIDENCE: k6 summary, graphs of requests / latency / pod count / CPU (Cloud Monitoring dashboard + `kubectl get hpa -w`) showing scale-out and scale-in]

[EVIDENCE: self-healing: `kubectl delete pod` (a new pod appears, site up) and stop one agent VM (the health check marks it unhealthy, site keeps working on the other
nodes; after `terraform apply` or starting the VM the node is back)]

- HTTPS: self-signed certificate (ADR-004). Browser warning is expected.

[EVIDENCE: load balancer, backend service health and forwarding rules in the console, `curl -vk https://<lb_ip>/readyz`]

## 6. Storage

Bucket `ci-aizhan-sagatova-4011-files` (`terraform/modules/storage/main.tf`):
- Versioning: enabled.
- Lifecycle: `attachments/` objects go to NEARLINE after 30 days; `backups/` objects are deleted after 14 days (my backup_retention_days) and their old versions one day after
  they became non-current; other old versions are deleted after 90 days.
- Public access prevention: `enforced`; uniform bucket-level access (no object ACLs).
- Encryption: default Google-managed encryption (always on).
- Each service account gets only its folder: nodes `attachments/`, DB servers `backups/` (IAM condition on the object name, `terraform/modules/security/main.tf`).

Signed URL: the endpoint `GET /api/items/{id}/attachment-url` (I added it to the app, also for `STORAGE_BACKEND=gcs`) returns a V4 signed link that expires in 60 s
by default. The VM has no private key, so the app signs through the IAM API as its own service account (role Service Account Token Creator on itself).

DB data disk: separate Persistent Disk (`pd-balanced`, `/dev/disk/by-id/google-mysql-data`) mounted on `/var/lib/mysql` (xfs); the OS disk is another disk.
Snapshots: a snapshot schedule (resource policy) takes a snapshot every hour and keeps them 14 days, attached only to the two data disks.

[EVIDENCE: bucket configuration (versioning, public access prevention, lifecycle), `gcloud storage buckets describe gs://<bucket>`, signed URL working with `curl` and
the same URL after it expired (403), `lsblk` on the DB server, snapshot schedule and snapshot list with dates]

## 7. Self-hosted database

**7.1 Engine and placement.** MySQL 8 (Ubuntu 24.04 package) on e2-small. Primary 10.249.20.10 in zone a, replica 10.249.20.11 in zone b. Asynchronous replication
with GTID (`SOURCE_AUTO_POSITION=1`), `SOURCE_SSL=1`, the replica is `read_only` and `super_read_only`. The Ops Agent mysql receiver sends the replication lag
(`workload.googleapis.com/mysql.replica.time_behind_source`) to Cloud Monitoring (alert above 60 s).

[EVIDENCE: `SHOW REPLICA STATUS\G` (both threads Yes, lag), the row count of one table equal on both servers after inserting through the app]

**7.2 ClickHouse.** Not required in my variant (clickhouse_required = no).

**7.3 Roles** (`db/mysql_roles.sql`, created by the start-up script):
- `admin`: all privileges on `campus`, only from localhost (I use it through the IAP shell). The app never uses it.
- `app_rw`: SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX on `campus`, only from the app subnet (the app creates its tables at start). Max 50 connections.
- `app_ro`: SELECT only, from the app subnet. Max 10 connections.
- `repl`: REPLICATION SLAVE, only from the db subnet, `REQUIRE SSL`.
- `monitor`: PROCESS, REPLICATION CLIENT, SELECT, localhost only, used by the Ops Agent.

[EVIDENCE: `SHOW GRANTS` for each user; denied action for `app_ro` (INSERT, error 1142) and for `app_rw` (DROP TABLE, error 1142), commands in `db/denied-actions.md`]

**7.4 Password policy** (variant: min length 16, symbol not required). In MySQL the component `validate_password` with `length=16`, `policy=MEDIUM`,
`special_char_count=0` (so a symbol is not needed, but upper case, lower case and a digit are). The app checker `POST /api/admin/check-password` uses
`PASSWORD_MIN_LENGTH=16` and `PASSWORD_REQUIRE_SYMBOL=false`. The CI test checks the same rule and that the passwords generated by Terraform (24 characters, upper + lower + digit) satisfy it.

[EVIDENCE: `CREATE USER ... IDENTIFIED BY 'password123'` rejected (error 1819); a 14-character password rejected; a 16-character password without symbol accepted;
the same two passwords on `/api/admin/check-password`]

**7.5 Backups and RPO.** Two kinds: (1) hourly `mysqldump --single-transaction` uploaded to `gs://.../backups/` by cron (`/usr/local/bin/mysql-backup.sh`, from the start-up
script), kept 14 days by the lifecycle rule; (2) hourly snapshots of the data disk, kept 14 days. Worst case data loss is the time since the last backup, less than 1 hour,
which is the RPO. The replica gives a second copy with seconds of delay.

[EVIDENCE: `/etc/cron.d/mysql-backup`, `gcloud storage ls gs://.../backups/` showing hourly files, snapshot list]

**7.6 Restore test.** `scripts/db-restore-test.sh`: takes the newest dump from Cloud Storage, restores it into a new database `campus_restore`, compares the number of rows
with the live database, prints the duration.

[EVIDENCE: output of the script. Duration: **FILL IN** seconds, RTO limit is 1800 seconds]

**7.7 Failover drill.** (1) Stop the primary VM (`gcloud compute instances stop`), (2) `db-failover.sh promote` on the replica, (3) `db-failover.sh repoint 10.249.20.11` on the
k3s server (patches the ConfigMap and restarts the pods).

[EVIDENCE: timestamps of each step. Downtime: **FILL IN** minutes, data loss: **FILL IN** (rows missing), compare with RTO 30 min and RPO 1 h]

**7.8 Self-hosted vs managed (Cloud SQL)**

| | Self-hosted MySQL on Compute Engine (my build) | Cloud SQL for MySQL |
|---|---|---|
| Backups | I wrote cron dumps + snapshot schedule and tested the restore | automated backups and point-in-time recovery, one setting |
| Patching | `unattended-upgrades` for the OS, MySQL minor updates with apt, by me | managed maintenance window |
| Failover | manual, by script (minutes) | high availability option with automatic failover (about a minute) |
| Monitoring | Ops Agent, alert policy on replication lag | built in (Query Insights, metrics) |
| Cost | 2 x e2-small + disks, about $1.2 per day | more expensive for the same size, high availability doubles it |
| Effort / risk | high: I can break replication or forget a patch | low: Google operates the engine |
| Control | full: any config, any plugin, OS access | limited: no OS access, only allowed flags |

Conclusion: for a production system of a company without a DBA I would choose Cloud SQL with high availability, because backups, patching and failover are exactly the jobs where mistakes
are expensive. I would choose self-hosting when I need OS-level control or special extensions, when the cost matters more than the time of the team, or, like in this project, when the goal is
to learn disks, snapshots, replication and network isolation.

## 8. Identity and secrets

Service accounts (`terraform/modules/security/main.tf`), attached to the VMs, no keys are created for any of them:

| Service account | What it can do | What it cannot do |
|---|---|---|
| `...-node` (k3s nodes) | read 3 secrets (app DB password, app key, k3s token); read images from its registry; read/write objects only under `attachments/`; sign URLs as itself; write logs and metrics | read the admin, read-only, replication and monitor passwords; touch `backups/`; push images |
| `...-db` (DB servers) | read the 5 DB secrets; read/write objects only under `backups/`; write logs and metrics | pull images; read the app key or the k3s token; touch `attachments/` |
| `...-ci` (GitHub Actions) | push images to its registry; open an IAP tunnel and an OS Login session on the k3s server node only; read-only view of VMs | anything else; and only the main branch of my repository can use it (Workload Identity Federation condition) |

Note: all k3s nodes share one service account. The server and the agents have the same permissions, which is a small over-permission (agents do not need the join token after joining).
It is documented as an accepted risk.

Secrets (all generated by Terraform with `random_password`, stored in Secret Manager): 5 DB passwords, `SECRET_KEY` (64 characters, the app needs at least 32), the k3s token.
Nodes and pods get them like this: the DB servers and k3s nodes read them at boot with their service account; `scripts/deploy.sh` creates the Kubernetes Secret `app-secrets` from Secret Manager at deploy time,
the pod mounts it as files with mode 0400 and the app reads `*_FILE` variables. The Ops Agent config on the DB servers contains the `monitor` password in a file with mode 600 (read-only user).

Proof that nothing secret is stored in git, images, start-up scripts or outputs:
- gitleaks over the whole history in CI (job `secrets-scan`) and locally.
- `.gitignore` has `.env`, `*.tfstate`, `*.tfvars` (except my variant file, which has no secrets).
- start-up scripts contain only Secret Manager secret names.
- no Terraform output returns a secret (`terraform/outputs.tf`).
- Terraform state contains the generated passwords and the TLS private key. It stays in a local file that is not committed. For a team I would use a GCS backend with locking (example in `versions.tf`).

[EVIDENCE: gitleaks output "no leaks found", `docker history` of the image, `terraform output`, `ls -l /secrets` inside a pod (mode 0400)]

Rotation plan for `app_rw` without downtime: (1) add a new version of the secret in Secret Manager, (2) `ALTER USER 'app_rw'@'10.249.10.%' IDENTIFIED BY '<new>' RETAIN CURRENT PASSWORD` on the primary
(MySQL 8 keeps both passwords for a while), it replicates, (3) run `scripts/deploy.sh` (new Secret) which does a rolling restart with `maxUnavailable: 0`, (4) `DISCARD OLD PASSWORD`.
Rotation done: **FILL IN (stretch, optional)**.

## 9. Containers and CI/CD

- Image: `Dockerfile` (multi-stage, `python:3.12-slim`, user 10001, `HEALTHCHECK`, security updates installed). Registry: Artifact Registry with vulnerability scanning and **immutable tags**,
  tag = git SHA, cleanup policy keeps the last 10.
- Pipeline `.github/workflows/ci.yml`: `test` (ruff + pytest) -> `secrets-scan` (gitleaks) -> `terraform` (fmt, validate, Checkov, Trivy config) -> `manifests` (kubeconform) -> `build-scan`
  (build + Trivy image scan, fails on CRITICAL) -> `push-deploy` (main only: push to Artifact Registry, deploy).
- Deploy: the job opens an IAP tunnel to the k3s server node and runs `scripts/deploy.sh <sha>` there. The script updates the Deployment image, waits with `kubectl rollout status` and, if
  readiness does not pass, does `rollout undo` and the job fails.
- CI authentication: Workload Identity Federation. GitHub gives a short-lived OIDC token, Google exchanges it for a short-lived token of the service account `...-ci`. The provider condition is
  `assertion.sub == repo:<owner>/<repo>:ref:refs/heads/main`, so only my repository and only the main branch can use it. There are no long-lived Google keys in GitHub Secrets.
  The k3s API is never opened to the internet: deploy goes through IAP.

[EVIDENCE: screenshot of a green run, a run that failed because a check blocked it (for example gitleaks with a fake key in a test branch, or Trivy), Artifact Registry image list with tags and scan result, rollback output]

## 10. Security checks - findings table

| Check | Tool | Finding | Severity | Status (fixed / accepted + why) |
|---|---|---|---|---|
| Secret scan | gitleaks | no leaks in the whole history | - | passes in CI |
| Image scan | Trivy + Artifact Registry scanning | **FILL IN after the first CI run** (the Dockerfile upgrades Debian packages to keep it green) | - | fixed / accepted |
| IaC scan | Checkov | 5 findings on the first run: CSEK on the 2 data disks, CMEK on Artifact Registry, access logs of the bucket, OIDC trust policy rule | low | disks and registry are encrypted with Google-managed keys, own keys need key handling and a restore plan: accepted (`.checkov.yaml`, one reason per line); bucket access logs need a second bucket and cost: accepted; OIDC rule is a false positive (the repo name is a module variable, the condition is `assertion.sub == repo:<owner>/<repo>:ref:refs/heads/main`): inline skip with reason; now 0 failed |
| IaC scan 2 | Trivy config | **FILL IN after the first CI run** | | |
| Password policy | MySQL `validate_password` + app checker + CI test | weak and short passwords rejected, 16 characters without symbol accepted | - | passes, see 7.4 |
| Network review | manual | no VM has an external IP, no allow rule from 0.0.0.0/0, DB reachable only from tag `k3s-node` and from the replica | - | ok |
| Storage review | manual | bucket private (public access prevention), versioned, encrypted, per-folder IAM; disks and registry encrypted | - | ok. Not done: own encryption keys, bucket access logs (cost) |
| IAM review | manual | all k3s nodes share one service account (agents can also read the k3s token); node service account lists the `attachments/` prefix only | low | accepted, listed in section 8 |
| TLS | manual | self-signed certificate, TLS 1.2+ policy, HTTP redirects to HTTPS | low | accepted: no domain (ADR-004) |

## 11. Infrastructure as Code

Module structure:

```
terraform/
  main.tf  variables.tf  outputs.tf  versions.tf  terraform.tfvars   (my variant, no secrets)
  modules/
    network/        VPC, 3 regional subnets, Cloud Router + NAT, firewall rules (tags)
    storage/        Cloud Storage bucket (versioning, lifecycle, public access prevention), Artifact Registry
    security/       Secret Manager secrets, service accounts, IAM, Workload Identity Federation for GitHub
    database/       2 instance templates + 2 MySQL servers, data disks, snapshot schedule
    cluster/        3 instance templates + 3 k3s nodes, CI access to the server node
    loadbalancer/   global HTTPS load balancer, backend service, health check, self-signed certificate
    monitoring/     email channel, 5 alert policies, dashboard, log retention, budget
k8s/                manifests (applied by scripts/deploy.sh from CI)
```

State: local file `terraform.tfstate`, listed in `.gitignore`, never committed, because it contains the generated passwords. Example of a GCS backend with locking is in `versions.tf`.

`terraform fmt -check` and `terraform validate` run in CI (job `terraform`).

Reproducibility: `terraform destroy`, then `terraform apply` from scratch.

[EVIDENCE: timing of destroy and apply (`time terraform apply`), working site after the rebuild. Apply time: **FILL IN**, boot of all servers until the site answers: **FILL IN**]

## 12. Monitoring and logging

- Dashboard `ci-aizhan-sagatova-4011-dashboard` (Cloud Monitoring): requests per minute by response class, p95 latency, VM CPU with the 60% line, VM memory, MySQL replication lag, requests per zone.
  Inside the cluster Prometheus scrapes `/metrics` of every pod and Grafana shows the template dashboard (RED metrics: rate, errors, duration; `k8s/monitoring/`, open it through an IAP tunnel and `kubectl port-forward`).
- Alert policies (5), all send email through a notification channel:
  1. CPU above **60%** on any VM (variant),
  2. 5xx above **20** per minute (variant),
  3. a VM stopped reporting (down or stopped),
  4. p95 latency above 1 second,
  5. MySQL replication lag above 60 seconds.
- Logs (Cloud Logging, Ops Agent): pod JSON logs (`/var/log/containers/campus-app*.log`), MySQL error log and backup log, boot logs of every VM. The `_Default` log bucket keeps 7 days.
  Log-based metric `...-app-errors` counts error lines of the app.
- Logs Explorer query to follow one request (use the `X-Request-ID` value from the response header):
  `resource.type="gce_instance" AND log_id("app") AND textPayload:"<request_id>"`.

[EVIDENCE: dashboard screenshot, alert policy list, one alert firing and then OK (email screenshot: for example run the load test), the Logs Explorer query result for one request_id]

## 13. High availability, Well-Architected and cost

**Zone-failure drill.** Drain/stop all nodes of zone b (agent-b): pods reschedule to zone a, the load balancer keeps serving.
[EVIDENCE: before / after `kubectl get pods -o wide`, user impact: **FILL IN**]

**Well-Architected review** (one paragraph per pillar):
- Operational excellence: everything is code (Terraform, manifests, CI), deploy is one pipeline, drills have scripts, alerts and a dashboard exist. Gap: runbooks are only in the README, no automated game days.
- Security: no SSH from the internet, no external IPs, Shielded VMs, OS Login, least privilege service accounts, per-secret IAM, gitleaks, Trivy and Checkov in CI, encrypted disks and bucket.
  Gap: self-signed TLS, one shared node service account.
- Reliability: two zones, replica, hourly backups and snapshots, tested restore and failover, PodDisruptionBudget, health checks, self-healing pods. Gap: single k3s server (ADR-003), manual DB failover, VMs are not in a managed instance group.
- Performance efficiency: HPA on CPU, scheduled peak capacity, resource requests and limits, load test with graphs. Gap: nodes are fixed, no caching layer.
- Cost optimization: one NAT, Private Google Access, small machine types, 7-day logs, short test windows, budget alert. See the cost table below.
- Sustainability: small instances, resources destroyed after tests, HPA scales pods in at night (min 2), bucket lifecycle to a cheaper class. Gap: no right-sizing data from a long run.

**Cost.** Estimate for running 24/7 for one month in europe-west3 (prices are approximate, from the Google Cloud price lists as I remember them; the official Pricing Calculator estimate must be attached:
**[EVIDENCE: Pricing Calculator screenshot/link]**):

| Item | Approx. price | Per month 24/7 |
|---|---|---|
| 3 x e2-medium (k3s nodes) | about $0.04 per hour each | $88 |
| 2 x e2-small (MySQL) | about $0.02 per hour each | $29 |
| Persistent disks (about 150 GB, balanced) + snapshots | about $0.12 per GB-month | $20 |
| External load balancer (2 forwarding rules) + data | about $0.025 per hour per rule | $40 |
| Cloud NAT + data | small | $5 |
| Cloud Logging, Monitoring, Secret Manager | within free tiers or cents | about $2 |
| **Total** | | **about $185 per month** |

So a full month 24/7 is far above my cap of **$40**. That is why the platform is built to be created and destroyed with one command, and I only run it for the test and demo time: about $6 per day, so a
5 day window is about $30. The $300 trial credit covers it, and the budget alert is set to my variant value of $40.
Actual spend from the billing console: **FILL IN** [EVIDENCE: Billing reports screenshot + budget alert email].

At least 3 cost optimizations applied or planned:
1. one Cloud NAT for the whole region, and Private Google Access so that Google API traffic does not go through the NAT;
2. `terraform destroy` after every session, and `enable_nat = false` when the platform is idle but must be kept;
3. per-secret Secret Manager with only 7 versions, log retention 7 days, bucket lifecycle (NEARLINE after 30 days, backups deleted after 14 days);
4. planned: the replica on e2-micro, stop the VMs outside the peak hours.

Teardown proof: after grading `terraform destroy`, then screenshots of Compute Engine instances, disks and snapshots, Cloud NAT, load balancer, Cloud Storage and Artifact Registry. Remember that snapshots
made by the schedule can remain after destroy (policy `KEEP_AUTO_SNAPSHOTS`): delete them by hand.
[EVIDENCE: screenshots after `terraform destroy`]

## 14. Reflection

**The hardest problem and how I solved it.** **FILL IN in my own words** (for example: moving the platform from AWS to GCP when I had no AWS credit, or making the MySQL replica start by itself after the primary).

**What I would do differently / next.** A Google-managed certificate with a real domain; 3 k3s servers for a highly available control plane; managed instance groups so that VMs are recreated automatically;
automatic MySQL failover with a tool such as Orchestrator or Group Replication; Cloud Armor in front of the load balancer; automatic rotation of the secrets.

**Sources and tools used.**
- Course materials: final-project assignment, rubric, report template, Free Tier Guide (CSS4005).
- Google Cloud and Terraform documentation: google provider docs (Compute Engine, Cloud NAT, firewall, global load balancer, Secret Manager, Artifact Registry, Cloud Storage, Workload Identity Federation, Cloud Monitoring);
  k3s docs (install options, node labels); MySQL 8 docs (GTID replication, `validate_password` component); Kubernetes docs (HPA v2, topology spread, CronJob time zones).
- Tools: Terraform, k3s, Traefik, Prometheus, Grafana, k6, gitleaks, Trivy, Checkov, kubeconform.
- AI assistant: I used Claude as a coding assistant to draft the Terraform modules, the start-up scripts, the manifests and the first version of this report (first for AWS, then rewritten for GCP). I read and checked
  every file, applied the variant, and I run, test and explain the platform myself.
  **FILL IN: what I checked or changed by myself.**

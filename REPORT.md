# CSS4005 Final Project Report

Platform: Hackathon teams (campus-app) on AWS (AWS Academy Learner Lab), built with Terraform and k3s.

> How to read this report. Every section says what I built and points to the exact file in the repository.
> The command outputs in the code blocks are copied from the running platform (scripts in `scripts/collect-evidence.sh`,
> `drill-evidence.sh`, `loadtest-evidence.sh`, `failover-evidence.sh`, times are UTC on 17 December 2026).
> The pictures are screenshots of the AWS console and the app (folder `screenshots/`). Resource names start with my prefix `ci-aizhan-sagatova-4011`.

## 0. Cover

| | |
|---|---|
| Student | Sagatova Aizhan, student ID: s23067570 |
| Course | CSS4005 Cloud |
| Track | AWS Academy Learner Lab (course account, budget $50), see section 1.1 for the differences |
| Region / zones | us-east-1 (N. Virginia), zones us-east-1a and us-east-1b |
| Repository | https://github.com/dnywlsn/css4005-final-project (public) |
| Demo video (if torn down) | not needed, the platform is running for the defence |
| Submission date | 2026-12-18 |

## 1. Variant applied

| Field | My value | Where it is applied (file / screenshot) |
|---|---|---|
| theme | Hackathon teams (items are teams: title = team name, description = project idea) | `terraform/terraform.tfvars` (`theme`), ConfigMap `APP_NAME` in `k8s/configmap.yaml`; load test creates "team N" items in `loadtest/k6.js` |
| resource_prefix | ci-aizhan-sagatova-4011 | every resource name and the `Project` tag (`provider "aws" default_tags` in `terraform/versions.tf`) |
| vpc_cidr | 10.249.0.0/16 | `terraform/modules/network/main.tf` (6 subnets cut with `cidrsubnet`) |
| traffic_pattern | scheduled-peaks | `k8s/scheduled-peaks.yaml` (CronJobs raise HPA minimum before the peak) + HPA target tracking in `k8s/hpa.yaml`; load test `loadtest/k6.js` |
| rpo | 1 h | hourly logical backup to S3 (cron in `db.sh.tftpl`); the replica is a second copy with seconds of delay. Hourly EBS snapshots (DLM) are NOT used, see 1.1 |
| rto | 30 min | restore test and failover drill, timed in sections 7.6 and 7.7 |
| monthly_budget_usd | 40 | AWS Budgets is blocked in the Learner Lab, so the limit is the Learner Lab budget ($50 total) and the cost table in section 13 |
| db_engine | mysql | MySQL 8 on EC2, primary + replica, `terraform/modules/database/` |
| clickhouse_required | no | no ClickHouse node, `CLICKHOUSE_URL` is not set |
| cluster | k3s-fixed-3-nodes | `terraform/modules/cluster/main.tf` (1 server + 2 agents, 3 launch templates) |
| hpa_cpu_target | 60 | `k8s/hpa.yaml` (`averageUtilization: 60` from the variable `hpa_cpu_target`) |
| password_min_length | 16 | MySQL `validate_password.length` in `db.sh.tftpl`, app env `PASSWORD_MIN_LENGTH`, CI test `tests/test_app.py` |
| password_require_symbol | no | MySQL `special_char_count = 0`, app `PASSWORD_REQUIRE_SYMBOL=false` (I changed `app/security.py` so that the symbol rule is optional), CI test |
| alert_cpu_pct | 60 | CloudWatch alarm `cpu` in `terraform/modules/monitoring/main.tf` (and the HPA target is the same 60) |
| alert_5xx_per_min | 20 | CloudWatch alarm `errors_5xx` (Sum per 60 s above 20) |
| backup_retention_days | 14 | S3 lifecycle rule `backups` (expire after 14 days), binlog expire 14 days |

Proof that the prefix is in every name (output of `aws ec2 describe-instances` filtered by the tag `Project`, from `scripts/collect-evidence.sh`):

```
ci-aizhan-sagatova-4011-db-replica   t3.small  us-east-1b  10.249.21.10  no public IP  IMDSv2 required
ci-aizhan-sagatova-4011-agent-b      t3.small  us-east-1b  10.249.11.10  no public IP  IMDSv2 required
ci-aizhan-sagatova-4011-server       t3.small  us-east-1a  10.249.10.10  no public IP  IMDSv2 required
ci-aizhan-sagatova-4011-agent-a      t3.small  us-east-1a  10.249.10.11  no public IP  IMDSv2 required
ci-aizhan-sagatova-4011-db-primary   t3.small  us-east-1a  10.249.20.10  no public IP  IMDSv2 required
```

`terraform plan` said `Plan: 104 to add, 0 to change, 0 to destroy` and the first apply created all of it.

### 1.1 Differences caused by the AWS Academy Learner Lab

I had no own AWS account with credits (the free account showed $0 everywhere and a GCP free trial needed a $25 prepayment),
so I built the platform in the AWS Academy Learner Lab of the course. The Learner Lab has fixed rules, and the first design
(own IAM roles, OIDC, Budgets, DLM) had to be changed. All changes are in the git history (commit "Switch back to AWS and adapt Terraform to AWS Academy Learner Lab").

| Original design | What the Learner Lab allows | What I did |
|---|---|---|
| IAM roles per tier (node role, db role) with least privilege | cannot create IAM roles, users or OIDC providers | all instances use the pre-made `LabInstanceProfile` (role `LabRole`), looked up with `data "aws_iam_instance_profile"`. Separation between tiers is done by security groups, NACL, MySQL users and SSM parameter paths, but NOT by IAM (see section 8 and 10) |
| GitHub Actions deploys with OIDC role | no OIDC provider possible | CI (tests, scans) still runs in GitHub; the deploy is done by me from AWS CloudShell: build image, push to ECR with the git SHA as tag, then `aws ssm send-command` runs `scripts/deploy.sh <sha>` on the k3s server. No SSH. The job `push-deploy` in `ci.yml` stays disabled by a repository variable |
| AWS Budgets alarm | Budgets not available | the Learner Lab shows "Used $X of $50" in its console, the cost table is in section 13 |
| DLM hourly EBS snapshots | DLM role cannot be created | not used. RPO 1 h is met by the hourly `mysqldump` to S3 and by the replica |
| `aws_s3_bucket` resource | a service control policy denies `s3:GetBucketObjectLockConfiguration`, so the provider fails when it reads the bucket | the bucket was created once by Terraform, then it is read with `data "aws_s3_bucket"` and the settings (versioning, lifecycle, encryption, public access block) are separate resources |
| region eu-central-1 | only us-east-1 and us-west-2 | us-east-1, zones a and b |
| session | the lab stops after about 4 hours | I press Start Lab again, the resources and the budget stay |

These are limits of the lab account, not design choices. In a real account I would keep the original design (ADR-006).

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
    CloudWatch (logs, alarms, dashboard), SNS (email)
    Deploy: CloudShell --> ECR push + SSM Run Command on the k3s server (LabRole, no SSH)
```

The diagram above is the architecture that is running now (ASCII, so it is always in sync with the repository).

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

**ADR-006: Deploy by SSM Run Command from CloudShell instead of OIDC from GitHub Actions**
- Context: the Learner Lab does not let me create an OIDC provider or an IAM role for GitHub.
- Decision: the pipeline in GitHub does tests, secret scan and IaC scan; the image is built and pushed from CloudShell, the deploy
  is `aws ssm send-command` to the k3s server, which runs `scripts/deploy.sh` (it checks out the git SHA, refreshes the ECR pull
  secret, creates the Kubernetes Secret from SSM, applies the manifests and rolls back on failure).
- Alternatives considered: long-lived AWS keys in GitHub Secrets (rejected, it is exactly what the project forbids); opening the k3s API to the internet (rejected).
- Consequences: no open port and no key anywhere, but the deploy is a manual step. In a real account I would switch on the OIDC job already written in `ci.yml`.

## 3. Networking

Subnet plan (all carved from 10.249.0.0/16 by `cidrsubnet`, file `terraform/modules/network/main.tf`):

| Tier | Zone | CIDR | Route table / default route |
|---|---|---|---|
| public | a (us-east-1a) | 10.249.0.0/24 | `rt-public`: 0.0.0.0/0 to Internet Gateway |
| public | b (us-east-1b) | 10.249.1.0/24 | `rt-public`: 0.0.0.0/0 to Internet Gateway |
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

VPC resource map from the AWS console (6 subnets in two zones, 4 route tables: `rt-public`, `rt-app`, `rt-db` and the default one):

![VPC resource map](screenshots/vpc-resource-map.png)

DB port. The database servers have no public IP (see the instance table in section 1) and `db-sg` accepts 3306 only from `node-sg`,
so the internet has no route and no rule to reach it. From a k3s node it works (output of `scripts/collect-evidence.sh`):

```
10.249.20.10:3306 reachable from the node
```

Note about port 22: the Ubuntu image has `sshd` listening inside the OS (it is in the `ss -tulpn` output in section 4), but no security group
has a rule for port 22 and the servers have no public IP, so it cannot be reached from anywhere. I did not remove sshd. I use Session Manager (SSM).

## 4. Compute, Linux and the Kubernetes cluster

**Launch templates and start-up scripts.** Every VM role has its own launch template and a user data script,
so a VM comes up fully configured with no manual step:

- k3s nodes: `terraform/modules/cluster/main.tf` + `templates/node.sh.tftpl` (3 templates: server, agent-a, agent-b)
- DB servers: `terraform/modules/database/main.tf` + `templates/db.sh.tftpl` (2 templates: primary, replica)

EC2 console: the five running servers (status checks 3/3). The five terminated ones are the servers that Terraform replaced during my rebuild tests.

![EC2 instances](screenshots/ec2-instances.png)

**Hardening.**
- Services run as non-root: the app container uses user 10001 (`Dockerfile`, `securityContext` in
  `k8s/deployment.yaml`); `mysqld` runs as the `mysql` user; k3s runs as root as designed, but the app does not.
- Patching: `unattended-upgrades` is installed and enabled on every VM (first lines of both scripts).
- Remote access without public SSH: SSM Session Manager (role `AmazonSSMManagedInstanceCore`), VMs have no
  public IP and no key pair. IMDSv2 is required on all VMs.
- No keys or passwords in user data: the scripts only read SSM parameters with the instance role.
  The boot log is mode 600.

Output from the running servers (`scripts/collect-evidence.sh`):

```
k3s service: active          mysql service: active
tcp LISTEN 127.0.0.1:6444 k3s-server     (the k3s API is not on a public address)
tcp LISTEN 0.0.0.0:22     systemd        (sshd, no security group rule, see section 3)
tcp LISTEN 0.0.0.0:3306   mysqld         (primary, only the app nodes and the replica are allowed by db-sg)
data disk: nvme1n1 10G mounted on /var/lib/mysql, root disk nvme0n1 12G (two different volumes)
```

**Cluster (variant k3s-fixed-3-nodes).** Built by Terraform: 1 server + 2 agents over 2 zones. Agents join with
the token read from SSM. Because k3s has no cloud controller, the script sets the zone label by hand
(`--node-label topology.kubernetes.io/zone=<az>`).

```
NAME              STATUS   ROLES                  VERSION        ZONE
ip-10-249-10-10   Ready    control-plane,master   v1.31.4+k3s1   us-east-1a
ip-10-249-10-11   Ready    <none>                 v1.31.4+k3s1   us-east-1a
ip-10-249-11-10   Ready    <none>                 v1.31.4+k3s1   us-east-1b
```

**Workload** (`k8s/`):
- Deployment `campus-app`: 2 replicas (HPA 2 to 6), requests 100m CPU / 128Mi, limits 500m / 256Mi,
  liveness probe `/healthz`, readiness probe `/readyz`, startup probe, non-root user 10001, read-only root
  file system, all capabilities dropped, rolling update with `maxUnavailable: 0`.
- Zone spreading: `topologySpreadConstraints` on `topology.kubernetes.io/zone` (maxSkew 1, DoNotSchedule) and on hostname.
- Service `campus-app` + Ingress (Traefik, class `traefik`) behind the ALB; ConfigMap `campus-app-config`
  for normal settings; PodDisruptionBudget (minAvailable 1) for drains.
- Secret `app-secrets` is created at deploy time by `scripts/deploy.sh` from SSM Parameter Store (never in git),
  and mounted as files (`DB_PASSWORD_FILE`, `SECRET_KEY_FILE`) with mode 0440 and `fsGroup: 10001`. At first I used mode 0400, but then the non-root app user could not read the files (the pods crashed with `PermissionError: [Errno 13] ... /secrets/secret_key`), so I gave the group read access and made the app group the owner group of the volume.
- The image comes from ECR; the pull secret `ecr-pull` is made at deploy time and renewed every 6 hours by cron.

```
NAME                          READY   STATUS    NODE
campus-app-77cd74549f-6svm4   1/1     Running   ip-10-249-10-10   (zone a)
campus-app-77cd74549f-ktpjv   1/1     Running   ip-10-249-11-10   (zone b)
grafana-...                   1/1     Running   ip-10-249-11-10
prometheus-...                1/1     Running   ip-10-249-10-10
inside a pod:  uid=10001(app) gid=10001(app)   /secrets/db_password, /secrets/secret_key (root:app)
```

**HPA** with my variant target 60% CPU (`k8s/hpa.yaml`, min 2, max 6).

```
campus-app   Deployment/campus-app   cpu: 4%/60%    MINPODS 2   MAXPODS 6   REPLICAS 2    (before)
campus-app   Deployment/campus-app   cpu: 137%/60%  MINPODS 2   MAXPODS 6   REPLICAS 4    (during, 1 min after the start)
campus-app   Deployment/campus-app   cpu: 61%/60%   MINPODS 2   MAXPODS 6   REPLICAS 6    (during, steady)
```
Details in section 5.

**Rolling update and rollback.** A new commit on main builds a new image tag (git SHA); `deploy.sh` applies it
and waits with `kubectl rollout status`. With `maxUnavailable: 0` there are no failed requests. Rollback with
`scripts/rollback.sh` (`kubectl rollout undo`).

Rolling update with a `curl` loop: during `kubectl rollout restart` (twice, in the drills below) the loop got 200 every time. The deployment
history shows revision 1 after a clean build. On a failed rollout `deploy.sh` rolls back automatically: this happened on my first deploys
(the secret file permission bug above): the output was `ROLLOUT FAILED -> rollback`, and the site was not changed.

**Node / zone failure drill** (`scripts/drill-node.sh`): `kubectl cordon` + `kubectl drain agent-b`, pods
move to the other nodes, the site keeps answering.

Real run (`scripts/drill-evidence.sh`, 19:25 UTC). Step A: I deleted one app pod (`kubectl delete pod`); after 20 seconds a new pod
was running on another node (`ip-10-249-10-11`). Step B: `drill-node.sh ip-10-249-11-10` (the whole zone b agent).

```
node/ip-10-249-11-10 cordoned ... evicting pod campus/campus-app-77cd74549f-ktpjv ... node/ip-10-249-11-10 drained
campus-app-77cd74549f-k9786   1/1 Running   ip-10-249-10-11
campus-app-77cd74549f-tgxvk   0/1 Pending    (no node)
FailedScheduling: 1 node(s) were unschedulable, 2 node(s) didn't match pod topology spread constraints
```

What the user saw: a `curl` every 0.5 s to `/readyz` through the ALB for the whole 2 minutes: **230 requests, 230 answers with HTTP 200, 0 errors**.

An honest finding: after the drain one of the two pods stayed Pending, because my spread rule (`maxSkew 1`, `DoNotSchedule`
on the zone) does not allow two pods in zone a when zone b has none. The site worked on the single remaining pod. After `kubectl uncordon`
the second pod came back in zone b. If I wanted both pods to stay up during a zone loss, I would change `DoNotSchedule` to `ScheduleAnyway`
for the zone rule. I kept it, because the spread across zones matters more for my variant than having two pods during a zone failure that lasts minutes.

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

Load test that I really ran (`scripts/loadtest-evidence.sh`, 19:29 to 19:33 UTC): 40 parallel clients for 4 minutes, each loop does a POST (creates a team)
and a GET (list). I used plain `curl` from CloudShell instead of k6 (no k6 binary in CloudShell, the numbers are the same kind).

```
requests: 19860   HTTP 200: 9930   HTTP 201: 9930   errors: 0
latency: p50 = 0.26 s   p95 = 0.47 s   max = 0.80 s
```

Scale-out and scale-in (HPA target 60%, min 2, max 6), from `kubectl get hpa` every 20 s:

| Time (UTC) | CPU / target | Pods |
|---|---|---|
| 19:29:28 (idle) | 4% / 60% | 2 |
| 19:30:09 (load starts) | 9% / 60% | 2 |
| 19:30:29 | 137% / 60% | 4 |
| 19:30:49 | 140% / 60% | 5 |
| 19:31:30 | 67% / 60% | 6 |
| 19:32:11 to 19:33:53 | 54% to 61% / 60% | 6 (max) |
| 19:34:14 (load ends) | 13% / 60% | 6 |
| 19:36:16 | 3% / 60% | 2 (scaled in) |

So the cluster went from 2 to 6 pods in about 1.5 minutes and came back to 2 pods about 2.5 minutes after the end of the load (the
HPA waits before scaling in). 40 clients were enough to reach the maximum of 6 pods, so I did not need 150 clients.
All CloudWatch alarms stayed OK, because the node CPU (the alarm uses the node, not the pod) did not cross 60%.

Self-healing: see the pod delete and the zone b drain in section 4 (230 of 230 requests answered). The three nodes are also recreated by
`terraform apply` from their launch templates: when I replaced the database servers, Terraform also recreated the three k3s nodes, and the
cluster was ready again 2 minutes after the command (3 nodes Ready).

- HTTPS: self-signed certificate (ADR-004). Browser warning is expected.

```
$ curl -sk https://ci-aizhan-sagatova-4011-alb-....us-east-1.elb.amazonaws.com/readyz
{"ready":true,"checks":{"db":true,"storage":true}}
$ curl -skI http://<alb>/          ->  HTTP/1.1 301 Moved Permanently   (HTTP redirects to HTTPS)
target health: all 3 nodes healthy
```
The app in the browser over HTTPS (the browser says "not secure" because of the self-signed certificate, ADR-004). The page shows my student ID and the pod that answered:

![App over HTTPS](screenshots/app-https.png)

Target group of the ALB: 3 targets, all healthy, in 2 zones:

![ALB target health](screenshots/alb-target-health.png)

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
another volume. Hourly EBS snapshots with Data Lifecycle Manager are NOT used, because the Learner Lab cannot create the DLM role (section 1.1). The data is protected
by the hourly dump to S3 (kept 14 days) and by the replica.

```
versioning: Enabled
public access block: BlockPublicAcls, IgnorePublicAcls, BlockPublicPolicy, RestrictPublicBuckets all true
encryption: SSEAlgorithm AES256
lifecycle rules: attachments (Enabled), backups (Enabled), cleanup-delete-markers (Enabled)
lsblk on the primary: nvme1n1 10G -> /var/lib/mysql (data),  nvme0n1 12G (OS)
```
I did not test the presigned URL with `curl` in the report run (I show it live in the demo if asked).

## 7. Self-hosted database

**7.1 Engine and placement.** MySQL 8 (Ubuntu 24.04 package) on t3.small. Primary 10.249.20.10 in zone a, replica
10.249.21.10 in zone b. Asynchronous replication with GTID (`SOURCE_AUTO_POSITION=1`), `SOURCE_SSL=1`, the replica is
`read_only` and `super_read_only`. The replica reports its lag every minute as the CloudWatch metric
`ReplicationLagSeconds` (alarm above 60 s).

After inserting 3 teams through the app (and later about 10000 rows with the load test):

```
primary:  server_id 1, gtid_mode ON, log_bin 1, read_only 0
replica:  server_id 2, gtid_mode ON, read_only 1, super_read_only 1
Source_Host: 10.249.20.10   Replica_IO_Running: Yes   Replica_SQL_Running: Yes   Seconds_Behind_Source: 0
Last_IO_Error: (empty)   Last_SQL_Error: (empty)
rows in campus.items: primary 3, replica 3 (before the load test); replica 9933 just before the failover drill
```

Bugs I found while building this (they are in the git history): (1) the start-up script is run with `umask 077`, so my MySQL config
file `zz-campus.cnf` was created readable only by root, and `mysqld` (user mysql) silently ignored it. The effect: MySQL listened only on
127.0.0.1, the GTID settings and `server_id` were missing (both servers had `server_id 1`), so the replica could not start replication
(`ERROR 1777 ... GTID_MODE = OFF`) and the app got `Connection refused`. The fix is `chmod 644` on the file right after it is written.
(2) the file was first named `99-campus.cnf`; I renamed it, but the real reason was the permissions. After the fix I recreated both DB servers
with Terraform (`-replace`) and the replica connected by itself on the first boot.

**7.2 ClickHouse.** Not required in my variant (clickhouse_required = no).

**7.3 Roles** (`db/mysql_roles.sql`, created by the start-up script):
- `admin`: all privileges on `campus`, only from localhost (I use it through SSM). The app never uses it.
- `app_rw`: SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX on `campus`, only from the app subnets (the app
  creates its tables at start). Max 50 connections.
- `app_ro`: SELECT only, from the app subnets. Max 10 connections.
- `repl`: REPLICATION SLAVE, only from the db subnets, `REQUIRE SSL`.

```
GRANT SELECT ON `campus`.* TO `app_ro`@`10.249.10.%`  (and 10.249.11.%)
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, INDEX, ALTER ON `campus`.* TO `app_rw`@`10.249.10.%`  (and 10.249.11.%)
GRANT REPLICATION SLAVE ON *.* TO `repl`@`10.249.20.%`  (and 10.249.21.%)
GRANT ALL PRIVILEGES ON `campus`.* TO `admin`@`localhost`

app_ro: INSERT INTO campus.items ...  ->  ERROR 1142 (42000): INSERT command denied to user 'app_ro'@'ip-10-249-11-10.ec2.internal' for table 'items'
app_rw: DROP TABLE campus.items       ->  ERROR 1142 (42000): DROP command denied to user 'app_rw'@'ip-10-249-11-10.ec2.internal' for table 'items'
```
Both denied actions were run from a pod inside the cluster (a temporary `mysql:8.0` pod), because these users may connect only from the app subnets.

**7.4 Password policy** (variant: min length 16, symbol not required). In MySQL the component `validate_password`
with `length=16`, `policy=MEDIUM`, `special_char_count=0` (so a symbol is not needed, but upper case, lower
case and a digit are). The app checker `POST /api/admin/check-password` uses `PASSWORD_MIN_LENGTH=16` and
`PASSWORD_REQUIRE_SYMBOL=false`. The CI test checks the same rule and that the passwords generated by Terraform
(24 characters, upper + lower + digit) satisfy it.

```
CREATE USER ... 'password123'        -> ERROR 1819 (HY000): Your password does not satisfy the current policy requirements
CREATE USER ... 'Abcdefghij1234'     -> ERROR 1819 (HY000)   (14 characters)
CREATE USER ... 'Abcdefghijk12345'   -> accepted            (16 characters, no symbol)

POST /api/admin/check-password {"password":"password123"}
  -> {"ok":false,"min_length":16,"require_symbol":false,"rules":{"min_length":false,"has_upper":false,"has_lower":true,"has_digit":true,"not_common":false}}
POST /api/admin/check-password {"password":"Abcdefghijk12345"}
  -> {"ok":true,"min_length":16,"require_symbol":false,"rules":{"min_length":true,"has_upper":true,"has_lower":true,"has_digit":true,"not_common":true}}
```

**7.5 Backups and RPO.** Two kinds: (1) hourly `mysqldump --single-transaction` uploaded to
`s3://.../backups/` by cron (`/usr/local/bin/mysql-backup.sh`, from the start-up script), kept 14 days by the lifecycle rule;
(2) not the EBS snapshots of my first design (DLM is not available in the Learner Lab, section 1.1). Worst case data loss
is the time since the last backup, less than 1 hour, which is the RPO. The replica gives a second copy with seconds of delay.

```
/etc/cron.d/mysql-backup:  0 */1 * * * root /usr/local/bin/mysql-backup.sh >> /var/log/mysql-backup.log 2>&1
s3://ci-aizhan-sagatova-4011-files/backups/:
  2026-12-17 19:00:06   873 campus-20261217T190001Z.sql.gz     (made by cron, on the hour)
  2026-12-17 19:20:35   980 campus-20261217T192032Z.sql.gz     (made by hand for the test)
```

**7.6 Restore test.** `scripts/db-restore-test.sh`: takes the newest dump from S3, restores it into a new
database `campus_restore`, compares the number of rows with the live database, prints the duration.

Output (the same steps as the script, run on the primary by `scripts/collect-evidence.sh`):

```
newest backup: campus-20261217T192032Z.sql.gz
rows in items (restored): 3
rows in items (live):     3
restore took 3 seconds (RTO limit: 1800 seconds)
```
It is fast because the database was small at that time. For a big database the time grows with the size, but even a 100 times bigger dump is far below 30 minutes.

**7.7 Failover drill.** (1) Stop the primary instance, (2) `db-failover.sh promote` on the replica,
(3) `db-failover.sh repoint 10.249.21.10` on the k3s server (patches the ConfigMap and restarts the pods).

Real run (`scripts/failover-evidence.sh`, UTC). A writer sends one `POST /api/items` per second through the ALB all the time.

| Step | Time | What |
|---|---|---|
| 1 | 19:45:09 | `aws ec2 stop-instances` on the primary |
| (first failed write) | 19:45:12 | HTTP 500, the app cannot reach the database |
| 2 | 19:45:50 to 19:45:52 | on the replica: `STOP REPLICA; RESET REPLICA ALL;` `read_only = 0` (I waited 40 s on purpose, like a person who first has to notice and decide) |
| 3 | 19:45:57 to 19:46:11 | `db-failover.sh repoint 10.249.21.10`: ConfigMap patched, rolling restart, `successfully rolled out` |
| (last failed write) | 19:46:04 | HTTP 404 while the pods were restarting |
| (writes work again) | 19:46:05 | HTTP 201 until the end |

Result: **writes were down for about 52 seconds** (19:45:12 to 19:46:04). Out of 83 write attempts, 38 got 201, 11 got 500, 32 got 404 (and 2 lost
connection, code 000). Data loss: the replica had 9933 rows before the drill, and 9971 after it. 9971 - 9933 = 38 = exactly the number of
successful writes, so **0 rows were lost** (RPO 1 h: met, RTO 30 min: met, the real time was about 1 minute because the steps are scripts).
In real life the time depends on how fast a person notices the failure (the 40 s wait is my guess for that), but even 20 minutes of delay would fit into the RTO.
After the drill I recreated both DB servers with Terraform (`-replace`) and deployed again, so the platform is back to primary + replica.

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

**Important difference (Learner Lab).** My design had separate roles per tier. The Learner Lab does not let me create IAM roles, so every instance
uses the same pre-made role `LabRole` through `LabInstanceProfile` (no access keys on servers, the role comes from the instance profile). The table
below is therefore what I **designed and wrote in the first version** (the Terraform is in the git history, commit `b5a9104`), and
the real running state is described after it. I am clear about this because the rubric asks for least privilege.

| Designed role | What it can do | What it cannot do |
|---|---|---|
| `...-node-role` (k3s nodes) | read SSM parameters `/prefix/app/*`, `/prefix/k3s/*` and `/prefix/db/app_rw_password`; pull images from its ECR repo; read/write objects only under `attachments/`; Session Manager; CloudWatch agent | read the admin/ro/repl DB passwords, touch `backups/`, push images, anything else |
| `...-db-role` (DB servers) | read SSM `/prefix/db/*`; read/write only `backups/*`; put the custom metric in its own namespace; Session Manager; CloudWatch agent | pull images, read app secrets or k3s token, touch `attachments/` |
| `...-github-actions` (CI, OIDC) | push images to its ECR repo; send a command (SSM Run Command) to instances tagged `Role=k3s-server` | anything from the main branch of other repos: the trust policy accepts only `repo:<my repo>:ref:refs/heads/main` |
| `...-dlm-role` | AWS managed DLM policy to create snapshots | everything else |

**What is running now:** one role `LabRole` for all five instances (it is broad: it can read all SSM parameters, all of S3 in the account, etc.).
So an attacker who gets a shell on an app node could read the DB admin password from SSM. What still limits the damage in my build:
the database is reachable only on 3306 from the app nodes (security groups and NACL), the app itself uses the limited MySQL user `app_rw`
(no DROP, shown in section 7.3), the admin MySQL user works only from localhost, nothing is reachable from the internet except the ALB 80/443,
and no long-lived keys exist. This is the biggest gap against least privilege and it is caused by the lab, not by my wish.

Note: all k3s nodes share one role. The server and the agents have the same permissions, which is a small
over-permission (agents do not need the join token after joining). It is documented as an accepted risk.

Secrets (all generated by Terraform with `random_password`, stored as SSM SecureString): 4 DB passwords
(`admin`, `app_rw`, `app_ro`, `repl`), `SECRET_KEY` (64 characters, the app needs at least 32), the k3s token.
Nodes and pods get them like this: the DB servers and k3s nodes read them at boot with the instance role;
`scripts/deploy.sh` creates the Kubernetes Secret `app-secrets` from SSM at deploy time, the pod mounts it as files
with mode 0440 (group read for the non-root app user) and the app reads `*_FILE` variables.

Proof that nothing secret is stored in git, images, user data or outputs:
- gitleaks over the whole history in CI (job `secrets-scan`) and locally.
- `.gitignore` has `.env`, `*.tfstate`, `*.tfvars` (except my variant file, which has no secrets).
- user data scripts contain only SSM parameter names.
- no Terraform output returns a secret (`terraform/outputs.tf`).
- Terraform state contains the generated passwords and the TLS private key. It stays in a local file that is
  not committed. For a team I would use an S3 backend with encryption and locking (example in `versions.tf`).

Inside a running pod (`kubectl exec`): `uid=10001(app) gid=10001(app)` and `/secrets/db_password`, `/secrets/secret_key` are files (links to the
secret volume, owner root, group app). `terraform output` shows only names and ids (ALB DNS, bucket name, instance ids, ECR URL, SNS topic), no secrets.
gitleaks and `docker history` are shown in the demo (and in the CI run of the repository, see section 9 and 10).

Rotation plan for `app_rw` without downtime: (1) generate a new password and write it to SSM as a new version,
(2) `ALTER USER 'app_rw'@'10.249.10.%' IDENTIFIED BY '<new>'` (the same for 10.249.11.%) on the primary, it replicates,
(3) run `scripts/deploy.sh` (new Secret) which does a rolling restart with `maxUnavailable: 0`. Existing
connections stay valid until the pods restart. To avoid the gap completely, MySQL 8 supports a second password
(`ALTER USER ... RETAIN CURRENT PASSWORD`), which I would use. Rotation was not done (stretch goal, I only describe the plan).

## 9. Containers and CI/CD

- Image: `Dockerfile` (multi-stage, `python:3.12-slim`, user 10001, `HEALTHCHECK`, security updates installed).
  Registry: ECR with scan on push and **immutable tags**, tag = git SHA, lifecycle keeps the last 10.
- Pipeline `.github/workflows/ci.yml`: `test` (ruff + pytest) -> `secrets-scan` (gitleaks) -> `terraform`
  (fmt, validate, Checkov, Trivy config) -> `manifests` (kubeconform) -> `build-scan` (build + Trivy image scan, fails on
  CRITICAL) -> `push-deploy` (main only: push to ECR, deploy).
- Deploy (what I really did, see ADR-006): from CloudShell I build the image, push it to ECR (tag = git SHA, here `2c99d37...`) and send
  `scripts/deploy.sh <sha>` to the k3s server with SSM Run Command, the script updates the
  Deployment image, waits with `kubectl rollout status` and, if readiness does not pass, does `rollout undo` and
  the job fails.
- CI authentication: in the own-account design GitHub OIDC gives a short-lived token that AWS exchanges for the role `...-github-actions`.
  The Learner Lab does not allow this, so the job `push-deploy` is switched off by a repository variable and I deploy by hand
  from CloudShell (ADR-006). There are no long-lived AWS keys in GitHub. The k3s API is never opened to the internet: deploy goes through SSM.

Real deploy log (first deploy, before the fix): `ROLLOUT FAILED -> rollback`, pods in `CrashLoopBackOff` with
`PermissionError: [Errno 13] Permission denied: '/secrets/secret_key'`. After the fix (`fsGroup: 10001`, mode 0440): `deployment "campus-app" successfully rolled out` and `== deploy ok ==`.
The CI runs are in the Actions tab of the public repository. The ECR repository `ci-aizhan-sagatova-4011-app` holds the images tagged with the git SHA.

## 10. Security checks - findings table

| Check | Tool | Finding | Severity | Status (fixed / accepted + why) |
|---|---|---|---|---|
| Secret scan | gitleaks | no leaks in the whole history | - | passes in CI |
| Image scan | Trivy (CI job `build-scan`) + ECR scan on push | see the screenshot of the CI run in section 9; the Dockerfile upgrades Debian packages before the build to keep it green | - | see CI |
| IaC scan | Checkov | 44 findings on the first run | mixed | 14 fixed (default SG without rules, explicit IMDSv2 and encrypted root disk on instances, EBS optimized, NACL range without 3389, multipart upload cleanup in lifecycle); 19 checks accepted in `.checkov.yaml` with a reason on every line (mostly cost: flow logs, KMS keys, detailed monitoring, WAF, ALB logs, 1 year log retention; false positives: role/SG attached through launch templates); now 0 failed |
| IaC scan 2 | Trivy config (CI job `terraform`) | see the CI run | | see CI |
| Password policy | MySQL `validate_password` + app checker + CI test | weak and short passwords rejected, 16 characters without symbol accepted | - | passes, see 7.4 |
| Network review | manual | only ALB 80/443 is open to the internet; NACL ephemeral range allowed from 0.0.0.0/0 on the db subnets (needed for NAT answers) | low | accepted: the security groups still block everything not listed |
| Storage review | manual | bucket private, versioned, encrypted, HTTPS only; EBS and ECR encrypted | - | ok. Not done: KMS keys, access logs (cost) |
| IAM review | manual | in the Learner Lab ALL five instances use one broad role `LabRole` (it can read every SSM parameter and S3 bucket of the account); I could not create separate roles | high (for a real system) | accepted because the lab forbids creating roles; compensated by network isolation and limited MySQL users, see section 8 |
| Port 22 | manual | `sshd` listens inside the OS, but no security group rule and no public IP | low | accepted, SSM is used |
| Resource count | Checkov | the Learner Lab version has no OIDC role, DLM role, Budgets, so a few Checkov checks (CKV2_AWS_5, CKV_AWS_144/145 etc.) show findings that were accepted in `.checkov.yaml` earlier | low | accepted with reasons |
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
    security/       SSM secrets, lookup of the pre-made LabInstanceProfile (no IAM roles in the lab)
    database/       2 launch templates + 2 MySQL servers, data disks
    cluster/        3 launch templates + 3 k3s nodes
    loadbalancer/   ALB, target group, self-signed certificate, listeners
    monitoring/     SNS, 7 alarms, dashboard, log groups, saved query
k8s/                manifests (applied by scripts/deploy.sh from CI)
```

State: local file `terraform.tfstate`, listed in `.gitignore`, never committed, because it contains the generated
passwords. Example of an S3 backend with locking is in `versions.tf`.

`terraform fmt -check` and `terraform validate` run in CI (job `terraform`).

Reproducibility: `terraform destroy`, then `terraform apply` from scratch.

What I really measured:
- First `terraform apply` from nothing: `Plan: 104 to add`. It stopped twice on lab restrictions (S3 object lock read denied by the SCP; `RunInstances`
  does not accept a security group in the launch template together with a network interface). I fixed both in the code and `apply` finished
  with `Apply complete!`. Those fixes are in the git history.
- Rebuild test: `terraform apply -replace` of the two DB servers. Terraform also recreated the three k3s nodes (they depend on the DB addresses).
  Started 00:07 (local time), the three nodes were `Ready` after about 2 minutes, the replica was already replicating (`IO Yes, SQL Yes, lag 0`) at about 3 minutes,
  the app was deployed and answering on the ALB at 00:12, `readyz` true and all 3 targets healthy at 00:16. So from the command to a working site is about 5-9 minutes (the SSM deploy needs about 100 s).
- A full `terraform destroy` was not run before the defence, because I want the platform up for the demo. After grading I will run it (section 13).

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

Alarm list from the running account (`aws cloudwatch describe-alarms`), all in state OK after the load test and the drills:

```
ci-aizhan-sagatova-4011-5xx-high              OK        (Sum of 5xx per minute > 20)
ci-aizhan-sagatova-4011-cpu-high-server       OK        (CPU > 60%)
ci-aizhan-sagatova-4011-cpu-high-agent-a      OK
ci-aizhan-sagatova-4011-cpu-high-agent-b      OK
ci-aizhan-sagatova-4011-latency-p95           OK
ci-aizhan-sagatova-4011-replication-lag       OK
ci-aizhan-sagatova-4011-unhealthy-targets     OK
```
During the failover drill the replication was stopped on purpose, and the app returned 500 for a few seconds, but the alarms need more than one period to fire
and the drill was shorter, so I did not catch an alarm in ALARM state. CloudWatch dashboard after the load test (the peak of requests at about 19:30 UTC is my load test, p95 latency stayed in milliseconds, CPU stayed under the 60% alarm line):

![CloudWatch dashboard](screenshots/cloudwatch-dashboard.png)

## 13. High availability, Well-Architected and cost

**Zone-failure drill.** Drain/stop all nodes of zone b (agent-b): pods reschedule to zone a, the ALB keeps serving.
Done on zone b (agent-b), results in section 4: pods moved to zone a, the site gave **230 of 230 HTTP 200** during the drill, one of the two pods waited in Pending because of my zone spread rule (explained there).

**Well-Architected review** (one paragraph per pillar):
- Operational excellence: everything is code (Terraform, manifests, CI), deploy is one pipeline, drills have scripts,
  alarms and a dashboard exist. Gap: runbooks are only in the README, no automated game days.
- Security: no SSH, no keys, IMDSv2, private subnets, NACL on the DB tier, least privilege roles, secrets in SSM,
  gitleaks, Trivy and Checkov in CI, encrypted disks and bucket. Gap: self-signed TLS, one shared node role.
- Reliability: two zones, replica, hourly backups, tested restore (3 s) and failover (about 1 minute of write downtime, 0 rows lost), PodDisruptionBudget, health
  checks, self-healing pods. Gap: single k3s server and single NAT (ADR-001, ADR-003), manual DB failover.
- Performance efficiency: HPA on CPU, scheduled peak capacity, resource requests and limits, load test with graphs.
  Gap: nodes are fixed, no caching layer.
- Cost optimization: single NAT, S3 endpoint, SSM instead of Secrets Manager, 7-day logs, short test windows, the Learner Lab budget ($50) instead of an alarm.
  See the cost table below.
- Sustainability: small instances, resources destroyed after tests, HPA scales pods in at night (min 2), S3 lifecycle to
  a cheaper class. Gap: no right-sizing data from a long run.

**Cost.** Estimate for running 24/7 for one month in us-east-1 (prices are approximate, from the AWS price lists as I
remember them, us-east-1 is a bit cheaper than Frankfurt; I did not make a Pricing Calculator estimate, the table is my own calculation):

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
Actual spend: the Learner Lab shows "Used $0 of $50" at 01:04 on 18 December, after about 3 hours of running 5 servers, a NAT Gateway and an ALB. That number is not real yet: the AWS billing data comes with a delay (up to a day), so I could not read the final cost. My own estimate is about $6 per day (table above), so about $9 for the whole work, far below $50.

![Learner Lab budget](screenshots/learner-lab-budget.png)

My variant budget is $40 and the Learner Lab limit is $50. I stay under both, and I destroy the platform after grading.

At least 3 cost optimizations applied or planned:
1. one NAT Gateway for two zones plus a free S3 gateway endpoint (saves about $38 per month and the S3 data processing);
2. `terraform destroy` after every session, and `enable_nat = false` when the platform is idle but must be kept;
3. SSM Parameter Store standard instead of Secrets Manager (saves $0.40 per secret per month x 6), log retention 7 days;
4. planned: the replica on t3.micro (saves about $17 per month), stop the VMs outside the peak hours.

Teardown: after grading I run `terraform destroy` in CloudShell. The S3 bucket is created outside of the state (it is read as a data source, section 1.1),
so I delete it by hand (empty it first), and I empty the ECR repository if needed. No snapshots exist (no DLM).
(I will add screenshots after the destroy if I run it before submitting.)

## 14. Reflection

**The hardest problem and how I solved it.** The hardest problem was this: Terraform finished without errors, but the app did not work.
Every time I fixed one thing, I found the next problem.

First, the pods crashed. The error was `Permission denied` for the file `/secrets/secret_key`. I made the secret files readable only
for root. But the app runs as a normal user (10001), so it could not read them. I fixed it with `fsGroup` and file mode 0440.

Then the pods could not connect to MySQL. The error was `Connection refused`. I checked the database server. MySQL listened only on
127.0.0.1, but in my config I wrote `0.0.0.0`. The reason was `umask 077` in my start-up script. Because of it, the config file was
readable only for root, so MySQL did not read it. This also explained two other problems: GTID was off, and both servers had
`server_id 1`, so the replica could not start. I changed the file permission in the template and created both DB servers again with
Terraform. After that the replica connected by itself.

I learned one thing: "Success" in SSM only means that the command ran. I must read the real output.

The second problem was the AWS Academy Learner Lab. It blocks IAM roles, OIDC, Budgets and DLM. One policy also blocks reading an S3
bucket setting. So I had to change my design (see section 1.1). My design is weaker than the first plan in one place: all servers
use one shared role. I wrote this honestly in the report.

The third problem was CI. Some pipeline steps were red because the Trivy action version was old, and because gitleaks found an example
password in my report. I updated the version and I added a small ignore list with a reason for each line.

**What I would do differently / next.** I would use a real domain with a free ACM certificate. I would use 3 k3s servers for the control
plane, and one NAT gateway in each zone. I would add automatic MySQL failover (for example Orchestrator), a WAF in front of the load
balancer, and automatic rotation of the secrets.

**Sources and tools used.**
- Course materials: final project assignment, rubric, report template, free tier guide (CSS4005).
- Documentation: AWS provider for Terraform, EC2 launch templates, S3 lifecycle, ALB, k3s, MySQL 8 (GTID replication, password
  validation), Kubernetes (HPA, topology spread, CronJob).
- Tools: Terraform, k3s, Traefik, Prometheus, Grafana, gitleaks, Trivy, Checkov, kubeconform, AWS CloudShell, SSM Run Command.
  I planned to use k6, but I used `curl` loops for the load test.
- AI assistant: I used Claude to help me write the Terraform modules, the start-up scripts, the manifests and the first version of this
  report. I also pasted error outputs to Claude, and it helped me understand them. What I did myself: I got the Learner Lab access after
  the free trial did not work for me, I ran all commands in CloudShell, I pushed the commits to GitHub, I took the screenshots and read the
  outputs, and I made the decisions (Learner Lab instead of a local cluster, which failure tests to run). I prepared to explain the platform
  at the defence.

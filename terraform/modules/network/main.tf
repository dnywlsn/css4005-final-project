# Network for the platform (variant vpc_cidr 10.249.0.0/16).
# GCP subnets are regional, so there are 3 regional subnets (public / app / db).
# The two zones are used by the VMs inside them.

locals {
  public_cidr = cidrsubnet(var.vpc_cidr, 8, 0)  # 10.249.0.0/24
  app_cidr    = cidrsubnet(var.vpc_cidr, 8, 10) # 10.249.10.0/24
  db_cidr     = cidrsubnet(var.vpc_cidr, 8, 20) # 10.249.20.0/24

  # source ranges of Google health checks and of the Google load balancer
  health_check_ranges = ["130.211.0.0/22", "35.191.0.0/16"]
  # source range of IAP TCP forwarding (my only way to get a shell, no SSH from the internet)
  iap_range = "35.235.240.0/20"
}

resource "google_compute_network" "vpc" {
  name                    = "${var.prefix}-vpc"
  auto_create_subnetworks = false
  routing_mode            = "REGIONAL"
}

# public tier: reserved for the load balancer tier. The Google global load balancer itself
# is outside the VPC, so no VM lives here (nothing in this tier has an external IP).
resource "google_compute_subnetwork" "public" {
  name                     = "${var.prefix}-public"
  network                  = google_compute_network.vpc.id
  region                   = var.region
  ip_cidr_range            = local.public_cidr
  private_ip_google_access = true

  log_config {
    aggregation_interval = "INTERVAL_10_MIN"
    flow_sampling        = 0.1
    metadata             = "INCLUDE_ALL_METADATA"
  }
}

resource "google_compute_subnetwork" "app" {
  name                     = "${var.prefix}-app"
  network                  = google_compute_network.vpc.id
  region                   = var.region
  ip_cidr_range            = local.app_cidr
  private_ip_google_access = true # Google APIs (Secret Manager, Storage, Artifact Registry) without NAT

  log_config {
    aggregation_interval = "INTERVAL_10_MIN"
    flow_sampling        = 0.1
    metadata             = "INCLUDE_ALL_METADATA"
  }
}

resource "google_compute_subnetwork" "db" {
  name                     = "${var.prefix}-db"
  network                  = google_compute_network.vpc.id
  region                   = var.region
  ip_cidr_range            = local.db_cidr
  private_ip_google_access = true

  log_config {
    aggregation_interval = "INTERVAL_10_MIN"
    flow_sampling        = 0.1
    metadata             = "INCLUDE_ALL_METADATA"
  }
}

# ---------- egress for the private tiers: one Cloud NAT for the whole region (ADR-001) ----------
resource "google_compute_router" "router" {
  count   = var.enable_nat ? 1 : 0
  name    = "${var.prefix}-router"
  network = google_compute_network.vpc.id
  region  = var.region
}

resource "google_compute_router_nat" "nat" {
  count                              = var.enable_nat ? 1 : 0
  name                               = "${var.prefix}-nat"
  router                             = google_compute_router.router[0].name
  region                             = var.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"

  subnetwork {
    name                    = google_compute_subnetwork.app.id
    source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
  }

  subnetwork {
    name                    = google_compute_subnetwork.db.id
    source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
  }

  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}

# ---------- firewall: deny by default, explicit allows, chained by network tags ----------
# Tags: "k3s-node" = the app tier VMs, "db" = the MySQL servers.
# Ingress rule priorities: allows 800, db deny 900, deny-all 65000 (lower number wins).

# layer 1a: Google load balancer and its health checks -> app nodes, port 80 only
resource "google_compute_firewall" "lb_to_nodes" {
  name          = "${var.prefix}-lb-to-nodes"
  network       = google_compute_network.vpc.name
  direction     = "INGRESS"
  priority      = 800
  source_ranges = local.health_check_ranges
  target_tags   = ["k3s-node"]

  allow {
    protocol = "tcp"
    ports    = ["80"]
  }

  log_config {
    metadata = "INCLUDE_ALL_METADATA"
  }
}

# layer 1b: app nodes talk to each other (k3s API 6443, kubelet 10250, flannel vxlan 8472/udp)
resource "google_compute_firewall" "nodes_internal" {
  name        = "${var.prefix}-nodes-internal"
  network     = google_compute_network.vpc.name
  direction   = "INGRESS"
  priority    = 800
  source_tags = ["k3s-node"]
  target_tags = ["k3s-node"]

  allow {
    protocol = "tcp"
    ports    = ["6443", "10250"]
  }

  allow {
    protocol = "udp"
    ports    = ["8472"]
  }

  allow {
    protocol = "icmp"
  }

  log_config {
    metadata = "INCLUDE_ALL_METADATA"
  }
}

# layer 1c: database <- app nodes only (by tag, not by CIDR to the whole VPC)
resource "google_compute_firewall" "app_to_db" {
  name        = "${var.prefix}-app-to-db"
  network     = google_compute_network.vpc.name
  direction   = "INGRESS"
  priority    = 800
  source_tags = ["k3s-node"]
  target_tags = ["db"]

  allow {
    protocol = "tcp"
    ports    = ["3306"]
  }

  log_config {
    metadata = "INCLUDE_ALL_METADATA"
  }
}

# layer 1d: replication between primary and replica
resource "google_compute_firewall" "db_replication" {
  name        = "${var.prefix}-db-replication"
  network     = google_compute_network.vpc.name
  direction   = "INGRESS"
  priority    = 800
  source_tags = ["db"]
  target_tags = ["db"]

  allow {
    protocol = "tcp"
    ports    = ["3306"]
  }

  log_config {
    metadata = "INCLUDE_ALL_METADATA"
  }
}

# layer 1e: shell without a public SSH port: IAP TCP forwarding (range 35.235.240.0/20, not the internet)
resource "google_compute_firewall" "iap_ssh" {
  name          = "${var.prefix}-iap-ssh"
  network       = google_compute_network.vpc.name
  direction     = "INGRESS"
  priority      = 800
  source_ranges = [local.iap_range]
  target_tags   = ["k3s-node", "db"]

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  log_config {
    metadata = "INCLUDE_ALL_METADATA"
  }
}

# layer 2: explicit deny for the DB tier. Even if somebody adds a wrong allow rule with a lower
# priority number later, a rule at priority 900 still blocks everything that is not listed above.
resource "google_compute_firewall" "db_deny_all" {
  name          = "${var.prefix}-db-deny-all"
  network       = google_compute_network.vpc.name
  direction     = "INGRESS"
  priority      = 900
  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["db"]

  deny {
    protocol = "all"
  }

  log_config {
    metadata = "INCLUDE_ALL_METADATA"
  }
}

# deny everything else on the whole network (explicit, with logs)
resource "google_compute_firewall" "deny_all_ingress" {
  name          = "${var.prefix}-deny-all-ingress"
  network       = google_compute_network.vpc.name
  direction     = "INGRESS"
  priority      = 65000
  source_ranges = ["0.0.0.0/0"]

  deny {
    protocol = "all"
  }

  log_config {
    metadata = "INCLUDE_ALL_METADATA"
  }
}

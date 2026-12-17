# Variant cluster = k3s-fixed-3-nodes: 1 server + 2 agents over 2 zones.
# Every node is created from its own instance template (start-up script joins the cluster at boot).

locals {
  server_ip = cidrhost(var.app_subnet_cidr, 10) # 10.249.10.10

  nodes = {
    server = {
      zone = var.zones[0]
      ip   = local.server_ip
      role = "server"
    }
    "agent-a" = {
      zone = var.zones[0]
      ip   = cidrhost(var.app_subnet_cidr, 11)
      role = "agent"
    }
    "agent-b" = {
      zone = var.zones[1]
      ip   = cidrhost(var.app_subnet_cidr, 12)
      role = "agent"
    }
  }
}

resource "google_compute_instance_template" "node" {
  for_each     = local.nodes
  name_prefix  = "${var.prefix}-${each.key}-"
  machine_type = var.machine_type
  tags         = ["k3s-node"]

  disk {
    source_image = "ubuntu-os-cloud/ubuntu-2404-lts-amd64"
    disk_type    = "pd-balanced"
    disk_size_gb = 30
    boot         = true
    auto_delete  = true
  }

  network_interface {
    subnetwork = var.subnet_id
    # no access_config block = no external IP
  }

  service_account {
    email  = var.service_account_email
    scopes = ["cloud-platform"]
  }

  shielded_instance_config {
    enable_secure_boot          = true
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  metadata = {
    enable-oslogin         = "TRUE"
    block-project-ssh-keys = "TRUE"
  }

  # no secrets in here, the join token is read from Secret Manager at boot
  metadata_startup_script = templatefile("${path.module}/templates/node.sh.tftpl", {
    project_id              = var.project_id
    region                  = var.region
    prefix                  = var.prefix
    role                    = each.value.role
    zone                    = each.value.zone
    server_ip               = local.server_ip
    k3s_version             = var.k3s_version
    registry_host           = var.registry_host
    registry_path           = var.registry_path
    repo_url                = "https://github.com/${var.github_repo}.git"
    bucket                  = var.bucket_name
    db_host                 = var.db_host
    app_name                = var.app_name
    app_owner               = var.app_owner
    hpa_cpu_target          = var.hpa_cpu_target
    password_min_length     = var.password_min_length
    password_require_symbol = var.password_require_symbol
    traffic_pattern         = var.traffic_pattern
  })

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_compute_instance_from_template" "node" {
  for_each                  = local.nodes
  name                      = "${var.prefix}-${each.key}"
  zone                      = each.value.zone
  source_instance_template  = google_compute_instance_template.node[each.key].self_link_unique
  allow_stopping_for_update = true

  network_interface {
    subnetwork = var.subnet_id
    network_ip = each.value.ip
  }
}

# ---------- CI deploy path: IAP tunnel + OS Login, only to the server node ----------
resource "google_iap_tunnel_instance_iam_member" "ci_tunnel" {
  project  = var.project_id
  zone     = local.nodes["server"].zone
  instance = google_compute_instance_from_template.node["server"].name
  role     = "roles/iap.tunnelResourceAccessor"
  member   = "serviceAccount:${var.ci_service_account}"
}

resource "google_compute_instance_iam_member" "ci_os_login" {
  project       = var.project_id
  zone          = local.nodes["server"].zone
  instance_name = google_compute_instance_from_template.node["server"].name
  role          = "roles/compute.osAdminLogin"
  member        = "serviceAccount:${var.ci_service_account}"
}

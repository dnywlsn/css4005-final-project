# Self-hosted MySQL 8: primary in zone a, replica in zone b (no Cloud SQL).
# Each server comes from its own instance template with a start-up script (no manual steps).

locals {
  servers = {
    primary = {
      zone      = var.zones[0]
      ip        = cidrhost(var.db_subnet_cidr, 10) # 10.249.20.10
      server_id = 1
    }
    replica = {
      zone      = var.zones[1]
      ip        = cidrhost(var.db_subnet_cidr, 11) # 10.249.20.11
      server_id = 2
    }
  }

  # the subnets are regional /24 blocks, so one host pattern covers both zones
  app_host_pattern = "${join(".", slice(split(".", cidrhost(var.app_subnet_cidr, 0)), 0, 3))}.%"
  db_host_pattern  = "${join(".", slice(split(".", cidrhost(var.db_subnet_cidr, 0)), 0, 3))}.%"

  # backup every rpo_minutes (variant RPO 60 min = every hour)
  backup_cron = var.rpo_minutes >= 60 ? "0 * * * *" : "*/${var.rpo_minutes} * * * *"

  # snapshots every full hour (the smallest GCP cycle); 14 days retention from the variant
  snapshot_hours = max(1, ceil(var.rpo_minutes / 60))
}

resource "google_compute_instance_template" "db" {
  for_each     = local.servers
  name_prefix  = "${var.prefix}-db-${each.key}-"
  machine_type = var.machine_type
  tags         = ["db"]

  disk {
    source_image = "ubuntu-os-cloud/ubuntu-2404-lts-amd64"
    disk_type    = "pd-balanced"
    disk_size_gb = 20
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
    enable-oslogin         = "TRUE" # shell with IAM, not with SSH keys
    block-project-ssh-keys = "TRUE"
  }

  # no secrets in here, the script reads them from Secret Manager with the service account
  metadata_startup_script = templatefile("${path.module}/templates/db.sh.tftpl", {
    project_id          = var.project_id
    region              = var.region
    prefix              = var.prefix
    role                = each.key
    primary_ip          = local.servers["primary"].ip
    bucket              = var.bucket_name
    server_id           = each.value.server_id
    binlog_seconds      = var.backup_retention_days * 86400
    password_min_length = var.password_min_length
    special_char_count  = var.password_require_symbol ? 1 : 0
    app_hosts           = [local.app_host_pattern]
    db_hosts            = [local.db_host_pattern]
    backup_cron         = local.backup_cron
  })

  lifecycle {
    create_before_destroy = true
  }
}

# separate data disk for /var/lib/mysql (the OS disk is another disk)
resource "google_compute_disk" "data" {
  for_each = local.servers
  name     = "${var.prefix}-db-${each.key}-data"
  type     = "pd-balanced"
  size     = var.disk_gb
  zone     = each.value.zone
}

resource "google_compute_instance_from_template" "db" {
  for_each                  = local.servers
  name                      = "${var.prefix}-db-${each.key}"
  zone                      = each.value.zone
  source_instance_template  = google_compute_instance_template.db[each.key].self_link_unique
  allow_stopping_for_update = true

  network_interface {
    subnetwork = var.subnet_id
    network_ip = each.value.ip
  }

  attached_disk {
    source      = google_compute_disk.data[each.key].self_link
    device_name = "mysql-data"
  }
}

# ---------- hourly snapshots of the data disks, kept backup_retention_days (14) ----------
resource "google_compute_resource_policy" "snapshots" {
  name   = "${var.prefix}-db-hourly"
  region = var.region

  snapshot_schedule_policy {
    schedule {
      hourly_schedule {
        hours_in_cycle = local.snapshot_hours
        start_time     = "00:00"
      }
    }

    retention_policy {
      max_retention_days    = var.backup_retention_days
      on_source_disk_delete = "KEEP_AUTO_SNAPSHOTS"
    }

    snapshot_properties {
      storage_locations = [var.region]
      labels = {
        backup = "${var.prefix}-db"
      }
    }
  }
}

resource "google_compute_disk_resource_policy_attachment" "snapshots" {
  for_each = local.servers
  name     = google_compute_resource_policy.snapshots.name
  disk     = google_compute_disk.data[each.key].name
  zone     = each.value.zone
}

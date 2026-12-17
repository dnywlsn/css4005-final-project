# One Cloud Storage bucket: attachments/ (the app) and backups/ (MySQL dumps).
resource "google_storage_bucket" "files" {
  name                        = "${var.prefix}-files"
  location                    = var.region
  storage_class               = "STANDARD"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true # so that terraform destroy works (teardown proof)

  versioning {
    enabled = true
  }

  # attachments: cheaper class after 30 days
  lifecycle_rule {
    action {
      type          = "SetStorageClass"
      storage_class = "NEARLINE"
    }
    condition {
      age            = 30
      matches_prefix = ["attachments/"]
      with_state     = "LIVE"
    }
  }

  # backups: expire after my backup_retention_days (variant: 14)
  lifecycle_rule {
    action {
      type = "Delete"
    }
    condition {
      age            = var.backup_retention_days
      matches_prefix = ["backups/"]
      with_state     = "LIVE"
    }
  }

  # old versions of backups are removed right after they became non-current
  lifecycle_rule {
    action {
      type = "Delete"
    }
    condition {
      days_since_noncurrent_time = 1
      matches_prefix             = ["backups/"]
      with_state                 = "ARCHIVED"
    }
  }

  # old versions of everything else: 90 days
  lifecycle_rule {
    action {
      type = "Delete"
    }
    condition {
      days_since_noncurrent_time = 90
      with_state                 = "ARCHIVED"
    }
  }
}

# Docker images. Tags are immutable (the CI tag is the git SHA), scanning is on (containerscanning API).
resource "google_artifact_registry_repository" "app" {
  location      = var.region
  repository_id = "${var.prefix}-app"
  format        = "DOCKER"
  description   = "images of the app"

  docker_config {
    immutable_tags = true
  }

  cleanup_policy_dry_run = false

  cleanup_policies {
    id     = "keep-last-10"
    action = "KEEP"
    most_recent_versions {
      keep_count = 10
    }
  }

  cleanup_policies {
    id     = "delete-old"
    action = "DELETE"
    condition {
      older_than = "2592000s" # 30 days
    }
  }
}

# Identities and secrets.
# Every VM role has its own service account with the smallest set of rights.
# Secret values are generated here and stored in Secret Manager. They are never printed in outputs.

locals {
  # random passwords: letters and digits only, so they work inside URLs and SQL without escaping.
  # 24 characters is longer than the variant minimum (password_min_length) and has upper, lower and digits.
  pw_length = max(24, var.password_min_length)

  db_secrets = ["admin-password", "app-rw-password", "app-ro-password", "repl-password", "monitor-password"]
}

# ---------- service accounts ----------
resource "google_service_account" "node" {
  account_id   = "${var.prefix}-node"
  display_name = "k3s nodes"
}

resource "google_service_account" "db" {
  account_id   = "${var.prefix}-db"
  display_name = "MySQL servers"
}

resource "google_service_account" "ci" {
  account_id   = "${var.prefix}-ci"
  display_name = "GitHub Actions (Workload Identity Federation)"
}

# logs and metrics from the Ops Agent
resource "google_project_iam_member" "node_logs" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.node.email}"
}

resource "google_project_iam_member" "node_metrics" {
  project = var.project_id
  role    = "roles/monitoring.metricWriter"
  member  = "serviceAccount:${google_service_account.node.email}"
}

resource "google_project_iam_member" "db_logs" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.db.email}"
}

resource "google_project_iam_member" "db_metrics" {
  project = var.project_id
  role    = "roles/monitoring.metricWriter"
  member  = "serviceAccount:${google_service_account.db.email}"
}

# ---------- generated secrets ----------
resource "random_password" "db" {
  for_each    = toset(local.db_secrets)
  length      = local.pw_length
  special     = false
  min_upper   = 1
  min_lower   = 1
  min_numeric = 1
}

resource "random_password" "secret_key" {
  length  = 64
  special = false
}

resource "random_password" "k3s_token" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "db" {
  for_each  = toset(local.db_secrets)
  secret_id = "${var.prefix}-db-${each.value}"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "db" {
  for_each    = toset(local.db_secrets)
  secret      = google_secret_manager_secret.db[each.value].id
  secret_data = random_password.db[each.value].result
}

resource "google_secret_manager_secret" "secret_key" {
  secret_id = "${var.prefix}-app-secret-key"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "secret_key" {
  secret      = google_secret_manager_secret.secret_key.id
  secret_data = random_password.secret_key.result
}

resource "google_secret_manager_secret" "k3s_token" {
  secret_id = "${var.prefix}-k3s-token"

  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "k3s_token" {
  secret      = google_secret_manager_secret.k3s_token.id
  secret_data = random_password.k3s_token.result
}

# ---------- who can read which secret (per secret, not on the whole project) ----------
# k3s nodes: only the app DB password (read-write user), the app secret key and the join token
resource "google_secret_manager_secret_iam_member" "node_app_rw" {
  secret_id = google_secret_manager_secret.db["app-rw-password"].id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.node.email}"
}

resource "google_secret_manager_secret_iam_member" "node_secret_key" {
  secret_id = google_secret_manager_secret.secret_key.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.node.email}"
}

resource "google_secret_manager_secret_iam_member" "node_k3s_token" {
  secret_id = google_secret_manager_secret.k3s_token.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.node.email}"
}

# DB servers: all DB passwords, but not the app secret key and not the k3s token
resource "google_secret_manager_secret_iam_member" "db_all" {
  for_each  = toset(local.db_secrets)
  secret_id = google_secret_manager_secret.db[each.value].id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.db.email}"
}

# ---------- bucket: each role gets only its own folder (IAM condition on the object name) ----------
resource "google_storage_bucket_iam_member" "node_attachments" {
  bucket = var.bucket_name
  role   = "roles/storage.objectUser"
  member = "serviceAccount:${google_service_account.node.email}"

  condition {
    title      = "attachments-only"
    expression = "resource.name.startsWith(\"projects/_/buckets/${var.bucket_name}/objects/attachments/\")"
  }
}

resource "google_storage_bucket_iam_member" "db_backups" {
  bucket = var.bucket_name
  role   = "roles/storage.objectUser"
  member = "serviceAccount:${google_service_account.db.email}"

  condition {
    title      = "backups-only"
    expression = "resource.name.startsWith(\"projects/_/buckets/${var.bucket_name}/objects/backups/\")"
  }
}

# the app makes signed (presigned) URLs without a private key: it signs through the IAM API as itself
resource "google_service_account_iam_member" "node_sign_self" {
  service_account_id = google_service_account.node.name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:${google_service_account.node.email}"
}

# ---------- images: nodes may only read, CI may write ----------
resource "google_artifact_registry_repository_iam_member" "node_read" {
  location   = var.region
  repository = var.repo_id
  role       = "roles/artifactregistry.reader"
  member     = "serviceAccount:${google_service_account.node.email}"
}

resource "google_artifact_registry_repository_iam_member" "ci_write" {
  location   = var.region
  repository = var.repo_id
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${google_service_account.ci.email}"
}

# ---------- GitHub Actions without keys: Workload Identity Federation ----------
resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "${var.prefix}-gh"
  display_name              = "GitHub Actions"
}

resource "google_iam_workload_identity_pool_provider" "github" {
  # checkov:skip=CKV_GCP_125: false positive, the repo name is a module variable that Checkov cannot resolve; the condition is exactly assertion.sub == repo:<owner>/<repo>:ref:refs/heads/main
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github"
  display_name                       = "GitHub OIDC"

  attribute_mapping = {
    "google.subject"       = "assertion.sub"
    "attribute.repository" = "assertion.repository"
    "attribute.ref"        = "assertion.ref"
  }

  # only my repository and only the main branch can use this identity
  attribute_condition = "assertion.sub == 'repo:${var.github_repo}:ref:refs/heads/main'"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

resource "google_service_account_iam_member" "ci_wif" {
  service_account_id = google_service_account.ci.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repository/${var.github_repo}"
}

# gcloud needs to call the Service Usage API in my project, and to read VM data (read only)
resource "google_project_iam_member" "ci_serviceusage" {
  project = var.project_id
  role    = "roles/serviceusage.serviceUsageConsumer"
  member  = "serviceAccount:${google_service_account.ci.email}"
}

resource "google_project_iam_member" "ci_compute_viewer" {
  project = var.project_id
  role    = "roles/compute.viewer"
  member  = "serviceAccount:${google_service_account.ci.email}"
}

# deploy over IAP + OS Login as the node service account (the VM binding for the CI is in the cluster module)
resource "google_service_account_iam_member" "ci_act_as_node" {
  service_account_id = google_service_account.node.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.ci.email}"
}

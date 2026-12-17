output "node_sa_email" {
  value = google_service_account.node.email
}

output "db_sa_email" {
  value = google_service_account.db.email
}

output "ci_sa_email" {
  value = google_service_account.ci.email
}

output "wif_provider" {
  value = google_iam_workload_identity_pool_provider.github.name
}

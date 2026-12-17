output "bucket_name" {
  value = google_storage_bucket.files.name
}

output "repo_id" {
  value = google_artifact_registry_repository.app.repository_id
}

output "registry_host" {
  value = "${var.region}-docker.pkg.dev"
}

output "registry_path" {
  value = "${var.region}-docker.pkg.dev/${google_artifact_registry_repository.app.project}/${google_artifact_registry_repository.app.repository_id}"
}

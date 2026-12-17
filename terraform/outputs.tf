output "lb_ip" {
  description = "public IP of the load balancer (open https://<ip>)"
  value       = module.loadbalancer.lb_ip
}

output "server_name" {
  description = "k3s server node. Shell: gcloud compute ssh <name> --zone <zone> --tunnel-through-iap"
  value       = module.cluster.server_name
}

output "server_zone" {
  value = module.cluster.server_zone
}

output "db_primary_name" {
  value = module.database.primary_name
}

output "db_replica_name" {
  value = module.database.replica_name
}

output "db_zones" {
  value = module.database.zones
}

output "bucket_name" {
  value = module.storage.bucket_name
}

output "registry_path" {
  description = "Artifact Registry repository (docker push target)"
  value       = module.storage.registry_path
}

output "ci_service_account" {
  description = "GitHub repo variable GCP_SERVICE_ACCOUNT"
  value       = module.security.ci_sa_email
}

output "workload_identity_provider" {
  description = "GitHub repo variable GCP_WIF_PROVIDER"
  value       = module.security.wif_provider
}

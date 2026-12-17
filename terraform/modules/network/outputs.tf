output "network_name" {
  value = google_compute_network.vpc.name
}

output "public_subnet_id" {
  value = google_compute_subnetwork.public.id
}

output "app_subnet_id" {
  value = google_compute_subnetwork.app.id
}

output "db_subnet_id" {
  value = google_compute_subnetwork.db.id
}

output "app_subnet_cidr" {
  value = local.app_cidr
}

output "db_subnet_cidr" {
  value = local.db_cidr
}

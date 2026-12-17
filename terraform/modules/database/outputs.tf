output "primary_ip" {
  value = local.servers["primary"].ip
}

output "replica_ip" {
  value = local.servers["replica"].ip
}

output "primary_name" {
  value = google_compute_instance_from_template.db["primary"].name
}

output "replica_name" {
  value = google_compute_instance_from_template.db["replica"].name
}

output "zones" {
  value = { for k, v in local.servers : k => v.zone }
}

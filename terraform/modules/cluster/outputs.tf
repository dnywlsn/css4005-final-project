output "nodes" {
  description = "name, zone and self link of every node (for the load balancer)"
  value = {
    for k, v in google_compute_instance_from_template.node : k => {
      name      = v.name
      zone      = v.zone
      self_link = v.self_link
    }
  }
}

output "server_name" {
  value = google_compute_instance_from_template.node["server"].name
}

output "server_zone" {
  value = google_compute_instance_from_template.node["server"].zone
}

output "nodes" {
  description = "map name -> instance id (used by the load balancer and the alarms)"
  value       = { for k, v in aws_instance.node : k => v.id }
}

output "server_id" {
  value = aws_instance.node["server"].id
}

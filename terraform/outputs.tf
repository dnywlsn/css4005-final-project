output "alb_dns_name" {
  value = module.loadbalancer.alb_dns_name
}

output "server_instance_id" {
  description = "k3s server node (open with: aws ssm start-session --target <id>)"
  value       = module.cluster.server_id
}

output "db_primary_instance_id" {
  value = module.database.primary_id
}

output "db_replica_instance_id" {
  value = module.database.replica_id
}

output "bucket_name" {
  value = module.storage.bucket_name
}

output "ecr_repository_url" {
  value = module.storage.ecr_url
}

output "github_actions_role_arn" {
  description = "put this value into the GitHub repo variable AWS_ROLE_ARN"
  value       = module.security.github_role_arn
}

output "sns_topic_arn" {
  value = module.monitoring.sns_topic_arn
}

output "node_instance_profile" {
  value = aws_iam_instance_profile.node.name
}

output "db_instance_profile" {
  value = aws_iam_instance_profile.db.name
}

output "github_role_arn" {
  value = aws_iam_role.github.arn
}

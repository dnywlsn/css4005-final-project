output "node_instance_profile" {
  value = data.aws_iam_instance_profile.lab.name
}

output "db_instance_profile" {
  value = data.aws_iam_instance_profile.lab.name
}

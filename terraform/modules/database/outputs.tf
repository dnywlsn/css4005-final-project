output "primary_ip" {
  value = aws_instance.primary.private_ip
}

output "primary_id" {
  value = aws_instance.primary.id
}

output "replica_ip" {
  value = aws_instance.replica.private_ip
}

output "replica_id" {
  value = aws_instance.replica.id
}

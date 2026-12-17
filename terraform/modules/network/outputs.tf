output "vpc_id" {
  value = aws_vpc.main.id
}

output "public_subnet_ids" {
  value = aws_subnet.public[*].id
}

output "app_subnet_ids" {
  value = aws_subnet.app[*].id
}

output "db_subnet_ids" {
  value = aws_subnet.db[*].id
}

output "app_subnet_cidrs" {
  value = local.app_cidrs
}

output "db_subnet_cidrs" {
  value = local.db_cidrs
}

output "alb_sg_id" {
  value = aws_security_group.alb.id
}

output "node_sg_id" {
  value = aws_security_group.node.id
}

output "db_sg_id" {
  value = aws_security_group.db.id
}

# other modules wait for the NAT before they start their servers
output "nat_id" {
  value = var.enable_nat ? aws_nat_gateway.nat[0].id : "no-nat"
}

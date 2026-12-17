output "alb_dns_name" {
  value = aws_lb.app.dns_name
}

output "alb_arn_suffix" {
  value = aws_lb.app.arn_suffix
}

output "tg_arn_suffix" {
  value = aws_lb_target_group.nodes.arn_suffix
}

# =====================================================================
# Notifications, alarms, dashboard, log groups, saved query and budget
# =====================================================================
resource "aws_sns_topic" "alerts" {
  name = "${var.prefix}-alerts"
}

# AWS sends a confirmation email, it must be confirmed once
resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# ---------------- log groups (short retention = less cost) ----------------
resource "aws_cloudwatch_log_group" "app" {
  name              = "/${var.prefix}/app"
  retention_in_days = 7
}

resource "aws_cloudwatch_log_group" "mysql" {
  name              = "/${var.prefix}/mysql"
  retention_in_days = 7
}

resource "aws_cloudwatch_log_group" "boot" {
  name              = "/${var.prefix}/boot"
  retention_in_days = 7
}

# saved Logs Insights query: follow ONE request_id through the app logs
# (replace PUT_REQUEST_ID_HERE with the id from the response header or log)
resource "aws_cloudwatch_query_definition" "request_trace" {
  name            = "${var.prefix}/follow-request-id"
  log_group_names = [aws_cloudwatch_log_group.app.name]

  query_string = <<-EOT
    fields @timestamp, @logStream, @message
    | filter @message like /PUT_REQUEST_ID_HERE/
    | sort @timestamp asc
    | limit 100
  EOT
}

# ---------------- alarms ----------------
# 1. CPU above the variant threshold (alert_cpu_pct = 60) on every node
resource "aws_cloudwatch_metric_alarm" "cpu" {
  for_each = var.nodes

  alarm_name          = "${var.prefix}-cpu-high-${each.key}"
  alarm_description   = "CPU of ${each.key} is above ${var.alert_cpu_pct}%"
  namespace           = "AWS/EC2"
  metric_name         = "CPUUtilization"
  dimensions          = { InstanceId = each.value }
  statistic           = "Average"
  period              = 60
  evaluation_periods  = 3
  threshold           = var.alert_cpu_pct
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# 2. 5xx errors per minute above the variant threshold (alert_5xx_per_min = 20)
resource "aws_cloudwatch_metric_alarm" "errors_5xx" {
  alarm_name          = "${var.prefix}-5xx-high"
  alarm_description   = "More than ${var.alert_5xx_per_min} 5xx errors per minute from the app"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_Target_5XX_Count"
  dimensions          = { LoadBalancer = var.alb_arn_suffix }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = var.alert_5xx_per_min
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# 3. unhealthy targets behind the load balancer
resource "aws_cloudwatch_metric_alarm" "unhealthy" {
  alarm_name          = "${var.prefix}-unhealthy-targets"
  alarm_description   = "At least one node is unhealthy in the target group"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "UnHealthyHostCount"
  dimensions          = { LoadBalancer = var.alb_arn_suffix, TargetGroup = var.tg_arn_suffix }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# 4. p95 latency above 1 second
resource "aws_cloudwatch_metric_alarm" "latency" {
  alarm_name          = "${var.prefix}-latency-p95"
  alarm_description   = "p95 response time is above 1 second"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "TargetResponseTime"
  dimensions          = { LoadBalancer = var.alb_arn_suffix }
  extended_statistic  = "p95"
  period              = 60
  evaluation_periods  = 3
  threshold           = 1
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# 5. MySQL replication lag (custom metric sent by the replica every minute)
resource "aws_cloudwatch_metric_alarm" "replication_lag" {
  alarm_name          = "${var.prefix}-replication-lag"
  alarm_description   = "Replica is more than 60 seconds behind (or not reporting)"
  namespace           = var.prefix
  metric_name         = "ReplicationLagSeconds"
  dimensions          = { Role = "replica" }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 3
  threshold           = 60
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# ---------------- dashboard ----------------
locals {
  node_cpu_metrics = [for k, id in var.nodes : ["AWS/EC2", "CPUUtilization", "InstanceId", id, { label = k }]]
  node_mem_metrics = [for k, id in var.nodes : ["CWAgent", "mem_used_percent", "InstanceId", id, { label = k }]]
}

resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = "${var.prefix}-dashboard"

  dashboard_body = jsonencode({
    widgets = [
      {
        type = "metric", x = 0, y = 0, width = 12, height = 6
        properties = {
          title  = "Load balancer: requests and 5xx per minute"
          region = var.region
          period = 60
          stat   = "Sum"
          metrics = [
            ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", var.alb_arn_suffix],
            ["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count", "LoadBalancer", var.alb_arn_suffix],
          ]
        }
      },
      {
        type = "metric", x = 12, y = 0, width = 12, height = 6
        properties = {
          title  = "Load balancer: p95 latency (s)"
          region = var.region
          period = 60
          stat   = "p95"
          metrics = [
            ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", var.alb_arn_suffix],
          ]
        }
      },
      {
        type = "metric", x = 0, y = 6, width = 12, height = 6
        properties = {
          title   = "Nodes: CPU % (alarm at ${var.alert_cpu_pct})"
          region  = var.region
          period  = 60
          stat    = "Average"
          metrics = local.node_cpu_metrics
          annotations = {
            horizontal = [{ label = "alarm", value = var.alert_cpu_pct }]
          }
        }
      },
      {
        type = "metric", x = 12, y = 6, width = 12, height = 6
        properties = {
          title   = "Nodes: memory used %"
          region  = var.region
          period  = 60
          stat    = "Average"
          metrics = local.node_mem_metrics
        }
      },
      {
        type = "metric", x = 0, y = 12, width = 12, height = 6
        properties = {
          title  = "Healthy / unhealthy nodes in the target group"
          region = var.region
          period = 60
          stat   = "Maximum"
          metrics = [
            ["AWS/ApplicationELB", "HealthyHostCount", "LoadBalancer", var.alb_arn_suffix, "TargetGroup", var.tg_arn_suffix],
            ["AWS/ApplicationELB", "UnHealthyHostCount", "LoadBalancer", var.alb_arn_suffix, "TargetGroup", var.tg_arn_suffix],
          ]
        }
      },
      {
        type = "metric", x = 12, y = 12, width = 12, height = 6
        properties = {
          title  = "MySQL: CPU % and replication lag (s)"
          region = var.region
          period = 60
          stat   = "Average"
          metrics = [
            ["AWS/EC2", "CPUUtilization", "InstanceId", var.db_primary_id, { label = "primary cpu" }],
            ["AWS/EC2", "CPUUtilization", "InstanceId", var.db_replica_id, { label = "replica cpu" }],
            [var.prefix, "ReplicationLagSeconds", "Role", "replica", { label = "replication lag", yAxis = "right" }],
          ]
        }
      },
    ]
  })
}

# ---------------- budget (variant: monthly_budget_usd = 40) ----------------
resource "aws_budgets_budget" "monthly" {
  name         = "${var.prefix}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  dynamic "notification" {
    for_each = [50, 80, 100]
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value
      threshold_type             = "PERCENTAGE"
      notification_type          = "ACTUAL"
      subscriber_email_addresses = [var.alert_email]
    }
  }

  # a warning before the money is spent
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.alert_email]
  }
}

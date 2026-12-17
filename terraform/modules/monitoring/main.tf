# Monitoring: email channel, 5 alert policies, dashboard, log retention, log-based metric, budget.

resource "google_monitoring_notification_channel" "email" {
  display_name = "${var.prefix} email"
  type         = "email"

  labels = {
    email_address = var.alert_email
  }
}

# ---------- alert 1: CPU above my variant value (alert_cpu_pct = 60) on any VM ----------
resource "google_monitoring_alert_policy" "cpu" {
  display_name = "${var.prefix}: CPU above ${var.alert_cpu_pct}%"
  combiner     = "OR"

  conditions {
    display_name = "VM CPU utilization"

    condition_threshold {
      filter          = "resource.type = \"gce_instance\" AND metric.type = \"compute.googleapis.com/instance/cpu/utilization\""
      comparison      = "COMPARISON_GT"
      threshold_value = var.alert_cpu_pct / 100
      duration        = "120s"

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_MEAN"
      }

      trigger {
        count = 1
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email.id]

  alert_strategy {
    notification_channel_strategy {
      renotify_interval          = "3600s"
      notification_channel_names = [google_monitoring_notification_channel.email.name]
    }
  }
}

# ---------- alert 2: more than alert_5xx_per_min (20) 5xx answers in one minute ----------
resource "google_monitoring_alert_policy" "errors_5xx" {
  display_name = "${var.prefix}: more than ${var.alert_5xx_per_min} 5xx per minute"
  combiner     = "OR"

  conditions {
    display_name = "load balancer 5xx"

    condition_threshold {
      filter          = "resource.type = \"https_lb_rule\" AND resource.labels.url_map_name = \"${var.url_map_name}\" AND metric.type = \"loadbalancing.googleapis.com/https/request_count\" AND metric.labels.response_code_class = 500"
      comparison      = "COMPARISON_GT"
      threshold_value = var.alert_5xx_per_min
      duration        = "0s"

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_DELTA"
        cross_series_reducer = "REDUCE_SUM"
      }

      trigger {
        count = 1
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email.id]
}

# ---------- alert 3: a VM does not report any more (down or stopped) ----------
resource "google_monitoring_alert_policy" "vm_down" {
  display_name = "${var.prefix}: VM stopped reporting"
  combiner     = "OR"

  conditions {
    display_name = "VM uptime metric missing"

    condition_absent {
      filter   = "resource.type = \"gce_instance\" AND metric.type = \"compute.googleapis.com/instance/uptime\""
      duration = "300s"

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_MEAN"
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email.id]
}

# ---------- alert 4: p95 latency above 1 second ----------
resource "google_monitoring_alert_policy" "latency" {
  display_name = "${var.prefix}: p95 latency above 1 s"
  combiner     = "OR"

  conditions {
    display_name = "load balancer total latency p95"

    condition_threshold {
      filter          = "resource.type = \"https_lb_rule\" AND resource.labels.url_map_name = \"${var.url_map_name}\" AND metric.type = \"loadbalancing.googleapis.com/https/total_latencies\""
      comparison      = "COMPARISON_GT"
      threshold_value = 1000 # milliseconds
      duration        = "120s"

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_PERCENTILE_95"
        cross_series_reducer = "REDUCE_MAX"
      }

      trigger {
        count = 1
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email.id]
}

# ---------- alert 5: MySQL replication lag above 60 seconds (metric from the Ops Agent mysql receiver) ----------
resource "google_monitoring_alert_policy" "replication_lag" {
  display_name = "${var.prefix}: MySQL replication lag above 60 s"
  combiner     = "OR"

  conditions {
    display_name = "replica time behind source"

    condition_threshold {
      filter          = "resource.type = \"gce_instance\" AND metric.type = \"workload.googleapis.com/mysql.replica.time_behind_source\""
      comparison      = "COMPARISON_GT"
      threshold_value = 60
      duration        = "120s"

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_MAX"
      }

      trigger {
        count = 1
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email.id]
}

# ---------- dashboard ----------
resource "google_monitoring_dashboard" "main" {
  dashboard_json = jsonencode({
    displayName = "${var.prefix}-dashboard"
    mosaicLayout = {
      columns = 12
      tiles = [
        {
          xPos = 0, yPos = 0, width = 6, height = 4
          widget = {
            title = "Requests per minute by response class"
            xyChart = {
              dataSets = [{
                plotType = "STACKED_BAR"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"https_lb_rule\" AND resource.labels.url_map_name=\"${var.url_map_name}\" AND metric.type=\"loadbalancing.googleapis.com/https/request_count\""
                    aggregation = {
                      alignmentPeriod    = "60s"
                      perSeriesAligner   = "ALIGN_DELTA"
                      crossSeriesReducer = "REDUCE_SUM"
                      groupByFields      = ["metric.label.response_code_class"]
                    }
                  }
                }
              }]
            }
          }
        },
        {
          xPos = 6, yPos = 0, width = 6, height = 4
          widget = {
            title = "p95 latency (ms)"
            xyChart = {
              dataSets = [{
                plotType = "LINE"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"https_lb_rule\" AND resource.labels.url_map_name=\"${var.url_map_name}\" AND metric.type=\"loadbalancing.googleapis.com/https/total_latencies\""
                    aggregation = {
                      alignmentPeriod    = "60s"
                      perSeriesAligner   = "ALIGN_PERCENTILE_95"
                      crossSeriesReducer = "REDUCE_MAX"
                    }
                  }
                }
              }]
            }
          }
        },
        {
          xPos = 0, yPos = 4, width = 6, height = 4
          widget = {
            title = "VM CPU utilization (alert line ${var.alert_cpu_pct}%)"
            xyChart = {
              dataSets = [{
                plotType = "LINE"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"gce_instance\" AND metric.type=\"compute.googleapis.com/instance/cpu/utilization\""
                    aggregation = {
                      alignmentPeriod  = "60s"
                      perSeriesAligner = "ALIGN_MEAN"
                    }
                  }
                }
              }]
              thresholds = [{
                value     = var.alert_cpu_pct / 100
                label     = "alert"
                color     = "RED"
                direction = "ABOVE"
              }]
            }
          }
        },
        {
          xPos = 6, yPos = 4, width = 6, height = 4
          widget = {
            title = "VM memory used (%)"
            xyChart = {
              dataSets = [{
                plotType = "LINE"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"gce_instance\" AND metric.type=\"agent.googleapis.com/memory/percent_used\" AND metric.labels.state=\"used\""
                    aggregation = {
                      alignmentPeriod  = "60s"
                      perSeriesAligner = "ALIGN_MEAN"
                    }
                  }
                }
              }]
            }
          }
        },
        {
          xPos = 0, yPos = 8, width = 6, height = 4
          widget = {
            title = "MySQL replication lag (s)"
            xyChart = {
              dataSets = [{
                plotType = "LINE"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"gce_instance\" AND metric.type=\"workload.googleapis.com/mysql.replica.time_behind_source\""
                    aggregation = {
                      alignmentPeriod  = "60s"
                      perSeriesAligner = "ALIGN_MAX"
                    }
                  }
                }
              }]
            }
          }
        },
        {
          xPos = 6, yPos = 8, width = 6, height = 4
          widget = {
            title = "Backend health (requests per backend zone)"
            xyChart = {
              dataSets = [{
                plotType = "STACKED_AREA"
                timeSeriesQuery = {
                  timeSeriesFilter = {
                    filter = "resource.type=\"https_lb_rule\" AND resource.labels.backend_service_name=\"${var.backend_service}\" AND metric.type=\"loadbalancing.googleapis.com/https/backend_request_count\""
                    aggregation = {
                      alignmentPeriod    = "60s"
                      perSeriesAligner   = "ALIGN_DELTA"
                      crossSeriesReducer = "REDUCE_SUM"
                      groupByFields      = ["resource.label.backend_zone"]
                    }
                  }
                }
              }]
            }
          }
        },
      ]
    }
  })
}

# ---------- logs: keep 7 days (cheaper), and a log-based metric for app errors ----------
resource "google_logging_project_bucket_config" "default" {
  project        = var.project_id
  location       = "global"
  bucket_id      = "_Default"
  retention_days = 7
}

resource "google_logging_metric" "app_errors" {
  name   = "${var.prefix}-app-errors"
  filter = "resource.type=\"gce_instance\" AND log_id(\"app\") AND severity>=ERROR"

  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
  }
}

# ---------- budget: my variant (monthly_budget_usd = 40), alerts at 50 / 80 / 100 % and forecast ----------
resource "google_billing_budget" "monthly" {
  count           = var.billing_account == "" ? 0 : 1
  billing_account = var.billing_account
  display_name    = "${var.prefix}-budget"

  budget_filter {
    projects = ["projects/${var.project_number}"]
  }

  amount {
    specified_amount {
      currency_code = "USD"
      units         = tostring(var.monthly_budget_usd)
    }
  }

  threshold_rules {
    threshold_percent = 0.5
  }

  threshold_rules {
    threshold_percent = 0.8
  }

  threshold_rules {
    threshold_percent = 1.0
  }

  threshold_rules {
    threshold_percent = 1.0
    spend_basis       = "FORECASTED_SPEND"
  }

  all_updates_rule {
    monitoring_notification_channels = [google_monitoring_notification_channel.email.id]
    disable_default_iam_recipients   = false
  }
}

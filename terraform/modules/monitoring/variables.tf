variable "prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "alert_email" {
  type = string
}

variable "alert_cpu_pct" {
  type = number
}

variable "alert_5xx_per_min" {
  type = number
}

variable "monthly_budget_usd" {
  type = number
}

variable "alb_arn_suffix" {
  type = string
}

variable "tg_arn_suffix" {
  type = string
}

variable "nodes" {
  description = "map name -> instance id of the k3s nodes"
  type        = map(string)
}

variable "db_primary_id" {
  type = string
}

variable "db_replica_id" {
  type = string
}

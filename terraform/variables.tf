# ---- my personal variant (values are in terraform.tfvars) ----
variable "prefix" {
  description = "resource_prefix from my variant"
  type        = string
}

variable "theme" {
  description = "APP_NAME of the app"
  type        = string
}

variable "vpc_cidr" {
  type = string
}

variable "traffic_pattern" {
  description = "steady, spiky or scheduled-peaks"
  type        = string
}

variable "rpo_minutes" {
  type = number
}

variable "rto_minutes" {
  type = number
}

variable "monthly_budget_usd" {
  type = number
}

variable "db_engine" {
  type = string
}

variable "clickhouse_required" {
  type = bool
}

variable "cluster" {
  type = string
}

variable "hpa_cpu_target" {
  type = number
}

variable "password_min_length" {
  type = number
}

variable "password_require_symbol" {
  type = bool
}

variable "alert_cpu_pct" {
  type = number
}

variable "alert_5xx_per_min" {
  type = number
}

variable "backup_retention_days" {
  type = number
}

# ---- other settings ----
variable "region" {
  type    = string
  default = "eu-central-1"
}

variable "alert_email" {
  description = "email for budget and alarm notifications"
  type        = string
}

variable "github_repo" {
  description = "owner/repo of my public repository (for GitHub OIDC)"
  type        = string
}

variable "app_owner" {
  description = "name and student id shown on the app home page"
  type        = string
}

variable "node_instance_type" {
  type    = string
  default = "t3.small"
}

variable "db_instance_type" {
  type    = string
  default = "t3.small"
}

variable "db_disk_gb" {
  type    = number
  default = 10
}

# one NAT for both zones is cheaper (see ADR-001). Set false to save money
# while the platform is not running (the nodes then cannot reach the internet).
variable "enable_nat" {
  type    = bool
  default = true
}

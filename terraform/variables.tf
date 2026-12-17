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
variable "project_id" {
  description = "Google Cloud project id (created by hand, see README)"
  type        = string
}

variable "billing_account" {
  description = "billing account id like 01ABCD-234567-89EFGH (for the budget). Empty = no budget resource"
  type        = string
  default     = ""
}

variable "region" {
  type    = string
  default = "europe-west3"
}

variable "alert_email" {
  description = "email for budget and alert notifications"
  type        = string
}

variable "github_repo" {
  description = "owner/repo of my public repository (for Workload Identity Federation)"
  type        = string
}

variable "app_owner" {
  description = "name and student id shown on the app home page"
  type        = string
}

variable "node_machine_type" {
  type    = string
  default = "e2-medium"
}

variable "db_machine_type" {
  type    = string
  default = "e2-small"
}

variable "db_disk_gb" {
  type    = number
  default = 10
}

# one Cloud NAT for the whole region (see ADR-001). Set false to save money
# while the platform is not running (the VMs then cannot reach the internet).
variable "enable_nat" {
  type    = bool
  default = true
}

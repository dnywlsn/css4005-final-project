variable "prefix" {
  type = string
}

variable "project_id" {
  type = string
}

variable "project_number" {
  type = string
}

variable "billing_account" {
  type    = string
  default = ""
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

variable "url_map_name" {
  type = string
}

variable "backend_service" {
  type = string
}

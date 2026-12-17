variable "prefix" {
  type = string
}

variable "project_id" {
  type = string
}

variable "region" {
  type = string
}

variable "zones" {
  type = list(string)
}

variable "subnet_id" {
  type = string
}

variable "db_subnet_cidr" {
  type = string
}

variable "app_subnet_cidr" {
  type = string
}

variable "service_account_email" {
  type = string
}

variable "machine_type" {
  type = string
}

variable "disk_gb" {
  type = number
}

variable "bucket_name" {
  type = string
}

variable "backup_retention_days" {
  type = number
}

variable "rpo_minutes" {
  type = number
}

variable "password_min_length" {
  type = number
}

variable "password_require_symbol" {
  type = bool
}

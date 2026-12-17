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

variable "app_subnet_cidr" {
  type = string
}

variable "service_account_email" {
  type = string
}

variable "ci_service_account" {
  type = string
}

variable "machine_type" {
  type = string
}

variable "registry_host" {
  type = string
}

variable "registry_path" {
  type = string
}

variable "bucket_name" {
  type = string
}

variable "db_host" {
  type = string
}

variable "github_repo" {
  type = string
}

variable "app_name" {
  type = string
}

variable "app_owner" {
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

variable "traffic_pattern" {
  type = string
}

variable "k3s_version" {
  type    = string
  default = "v1.31.4+k3s1"
}

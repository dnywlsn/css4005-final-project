variable "prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "azs" {
  type = list(string)
}

variable "app_subnet_ids" {
  type = list(string)
}

variable "app_subnet_cidrs" {
  type = list(string)
}

variable "node_sg_id" {
  type = string
}

variable "instance_profile" {
  type = string
}

variable "instance_type" {
  type = string
}

variable "ecr_registry" {
  type = string
}

variable "ecr_repo_url" {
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

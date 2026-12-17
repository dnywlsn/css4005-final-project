variable "prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "vpc_cidr" {
  type = string
}

variable "azs" {
  type = list(string)
}

variable "db_subnet_ids" {
  type = list(string)
}

variable "db_subnet_cidrs" {
  type = list(string)
}

variable "app_subnet_cidrs" {
  description = "app subnets: MySQL users app_rw and app_ro may connect only from here"
  type        = list(string)
}

variable "db_sg_id" {
  type = string
}

variable "instance_profile" {
  type = string
}

variable "instance_type" {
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

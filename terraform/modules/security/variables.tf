variable "prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "bucket_arn" {
  type = string
}

variable "ecr_arn" {
  type = string
}

variable "github_repo" {
  type = string
}

variable "password_min_length" {
  type = number
}

variable "password_require_symbol" {
  type = bool
}

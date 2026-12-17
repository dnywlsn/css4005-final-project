variable "prefix" {
  type = string
}

variable "vpc_cidr" {
  type = string
}

variable "region" {
  type = string
}

variable "enable_nat" {
  type    = bool
  default = true
}

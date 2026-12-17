variable "prefix" {
  type = string
}

variable "vpc_cidr" {
  type = string
}

variable "azs" {
  type = list(string)
}

variable "region" {
  type = string
}

variable "enable_nat" {
  type = bool
}

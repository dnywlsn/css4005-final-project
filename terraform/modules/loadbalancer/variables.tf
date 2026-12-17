variable "prefix" {
  type = string
}

variable "nodes" {
  description = "k3s nodes: name, zone, self_link"
  type = map(object({
    name      = string
    zone      = string
    self_link = string
  }))
}

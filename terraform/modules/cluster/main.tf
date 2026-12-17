# =====================================================================
# Kubernetes: k3s-fixed-3-nodes = 1 server + 2 agents over 2 zones.
# Every node is created from its own launch template and joins by itself
# at boot. The join token is read from SSM Parameter Store (never in code).
#   zone a: k3s server + agent-a      zone b: agent-b
# =====================================================================
data "aws_ssm_parameter" "ubuntu_ami" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

locals {
  server_ip = cidrhost(var.app_subnet_cidrs[0], 10)

  nodes = {
    "server"  = { role = "server", az_index = 0, ip = local.server_ip }
    "agent-a" = { role = "agent", az_index = 0, ip = cidrhost(var.app_subnet_cidrs[0], 11) }
    "agent-b" = { role = "agent", az_index = 1, ip = cidrhost(var.app_subnet_cidrs[1], 10) }
  }
}

resource "aws_launch_template" "node" {
  for_each = local.nodes

  name          = "${var.prefix}-${each.key}-lt"
  image_id      = data.aws_ssm_parameter.ubuntu_ami.value
  instance_type = var.instance_type

  iam_instance_profile {
    name = var.instance_profile
  }

  vpc_security_group_ids = [var.node_sg_id]

  # IMDSv2 only. hop limit 2 so that pods could use it too (the app does not need keys,
  # it gets the bucket access from the node role)
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  block_device_mappings {
    device_name = "/dev/sda1"
    ebs {
      volume_size           = 20
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/templates/node.sh.tftpl", {
    prefix                  = var.prefix
    region                  = var.region
    role                    = each.value.role
    az                      = var.azs[each.value.az_index]
    server_ip               = local.server_ip
    k3s_version             = var.k3s_version
    ecr_registry            = var.ecr_registry
    ecr_repo_url            = var.ecr_repo_url
    bucket                  = var.bucket_name
    db_host                 = var.db_host
    repo_url                = "https://github.com/${var.github_repo}.git"
    app_name                = var.app_name
    app_owner               = var.app_owner
    hpa_cpu_target          = var.hpa_cpu_target
    password_min_length     = var.password_min_length
    password_require_symbol = var.password_require_symbol
    traffic_pattern         = var.traffic_pattern
  }))

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${var.prefix}-${each.key}", Role = each.value.role == "server" ? "k3s-server" : "k3s-agent" }
  }

  tag_specifications {
    resource_type = "volume"
    tags          = { Name = "${var.prefix}-${each.key}-root" }
  }
}

resource "aws_instance" "node" {
  for_each = local.nodes

  subnet_id                   = var.app_subnet_ids[each.value.az_index]
  private_ip                  = each.value.ip
  associate_public_ip_address = false

  ebs_optimized = true

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = 20
  }

  launch_template {
    id      = aws_launch_template.node[each.key].id
    version = aws_launch_template.node[each.key].latest_version
  }

  tags = { Name = "${var.prefix}-${each.key}", Role = each.value.role == "server" ? "k3s-server" : "k3s-agent" }
}

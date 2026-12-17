# =====================================================================
# Self-hosted MySQL 8 on EC2 (no RDS): one primary (zone a) + one replica
# (zone b) with asynchronous GTID replication.
# =====================================================================
data "aws_ssm_parameter" "ubuntu_ami" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

locals {
  # fixed private IPs, so the replica and the app always know where the primary is
  primary_ip = cidrhost(var.db_subnet_cidrs[0], 10)
  replica_ip = cidrhost(var.db_subnet_cidrs[1], 10)

  # backup every RPO (1 hour -> every hour)
  backup_cron = var.rpo_minutes >= 60 ? "0 */${floor(var.rpo_minutes / 60)} * * *" : "*/${var.rpo_minutes} * * * *"

  # app users may log in only from the app subnets (10.249.10.% and 10.249.11.%)
  app_hosts = [for c in var.app_subnet_cidrs : "${join(".", slice(split(".", cidrhost(c, 1)), 0, 3))}.%"]
  db_hosts  = [for c in var.db_subnet_cidrs : "${join(".", slice(split(".", cidrhost(c, 1)), 0, 3))}.%"]

  common = {
    prefix              = var.prefix
    region              = var.region
    bucket              = var.bucket_name
    primary_ip          = local.primary_ip
    password_min_length = var.password_min_length
    special_char_count  = var.password_require_symbol ? 1 : 0
    binlog_seconds      = var.backup_retention_days * 86400
    app_hosts           = local.app_hosts
    db_hosts            = local.db_hosts
    backup_cron         = local.backup_cron
  }
}

# ---------------- launch templates (one per DB role) ----------------
resource "aws_launch_template" "primary" {
  name          = "${var.prefix}-db-primary-lt"
  image_id      = data.aws_ssm_parameter.ubuntu_ami.value
  instance_type = var.instance_type

  iam_instance_profile {
    name = var.instance_profile
  }

  vpc_security_group_ids = [var.db_sg_id]

  # IMDSv2 only
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  # OS disk (encrypted)
  block_device_mappings {
    device_name = "/dev/sda1"
    ebs {
      volume_size           = 12
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  # separate DATA disk for /var/lib/mysql (encrypted, snapshotted every hour)
  block_device_mappings {
    device_name = "/dev/sdf"
    ebs {
      volume_size           = var.disk_gb
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/templates/db.sh.tftpl", merge(local.common, {
    role      = "primary"
    server_id = 1
  })))

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${var.prefix}-db-primary", Role = "db-primary" }
  }

  tag_specifications {
    resource_type = "volume"
    tags          = { Name = "${var.prefix}-db-primary-data" }
  }
}

resource "aws_launch_template" "replica" {
  name          = "${var.prefix}-db-replica-lt"
  image_id      = data.aws_ssm_parameter.ubuntu_ami.value
  instance_type = var.instance_type

  iam_instance_profile {
    name = var.instance_profile
  }

  vpc_security_group_ids = [var.db_sg_id]

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  block_device_mappings {
    device_name = "/dev/sda1"
    ebs {
      volume_size           = 12
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  block_device_mappings {
    device_name = "/dev/sdf"
    ebs {
      volume_size           = var.disk_gb
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/templates/db.sh.tftpl", merge(local.common, {
    role      = "replica"
    server_id = 2
  })))

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${var.prefix}-db-replica", Role = "db-replica" }
  }

  tag_specifications {
    resource_type = "volume"
    tags          = { Name = "${var.prefix}-db-replica-data" }
  }
}

# ---------------- the two servers ----------------
resource "aws_instance" "primary" {
  subnet_id                   = var.db_subnet_ids[0]
  private_ip                  = local.primary_ip
  associate_public_ip_address = false

  ebs_optimized = true

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = 12
  }

  launch_template {
    id      = aws_launch_template.primary.id
    version = aws_launch_template.primary.latest_version
  }

  tags = { Name = "${var.prefix}-db-primary", Role = "db-primary" }
}

resource "aws_instance" "replica" {
  subnet_id                   = var.db_subnet_ids[1]
  private_ip                  = local.replica_ip
  associate_public_ip_address = false

  ebs_optimized = true

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    encrypted   = true
    volume_type = "gp3"
    volume_size = 12
  }

  launch_template {
    id      = aws_launch_template.replica.id
    version = aws_launch_template.replica.latest_version
  }

  tags = { Name = "${var.prefix}-db-replica", Role = "db-replica" }

  depends_on = [aws_instance.primary]
}

# the snapshot policy finds the disk by this tag (only the DATA disk, not the OS disk)
resource "aws_ec2_tag" "data_disk_backup" {
  resource_id = one([for b in aws_instance.primary.ebs_block_device : b.volume_id if b.device_name == "/dev/sdf"])
  key         = "Backup"
  value       = "${var.prefix}-db"
}

# ---------------- hourly snapshots of the primary data disk ----------------
data "aws_iam_policy_document" "dlm_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["dlm.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "dlm" {
  name               = "${var.prefix}-dlm-role"
  assume_role_policy = data.aws_iam_policy_document.dlm_assume.json
}

resource "aws_iam_role_policy_attachment" "dlm" {
  role       = aws_iam_role.dlm.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSDataLifecycleManagerServiceRole"
}

resource "aws_dlm_lifecycle_policy" "db_snapshots" {
  description        = "${var.prefix} hourly snapshots of the DB data disk"
  execution_role_arn = aws_iam_role.dlm.arn
  state              = "ENABLED"

  policy_details {
    resource_types = ["VOLUME"]

    target_tags = {
      Backup = "${var.prefix}-db"
    }

    schedule {
      name = "every-${max(1, floor(var.rpo_minutes / 60))}h"

      create_rule {
        interval      = max(1, floor(var.rpo_minutes / 60))
        interval_unit = "HOURS"
        times         = ["00:15"]
      }

      # keep the variant retention: 14 days of hourly snapshots = 336
      retain_rule {
        count = var.backup_retention_days * 24 / max(1, floor(var.rpo_minutes / 60))
      }

      copy_tags = true
    }
  }
}

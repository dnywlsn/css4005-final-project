locals {
  # 3 tiers x 2 zones, all carved from the VPC CIDR (/16 -> /24)
  # public: 10.249.0.0/24 and 10.249.1.0/24
  # app:    10.249.10.0/24 and 10.249.11.0/24
  # db:     10.249.20.0/24 and 10.249.21.0/24
  public_cidrs = [for i in range(2) : cidrsubnet(var.vpc_cidr, 8, i)]
  app_cidrs    = [for i in range(2) : cidrsubnet(var.vpc_cidr, 8, 10 + i)]
  db_cidrs     = [for i in range(2) : cidrsubnet(var.vpc_cidr, 8, 20 + i)]
}

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "${var.prefix}-vpc" }
}

# the default security group of the VPC allows nothing (nobody should use it)
resource "aws_default_security_group" "default" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${var.prefix}-default-sg-no-rules" }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${var.prefix}-igw" }
}

# ---------------- subnets ----------------
resource "aws_subnet" "public" {
  count                   = 2
  vpc_id                  = aws_vpc.main.id
  cidr_block              = local.public_cidrs[count.index]
  availability_zone       = var.azs[count.index]
  map_public_ip_on_launch = false

  tags = { Name = "${var.prefix}-public-${count.index == 0 ? "a" : "b"}", Tier = "public" }
}

resource "aws_subnet" "app" {
  count             = 2
  vpc_id            = aws_vpc.main.id
  cidr_block        = local.app_cidrs[count.index]
  availability_zone = var.azs[count.index]

  tags = { Name = "${var.prefix}-app-${count.index == 0 ? "a" : "b"}", Tier = "app" }
}

resource "aws_subnet" "db" {
  count             = 2
  vpc_id            = aws_vpc.main.id
  cidr_block        = local.db_cidrs[count.index]
  availability_zone = var.azs[count.index]

  tags = { Name = "${var.prefix}-db-${count.index == 0 ? "a" : "b"}", Tier = "db" }
}

# ---------------- NAT (one for both zones, see ADR-001) ----------------
resource "aws_eip" "nat" {
  count  = var.enable_nat ? 1 : 0
  domain = "vpc"
  tags   = { Name = "${var.prefix}-nat-eip" }
}

resource "aws_nat_gateway" "nat" {
  count         = var.enable_nat ? 1 : 0
  allocation_id = aws_eip.nat[0].id
  subnet_id     = aws_subnet.public[0].id
  tags          = { Name = "${var.prefix}-nat" }

  depends_on = [aws_internet_gateway.igw]
}

# ---------------- route tables ----------------
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${var.prefix}-rt-public" }

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }
}

resource "aws_route_table" "app" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${var.prefix}-rt-app" }
}

resource "aws_route_table" "db" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${var.prefix}-rt-db" }
}

# default route to the internet through the NAT (only when NAT is on)
resource "aws_route" "app_nat" {
  count                  = var.enable_nat ? 1 : 0
  route_table_id         = aws_route_table.app.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.nat[0].id
}

resource "aws_route" "db_nat" {
  count                  = var.enable_nat ? 1 : 0
  route_table_id         = aws_route_table.db.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.nat[0].id
}

resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "app" {
  count          = 2
  subnet_id      = aws_subnet.app[count.index].id
  route_table_id = aws_route_table.app.id
}

resource "aws_route_table_association" "db" {
  count          = 2
  subnet_id      = aws_subnet.db[count.index].id
  route_table_id = aws_route_table.db.id
}

# S3 gateway endpoint: free, and S3 traffic (backups) does not go through the NAT
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.app.id, aws_route_table.db.id]

  tags = { Name = "${var.prefix}-s3-endpoint" }
}

# ---------------- security groups (chained by reference) ----------------
# internet -> ALB (80/443 only)
resource "aws_security_group" "alb" {
  name        = "${var.prefix}-alb-sg"
  description = "Load balancer: 80 and 443 from the internet"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${var.prefix}-alb-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTP from internet (redirects to HTTPS)"
  cidr_ipv4         = "0.0.0.0/0"
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "alb_https" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTPS from internet"
  cidr_ipv4         = "0.0.0.0/0"
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}

# ALB can only send traffic to the k3s nodes on port 80
resource "aws_vpc_security_group_egress_rule" "alb_to_nodes" {
  security_group_id            = aws_security_group.alb.id
  description                  = "ALB to nodes (ingress, port 80)"
  referenced_security_group_id = aws_security_group.node.id
  from_port                    = 80
  to_port                      = 80
  ip_protocol                  = "tcp"
}

# k3s nodes (app tier): port 80 only from the ALB SG
resource "aws_security_group" "node" {
  name        = "${var.prefix}-node-sg"
  description = "k3s nodes: traffic only from the ALB and from each other"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${var.prefix}-node-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "node_from_alb" {
  security_group_id            = aws_security_group.node.id
  description                  = "Ingress (Traefik) from ALB"
  referenced_security_group_id = aws_security_group.alb.id
  from_port                    = 80
  to_port                      = 80
  ip_protocol                  = "tcp"
}

# nodes talk to each other (API 6443, kubelet 10250, flannel vxlan 8472/udp, ...)
resource "aws_vpc_security_group_ingress_rule" "node_self" {
  security_group_id            = aws_security_group.node.id
  description                  = "Node to node (k3s)"
  referenced_security_group_id = aws_security_group.node.id
  ip_protocol                  = "-1"
}

resource "aws_vpc_security_group_egress_rule" "node_all" {
  security_group_id = aws_security_group.node.id
  description       = "Outbound (NAT): packages, ECR, SSM"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# DB tier: MySQL port only from the node SG (and replication inside the db SG)
resource "aws_security_group" "db" {
  name        = "${var.prefix}-db-sg"
  description = "MySQL only from the app nodes"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${var.prefix}-db-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "db_from_nodes" {
  security_group_id            = aws_security_group.db.id
  description                  = "MySQL from app nodes"
  referenced_security_group_id = aws_security_group.node.id
  from_port                    = 3306
  to_port                      = 3306
  ip_protocol                  = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "db_replication" {
  security_group_id            = aws_security_group.db.id
  description                  = "MySQL replication between db servers"
  referenced_security_group_id = aws_security_group.db.id
  from_port                    = 3306
  to_port                      = 3306
  ip_protocol                  = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "db_all" {
  security_group_id = aws_security_group.db.id
  description       = "Outbound (NAT): packages, SSM, S3"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# ---------------- second layer: NACL on the db subnets ----------------
# NACL is stateless, so the answers (ephemeral ports) must be allowed too.
resource "aws_network_acl" "db" {
  vpc_id     = aws_vpc.main.id
  subnet_ids = aws_subnet.db[*].id
  tags       = { Name = "${var.prefix}-nacl-db" }
}

# inbound: MySQL from the app subnets
resource "aws_network_acl_rule" "in_mysql_app" {
  count          = 2
  network_acl_id = aws_network_acl.db.id
  rule_number    = 100 + count.index
  egress         = false
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = local.app_cidrs[count.index]
  from_port      = 3306
  to_port        = 3306
}

# inbound: MySQL replication from the db subnets
resource "aws_network_acl_rule" "in_mysql_db" {
  count          = 2
  network_acl_id = aws_network_acl.db.id
  rule_number    = 110 + count.index
  egress         = false
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = local.db_cidrs[count.index]
  from_port      = 3306
  to_port        = 3306
}

# inbound: answers to our own outbound connections (NAT, S3, SSM, packages).
# Split in two rules so that port 3389 is not inside the allowed range.
resource "aws_network_acl_rule" "in_ephemeral_low" {
  network_acl_id = aws_network_acl.db.id
  rule_number    = 200
  egress         = false
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = "0.0.0.0/0"
  from_port      = 1024
  to_port        = 3388
}

resource "aws_network_acl_rule" "in_ephemeral_high" {
  network_acl_id = aws_network_acl.db.id
  rule_number    = 201
  egress         = false
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = "0.0.0.0/0"
  from_port      = 3390
  to_port        = 65535
}

# outbound: answers to the app subnets
resource "aws_network_acl_rule" "out_ephemeral_app" {
  count          = 2
  network_acl_id = aws_network_acl.db.id
  rule_number    = 100 + count.index
  egress         = true
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = local.app_cidrs[count.index]
  from_port      = 1024
  to_port        = 65535
}

# outbound: replication traffic between the db subnets (both directions of the stream)
resource "aws_network_acl_rule" "out_mysql_db" {
  count          = 2
  network_acl_id = aws_network_acl.db.id
  rule_number    = 110 + count.index
  egress         = true
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = local.db_cidrs[count.index]
  from_port      = 1024
  to_port        = 65535
}

# outbound: HTTPS and HTTP to the internet through the NAT
resource "aws_network_acl_rule" "out_https" {
  network_acl_id = aws_network_acl.db.id
  rule_number    = 200
  egress         = true
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = "0.0.0.0/0"
  from_port      = 443
  to_port        = 443
}

resource "aws_network_acl_rule" "out_http" {
  network_acl_id = aws_network_acl.db.id
  rule_number    = 210
  egress         = true
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = "0.0.0.0/0"
  from_port      = 80
  to_port        = 80
}

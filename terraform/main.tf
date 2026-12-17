data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  # two zones in one region (see variant: 3 tiers x 2 zones)
  azs = slice(data.aws_availability_zones.available.names, 0, 2)
}

module "network" {
  source     = "./modules/network"
  prefix     = var.prefix
  vpc_cidr   = var.vpc_cidr
  azs        = local.azs
  region     = var.region
  enable_nat = var.enable_nat
}

module "storage" {
  source                = "./modules/storage"
  prefix                = var.prefix
  backup_retention_days = var.backup_retention_days
}

module "security" {
  source                  = "./modules/security"
  prefix                  = var.prefix
  region                  = var.region
  bucket_arn              = module.storage.bucket_arn
  ecr_arn                 = module.storage.ecr_arn
  github_repo             = var.github_repo
  password_min_length     = var.password_min_length
  password_require_symbol = var.password_require_symbol
}

module "database" {
  source                  = "./modules/database"
  prefix                  = var.prefix
  region                  = var.region
  vpc_cidr                = var.vpc_cidr
  azs                     = local.azs
  db_subnet_ids           = module.network.db_subnet_ids
  db_subnet_cidrs         = module.network.db_subnet_cidrs
  app_subnet_cidrs        = module.network.app_subnet_cidrs
  db_sg_id                = module.network.db_sg_id
  instance_profile        = module.security.db_instance_profile
  instance_type           = var.db_instance_type
  disk_gb                 = var.db_disk_gb
  bucket_name             = module.storage.bucket_name
  backup_retention_days   = var.backup_retention_days
  rpo_minutes             = var.rpo_minutes
  password_min_length     = var.password_min_length
  password_require_symbol = var.password_require_symbol

  # the DB servers need the NAT (packages) and the secrets (read at boot)
  depends_on = [module.network, module.security]
}

module "cluster" {
  source                  = "./modules/cluster"
  prefix                  = var.prefix
  region                  = var.region
  azs                     = local.azs
  app_subnet_ids          = module.network.app_subnet_ids
  app_subnet_cidrs        = module.network.app_subnet_cidrs
  node_sg_id              = module.network.node_sg_id
  instance_profile        = module.security.node_instance_profile
  instance_type           = var.node_instance_type
  ecr_registry            = module.storage.ecr_registry
  ecr_repo_url            = module.storage.ecr_url
  bucket_name             = module.storage.bucket_name
  db_host                 = module.database.primary_ip
  github_repo             = var.github_repo
  app_name                = var.theme
  app_owner               = var.app_owner
  hpa_cpu_target          = var.hpa_cpu_target
  password_min_length     = var.password_min_length
  password_require_symbol = var.password_require_symbol
  traffic_pattern         = var.traffic_pattern

  # nodes need the NAT, the secrets and a running database
  depends_on = [module.network, module.security, module.database]
}

module "loadbalancer" {
  source            = "./modules/loadbalancer"
  prefix            = var.prefix
  vpc_id            = module.network.vpc_id
  public_subnet_ids = module.network.public_subnet_ids
  alb_sg_id         = module.network.alb_sg_id
  nodes             = module.cluster.nodes
}

module "monitoring" {
  source             = "./modules/monitoring"
  prefix             = var.prefix
  region             = var.region
  alert_email        = var.alert_email
  alert_cpu_pct      = var.alert_cpu_pct
  alert_5xx_per_min  = var.alert_5xx_per_min
  monthly_budget_usd = var.monthly_budget_usd
  alb_arn_suffix     = module.loadbalancer.alb_arn_suffix
  tg_arn_suffix      = module.loadbalancer.tg_arn_suffix
  nodes              = module.cluster.nodes
  db_primary_id      = module.database.primary_id
  db_replica_id      = module.database.replica_id
}

data "google_project" "this" {}

data "google_compute_zones" "available" {
  status = "UP"
}

locals {
  # two zones in one region (variant: 3 tiers x 2 zones)
  zones = slice(sort(data.google_compute_zones.available.names), 0, 2)

  apis = [
    "compute.googleapis.com",
    "iam.googleapis.com",
    "iamcredentials.googleapis.com",
    "sts.googleapis.com",
    "iap.googleapis.com",
    "secretmanager.googleapis.com",
    "artifactregistry.googleapis.com",
    "containerscanning.googleapis.com",
    "storage.googleapis.com",
    "logging.googleapis.com",
    "monitoring.googleapis.com",
    "cloudresourcemanager.googleapis.com",
    "billingbudgets.googleapis.com",
    "serviceusage.googleapis.com",
  ]
}

resource "google_project_service" "apis" {
  for_each           = toset(local.apis)
  service            = each.value
  disable_on_destroy = false
}

module "network" {
  source     = "./modules/network"
  prefix     = var.prefix
  vpc_cidr   = var.vpc_cidr
  region     = var.region
  enable_nat = var.enable_nat

  depends_on = [google_project_service.apis]
}

module "storage" {
  source                = "./modules/storage"
  prefix                = var.prefix
  region                = var.region
  backup_retention_days = var.backup_retention_days

  depends_on = [google_project_service.apis]
}

module "security" {
  source                  = "./modules/security"
  prefix                  = var.prefix
  project_id              = var.project_id
  bucket_name             = module.storage.bucket_name
  repo_id                 = module.storage.repo_id
  region                  = var.region
  github_repo             = var.github_repo
  password_min_length     = var.password_min_length
  password_require_symbol = var.password_require_symbol

  depends_on = [google_project_service.apis]
}

module "database" {
  source                  = "./modules/database"
  prefix                  = var.prefix
  project_id              = var.project_id
  region                  = var.region
  zones                   = local.zones
  subnet_id               = module.network.db_subnet_id
  db_subnet_cidr          = module.network.db_subnet_cidr
  app_subnet_cidr         = module.network.app_subnet_cidr
  service_account_email   = module.security.db_sa_email
  machine_type            = var.db_machine_type
  disk_gb                 = var.db_disk_gb
  bucket_name             = module.storage.bucket_name
  backup_retention_days   = var.backup_retention_days
  rpo_minutes             = var.rpo_minutes
  password_min_length     = var.password_min_length
  password_require_symbol = var.password_require_symbol

  # the DB servers need the NAT (packages), the firewall rules and the secrets
  depends_on = [module.network, module.security]
}

module "cluster" {
  source                  = "./modules/cluster"
  prefix                  = var.prefix
  project_id              = var.project_id
  region                  = var.region
  zones                   = local.zones
  subnet_id               = module.network.app_subnet_id
  app_subnet_cidr         = module.network.app_subnet_cidr
  service_account_email   = module.security.node_sa_email
  ci_service_account      = module.security.ci_sa_email
  machine_type            = var.node_machine_type
  registry_host           = module.storage.registry_host
  registry_path           = module.storage.registry_path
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
  source = "./modules/loadbalancer"
  prefix = var.prefix
  nodes  = module.cluster.nodes

  depends_on = [google_project_service.apis]
}

module "monitoring" {
  source             = "./modules/monitoring"
  prefix             = var.prefix
  project_id         = var.project_id
  project_number     = data.google_project.this.number
  billing_account    = var.billing_account
  alert_email        = var.alert_email
  alert_cpu_pct      = var.alert_cpu_pct
  alert_5xx_per_min  = var.alert_5xx_per_min
  monthly_budget_usd = var.monthly_budget_usd
  url_map_name       = module.loadbalancer.url_map_name
  backend_service    = module.loadbalancer.backend_service_name

  depends_on = [google_project_service.apis]
}

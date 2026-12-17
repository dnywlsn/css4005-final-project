# My personal variant. No secrets in this file.
prefix                  = "ci-aizhan-sagatova-4011"
theme                   = "hackathon-teams"
vpc_cidr                = "10.249.0.0/16"
traffic_pattern         = "scheduled-peaks"
rpo_minutes             = 60
rto_minutes             = 30
monthly_budget_usd      = 40
db_engine               = "mysql"
clickhouse_required     = false
cluster                 = "k3s-fixed-3-nodes"
hpa_cpu_target          = 60
password_min_length     = 16
password_require_symbol = false
alert_cpu_pct           = 60
alert_5xx_per_min       = 20
backup_retention_days   = 14

# other settings
project_id      = "ci-aizhan-sagatova-4011-final"
billing_account = "" # fill in: Billing, Account management, Billing account ID (01ABCD-234567-89EFGH)
region          = "europe-west3"
alert_email     = "ayzhansagatova@icloud.com"
github_repo     = "CHANGE-ME/CHANGE-ME" # owner/repo of my public repository
app_owner       = "Sagatova Aizhan (CHANGE-ME student id)"

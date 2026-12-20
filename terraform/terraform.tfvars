# Personal variant: non-secret settings only; do not share with other students.
theme                   = "Parking permits"
resource_prefix         = "ci-tumewu-moniqueemil-2791"
vpc_cidr                = "10.96.0.0/16"
traffic_pattern         = "steady"
rpo_minutes             = 15
rto_minutes             = 240
monthly_budget_usd      = 25
db_engine               = "postgresql"
clickhouse_required     = false
cluster                 = "k3s-on-autoscaled-vms"
hpa_cpu_target          = 60
password_min_length     = 15
password_require_symbol = false
alert_cpu_pct           = 70
alert_5xx_per_min       = 5
backup_retention_days   = 7
region                  = "us-east-1"

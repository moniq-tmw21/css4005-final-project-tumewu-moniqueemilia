# Phase 2: live resources. Review a Terraform plan and Learner Lab budget BEFORE apply.
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
  filter {
    name   = "state"
    values = ["available"]
  }
}

locals {
  app_subnets = [for key in ["app-1", "app-2"] : module.network.subnets[key]]
  db_subnets  = [for key in ["db-1", "db-2"] : module.network.subnets[key]]
  server_ip   = cidrhost(local.app_subnets[0].cidr, 10)
  primary_ip  = cidrhost(local.db_subnets[0].cidr, 10)
  replica_ip  = cidrhost(local.db_subnets[1].cidr, 10)
}

module "loadbalancer" {
  source          = "./modules/loadbalancer"
  resource_prefix = var.resource_prefix
  vpc_id          = module.network.vpc_id
  subnet_ids      = [for key in ["public-1", "public-2"] : module.network.subnets[key].id]
  security_group  = module.network.security_groups.alb
  depends_on      = [module.network]
}

module "cluster" {
  source           = "./modules/cluster"
  resource_prefix  = var.resource_prefix
  region           = var.region
  ami_id           = data.aws_ami.ubuntu.id
  instance_profile = "LabInstanceProfile"
  subnet_ids       = [for subnet in local.app_subnets : subnet.id]
  security_group   = module.network.security_groups.app
  server_ip        = local.server_ip
  target_group_arn = module.loadbalancer.target_group_arn
  token_parameter  = module.secrets.parameter_paths.k3s_token
  ecr_repository   = aws_ecr_repository.app.repository_url
  node_cpu_target  = 60
  common_bootstrap = file("${path.module}/bootstrap/common.sh")
  depends_on       = [module.network, module.secrets, module.loadbalancer]
}

module "database" {
  source                  = "./modules/database"
  resource_prefix         = var.resource_prefix
  region                  = var.region
  ami_id                  = data.aws_ami.ubuntu.id
  instance_profile        = "LabInstanceProfile"
  subnet_ids              = [for subnet in local.db_subnets : subnet.id]
  availability_zones      = [for subnet in local.db_subnets : subnet.az]
  app_cidrs               = [for subnet in local.app_subnets : subnet.cidr]
  primary_ip              = local.primary_ip
  replica_ip              = local.replica_ip
  security_group          = module.network.security_groups.db
  backup_bucket           = module.storage.backups_bucket
  retention_days          = var.backup_retention_days
  min_password_length     = var.password_min_length
  require_password_symbol = var.password_require_symbol
  common_bootstrap        = file("${path.module}/bootstrap/common.sh")
  role_sql                = file("${path.module}/../app/sql/postgres_roles.sql")
  depends_on              = [module.network, module.storage, module.secrets]
}

module "monitoring" {
  source          = "./modules/monitoring"
  resource_prefix = var.resource_prefix
  alb_suffix      = module.loadbalancer.alb_suffix
  tg_suffix       = module.loadbalancer.tg_suffix
  asg_name        = module.cluster.asg_name
  cpu_threshold   = var.alert_cpu_pct
  error_threshold = var.alert_5xx_per_min
}

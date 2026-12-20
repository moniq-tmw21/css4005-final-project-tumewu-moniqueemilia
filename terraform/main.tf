data "aws_availability_zones" "available" {
  state = "available"
}
data "aws_caller_identity" "current" {}

module "network" {
  source          = "./modules/network"
  resource_prefix = var.resource_prefix
  vpc_cidr        = var.vpc_cidr
  azs             = slice(data.aws_availability_zones.available.names, 0, 2)
}

module "storage" {
  source          = "./modules/storage"
  resource_prefix = var.resource_prefix
  account_id      = data.aws_caller_identity.current.account_id
  retention_days  = var.backup_retention_days
}

module "secrets" {
  source          = "./modules/secrets"
  resource_prefix = var.resource_prefix
  min_length      = var.password_min_length
  require_symbol  = var.password_require_symbol
}

resource "aws_ecr_repository" "app" {
  name                 = "${var.resource_prefix}-app"
  image_tag_mutability = "IMMUTABLE"
  image_scanning_configuration {
    scan_on_push = true
  }
  encryption_configuration {
    encryption_type = "AES256"
  }
}

resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep 10 most recent images for reproducible rollback"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 10
      }
      action = { type = "expire" }
    }]
  })
}

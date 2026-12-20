locals {
  db_roles = toset(["admin", "app_rw", "app_ro", "replication"])
}
resource "random_password" "db" {
  for_each    = local.db_roles
  length      = max(24, var.min_length)
  special     = var.require_symbol
  min_special = var.require_symbol ? 1 : 0
  min_upper   = 1
  min_lower   = 1
  min_numeric = 1
}
resource "random_password" "app_key" {
  length      = 48
  special     = false
  min_upper   = 1
  min_lower   = 1
  min_numeric = 1
}
resource "random_password" "k3s_token" {
  length      = 48
  special     = false
  min_upper   = 1
  min_lower   = 1
  min_numeric = 1
}
resource "aws_ssm_parameter" "db" {
  for_each = local.db_roles
  name     = "/${var.resource_prefix}/db/${each.key}"
  type     = "SecureString"
  value    = random_password.db[each.key].result
  tags     = { Name = "${var.resource_prefix}-db-${each.key}" }
}
resource "aws_ssm_parameter" "app_key" {
  name  = "/${var.resource_prefix}/app/secret-key"
  type  = "SecureString"
  value = random_password.app_key.result
  tags  = { Name = "${var.resource_prefix}-app-key" }
}
resource "aws_ssm_parameter" "k3s_token" {
  name  = "/${var.resource_prefix}/k3s/token"
  type  = "SecureString"
  value = random_password.k3s_token.result
  tags  = { Name = "${var.resource_prefix}-k3s-token" }
}

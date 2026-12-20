output "vpc_id" {
  value = module.network.vpc_id
}
output "subnets" {
  value = module.network.subnets
}
output "security_groups" {
  value = module.network.security_groups
}
output "attachments_bucket" {
  value = module.storage.attachments_bucket
}
output "backups_bucket" {
  value = module.storage.backups_bucket
}
output "ecr_repository_url" {
  value = aws_ecr_repository.app.repository_url
}
output "secret_parameter_paths" {
  description = "SSM parameter names, not their secret values."
  value       = module.secrets.parameter_paths
}

output "attachments_bucket" {
  value = local.bucket_names["files"]
}
output "backups_bucket" {
  value = local.bucket_names["backups"]
}

# Learner Lab denies GetBucketObjectLockConfiguration. Existing buckets
# are retained and verified separately; supported S3 configuration is IaC-managed.
locals {
  bucket_names = {
    for kind in ["files", "backups"] :
    kind => "${var.resource_prefix}-${kind}-${var.account_id}"
  }
}
resource "aws_s3_bucket_public_access_block" "project" {
  for_each                = local.bucket_names
  bucket                  = each.value
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}
resource "aws_s3_bucket_versioning" "project" {
  for_each = local.bucket_names
  bucket   = each.value
  versioning_configuration {
    status = "Enabled"
  }
}
resource "aws_s3_bucket_server_side_encryption_configuration" "project" {
  for_each = local.bucket_names
  bucket   = each.value
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}
resource "aws_s3_bucket_lifecycle_configuration" "files" {
  bucket     = local.bucket_names["files"]
  depends_on = [aws_s3_bucket_versioning.project]
  rule {
    id     = "attachment-version-lifecycle"
    status = "Enabled"
    filter {}
    transition {
      days          = 30
      storage_class = "STANDARD_IA"
    }
    noncurrent_version_expiration {
      noncurrent_days = var.retention_days
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}
resource "aws_s3_bucket_lifecycle_configuration" "backups" {
  bucket     = local.bucket_names["backups"]
  depends_on = [aws_s3_bucket_versioning.project]
  rule {
    id     = "backup-retention"
    status = "Enabled"
    filter {}
    expiration {
      days = var.retention_days
    }
    noncurrent_version_expiration {
      noncurrent_days = 1
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}
resource "aws_s3_bucket_policy" "https_only" {
  for_each = local.bucket_names
  bucket   = each.value
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = ["arn:aws:s3:::${each.value}", "arn:aws:s3:::${each.value}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })
  depends_on = [aws_s3_bucket_public_access_block.project]
}

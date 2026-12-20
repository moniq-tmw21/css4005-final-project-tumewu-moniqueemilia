locals {
  roles = {
    primary = { index = 0, ip = var.primary_ip }
    replica = { index = 1, ip = var.replica_ip }
  }
}

resource "aws_ebs_volume" "data" {
  for_each          = local.roles
  availability_zone = var.availability_zones[each.value.index]
  encrypted         = true
  size              = 12
  type              = "gp3"
  tags = {
    Name    = "${var.resource_prefix}-postgres-${each.key}-data"
    Project = var.resource_prefix
    Role    = each.key
  }
}

resource "aws_launch_template" "db" {
  for_each      = local.roles
  name          = "${var.resource_prefix}-postgres-${each.key}"
  image_id      = var.ami_id
  instance_type = "t3.small"
  iam_instance_profile {
    name = var.instance_profile
  }
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "disabled"
  }
  block_device_mappings {
    device_name = "/dev/sda1"
    ebs {
      encrypted             = true
      volume_type           = "gp3"
      volume_size           = 12
      delete_on_termination = true
    }
  }
  # The durable data volume is attached by Terraform, not part of the root disk.
  user_data = base64gzip(join("\n", [
    "#!/bin/bash",
    "export PROJECT='${var.resource_prefix}'",
    "export REGION='${var.region}'",
    "export DB_ROLE='${each.key}'",
    "export DB_IP='${each.value.ip}'",
    "export PRIMARY_IP='${var.primary_ip}'",
    "export REPLICA_IP='${var.replica_ip}'",
    "export APP_CIDR_1='${var.app_cidrs[0]}'",
    "export APP_CIDR_2='${var.app_cidrs[1]}'",
    "export DATA_VOLUME='${aws_ebs_volume.data[each.key].id}'",
    "export BACKUP_BUCKET='${var.backup_bucket}'",
    "export RETENTION_DAYS='${var.retention_days}'",
    "export MIN_PASSWORD_LENGTH='${var.min_password_length}'",
    "export REQUIRE_SYMBOL='${var.require_password_symbol ? 1 : 0}'",
    "export ROLE_SQL_B64='${base64encode(var.role_sql)}'",
    var.common_bootstrap,
    file("${path.module}/scripts/postgres.sh")
  ]))
  tag_specifications {
    resource_type = "instance"
    tags = {
      Name    = "${var.resource_prefix}-postgres-${each.key}"
      Project = var.resource_prefix
      Role    = each.key
    }
  }
  tag_specifications {
    resource_type = "volume"
    tags = {
      Name    = "${var.resource_prefix}-postgres-${each.key}-root"
      Project = var.resource_prefix
    }
  }
  tags = { Name = "${var.resource_prefix}-postgres-${each.key}" }
}
resource "aws_network_interface" "db" {
  for_each        = local.roles
  subnet_id       = var.subnet_ids[each.value.index]
  private_ips     = [each.value.ip]
  security_groups = [var.security_group]
  tags = {
    Name    = "${var.resource_prefix}-postgres-${each.key}-eni"
    Project = var.resource_prefix
  }
}
resource "aws_instance" "db" {
  for_each = local.roles
  network_interface {
    network_interface_id  = aws_network_interface.db[each.key].id
    device_index          = 0
    delete_on_termination = false
  }
  launch_template {
    id      = aws_launch_template.db[each.key].id
    version = aws_launch_template.db[each.key].latest_version
  }
  tags = {
    Name    = "${var.resource_prefix}-postgres-${each.key}"
    Project = var.resource_prefix
  }
}
resource "aws_volume_attachment" "data" {
  for_each    = local.roles
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.data[each.key].id
  instance_id = aws_instance.db[each.key].id
}

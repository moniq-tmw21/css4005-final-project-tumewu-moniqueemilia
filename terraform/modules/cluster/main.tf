locals {
  common_environment = [
    "#!/bin/bash",
    "export PROJECT='${var.resource_prefix}'",
    "export REGION='${var.region}'",
    "export SERVER_IP='${var.server_ip}'",
    "export TOKEN_PARAMETER='${var.token_parameter}'",
    "export ECR_REPOSITORY='${var.ecr_repository}'",
    "export K3S_VERSION='v1.34.5+k3s1'",
    var.common_bootstrap
  ]
  roles = ["server", "agent"]
}

resource "aws_launch_template" "node" {
  for_each               = toset(local.roles)
  name                   = "${var.resource_prefix}-k3s-${each.key}"
  image_id               = var.ami_id
  instance_type          = "t3.small"
  vpc_security_group_ids = each.key == "agent" ? [var.security_group] : null
  iam_instance_profile {
    name = var.instance_profile
  }
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
    instance_metadata_tags      = "disabled"
  }
  block_device_mappings {
    device_name = "/dev/sda1"
    ebs {
      volume_type           = "gp3"
      volume_size           = 16
      encrypted             = true
      delete_on_termination = true
    }
  }
  monitoring {
    enabled = false
  }
  user_data = base64encode(join("\n", concat(local.common_environment, [
    "export NODE_ROLE='${each.key}'",
    file("${path.module}/scripts/k3s.sh")
  ])))
  tag_specifications {
    resource_type = "instance"
    tags = {
      Name    = "${var.resource_prefix}-k3s-${each.key}"
      Project = var.resource_prefix
      Role    = "k3s-${each.key}"
    }
  }
  tag_specifications {
    resource_type = "volume"
    tags = {
      Name    = "${var.resource_prefix}-k3s-${each.key}-root"
      Project = var.resource_prefix
    }
  }
  tags = { Name = "${var.resource_prefix}-k3s-${each.key}" }
}

resource "aws_network_interface" "server" {
  subnet_id       = var.subnet_ids[0]
  private_ips     = [var.server_ip]
  security_groups = [var.security_group]
  tags = {
    Name    = "${var.resource_prefix}-k3s-server-eni"
    Project = var.resource_prefix
  }
}

resource "aws_instance" "server" {
  network_interface {
    network_interface_id  = aws_network_interface.server.id
    device_index          = 0
    delete_on_termination = false
  }
  launch_template {
    id      = aws_launch_template.node["server"].id
    version = aws_launch_template.node["server"].latest_version
  }
  tags = {
    Name    = "${var.resource_prefix}-k3s-server"
    Project = var.resource_prefix
  }
}

resource "aws_autoscaling_group" "agents" {
  name                      = "${var.resource_prefix}-k3s-agents"
  min_size                  = 2
  desired_capacity          = 2
  max_size                  = 4
  vpc_zone_identifier       = var.subnet_ids
  target_group_arns         = [var.target_group_arn]
  health_check_type         = "EC2"
  health_check_grace_period = 600
  default_instance_warmup   = 300
  enabled_metrics           = ["GroupDesiredCapacity", "GroupInServiceInstances"]
  launch_template {
    id      = aws_launch_template.node["agent"].id
    version = aws_launch_template.node["agent"].latest_version
  }
  tag {
    key                 = "Name"
    value               = "${var.resource_prefix}-k3s-agent"
    propagate_at_launch = true
  }
  tag {
    key                 = "Project"
    value               = var.resource_prefix
    propagate_at_launch = true
  }
  lifecycle {
    ignore_changes = [desired_capacity]
  }
  depends_on = [aws_instance.server]
}

resource "aws_autoscaling_policy" "steady" {
  name                      = "${var.resource_prefix}-steady-cpu"
  autoscaling_group_name    = aws_autoscaling_group.agents.name
  policy_type               = "TargetTrackingScaling"
  estimated_instance_warmup = 300
  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value = var.node_cpu_target
  }
}

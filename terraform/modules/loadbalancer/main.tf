terraform {
  required_providers {
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }
}
resource "aws_lb" "main" {
  name                       = "${var.resource_prefix}-alb"
  internal                   = false
  load_balancer_type         = "application"
  security_groups            = [var.security_group]
  subnets                    = var.subnet_ids
  drop_invalid_header_fields = true
  tags                       = { Name = "${var.resource_prefix}-alb" }
}
resource "aws_lb_target_group" "app" {
  name                 = "${var.resource_prefix}-tg"
  port                 = 30080
  protocol             = "HTTP"
  target_type          = "instance"
  vpc_id               = var.vpc_id
  deregistration_delay = 30
  health_check {
    enabled             = true
    path                = "/readyz"
    protocol            = "HTTP"
    port                = "traffic-port"
    matcher             = "200"
    interval            = 20
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
  tags = { Name = "${var.resource_prefix}-tg" }
}
resource "tls_private_key" "lab" {
  algorithm = "RSA"
  rsa_bits  = 2048
}
resource "tls_self_signed_cert" "lab" {
  private_key_pem       = tls_private_key.lab.private_key_pem
  validity_period_hours = 720
  early_renewal_hours   = 24
  allowed_uses          = ["digital_signature", "key_encipherment", "server_auth"]
  dns_names             = [aws_lb.main.dns_name]
  subject {
    common_name  = aws_lb.main.dns_name
    organization = "CSS4005 Learner Lab"
  }
}
resource "aws_acm_certificate" "lab" {
  private_key      = tls_private_key.lab.private_key_pem
  certificate_body = tls_self_signed_cert.lab.cert_pem
  tags             = { Name = "${var.resource_prefix}-lab-cert" }
  lifecycle {
    create_before_destroy = true
  }
}
resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.main.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate.lab.arn
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"
  default_action {
    type = "redirect"
    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

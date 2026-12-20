locals {
  tiers = {
    public = [0, 1]
    app    = [10, 11]
    db     = [20, 21]
  }
  subnet_map = merge([
    for tier, offsets in local.tiers : {
      for i, offset in offsets : "${tier}-${i + 1}" => {
        tier = tier
        az   = var.azs[i]
        cidr = cidrsubnet(var.vpc_cidr, 8, offset)
      }
    }
  ]...)
}

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${var.resource_prefix}-vpc" }
}

resource "aws_subnet" "tier" {
  for_each                = local.subnet_map
  vpc_id                  = aws_vpc.main.id
  availability_zone       = each.value.az
  cidr_block              = each.value.cidr
  map_public_ip_on_launch = false
  tags                    = { Name = "${var.resource_prefix}-${each.key}", Tier = each.value.tier }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${var.resource_prefix}-igw" }
}

# Single NAT Gateway for both AZs is a deliberate cost/availability trade-off.
# NAT/ALB/EC2 are billable. Never apply without a confirmed Learner Lab budget.
resource "aws_eip" "nat" {
  domain = "vpc"
  tags   = { Name = "${var.resource_prefix}-nat-eip" }
}

resource "aws_nat_gateway" "main" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.tier["public-1"].id
  depends_on    = [aws_internet_gateway.main]
  tags          = { Name = "${var.resource_prefix}-nat" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${var.resource_prefix}-public-rt" }
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${var.resource_prefix}-private-rt" }
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.main.id
  }
}

resource "aws_route_table_association" "tier" {
  for_each       = local.subnet_map
  subnet_id      = aws_subnet.tier[each.key].id
  route_table_id = each.value.tier == "public" ? aws_route_table.public.id : aws_route_table.private.id
}

resource "aws_security_group" "alb" {
  name        = "${var.resource_prefix}-alb-sg"
  description = "Public HTTP and HTTPS only"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${var.resource_prefix}-alb-sg" }
}
resource "aws_security_group" "app" {
  name        = "${var.resource_prefix}-app-sg"
  description = "NodePort from ALB and internal k3s traffic"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${var.resource_prefix}-app-sg" }
}
resource "aws_security_group" "db" {
  name        = "${var.resource_prefix}-db-sg"
  description = "PostgreSQL from app or replica only"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${var.resource_prefix}-db-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "alb" {
  for_each          = toset(["80", "443"])
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = tonumber(each.key)
  to_port           = tonumber(each.key)
}
resource "aws_vpc_security_group_egress_rule" "alb_to_app" {
  security_group_id            = aws_security_group.alb.id
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = 30080
  to_port                      = 30080
}
resource "aws_vpc_security_group_ingress_rule" "app_from_alb" {
  security_group_id            = aws_security_group.app.id
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = 30080
  to_port                      = 30080
}

resource "aws_vpc_security_group_ingress_rule" "k3s_tcp" {
  for_each                     = toset(["6443", "10250", "30080"])
  security_group_id            = aws_security_group.app.id
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = tonumber(each.key)
  to_port                      = tonumber(each.key)
}
resource "aws_vpc_security_group_ingress_rule" "k3s_vxlan" {
  security_group_id            = aws_security_group.app.id
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "udp"
  from_port                    = 8472
  to_port                      = 8472
}
resource "aws_vpc_security_group_ingress_rule" "db_from_app" {
  security_group_id            = aws_security_group.db.id
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}
resource "aws_vpc_security_group_ingress_rule" "replication" {
  security_group_id            = aws_security_group.db.id
  referenced_security_group_id = aws_security_group.db.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

# Outbound enabled for package/security updates and authenticated AWS APIs.
# Private subnets cannot accept unsolicited Internet connections.
resource "aws_vpc_security_group_egress_rule" "private" {
  for_each          = { app = aws_security_group.app.id, db = aws_security_group.db.id }
  security_group_id = each.value
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# Stateless second layer. PostgreSQL requests may enter only from app/db
# subnets; ephemeral response ranges are needed for outbound HTTPS/DNS and
# replication. Stateful security groups remain authoritative.
resource "aws_network_acl" "db" {
  vpc_id     = aws_vpc.main.id
  subnet_ids = [for name, subnet in aws_subnet.tier : subnet.id if local.subnet_map[name].tier == "db"]
  tags       = { Name = "${var.resource_prefix}-db-nacl" }
}

locals {
  db_sources = [for name, subnet in local.subnet_map : subnet.cidr if contains(["app", "db"], subnet.tier)]
}
resource "aws_network_acl_rule" "db_postgres" {
  for_each       = { for i, cidr in local.db_sources : tostring(i) => cidr }
  network_acl_id = aws_network_acl.db.id
  rule_number    = 100 + tonumber(each.key)
  egress         = false
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = each.value
  from_port      = 5432
  to_port        = 5432
}
resource "aws_network_acl_rule" "db_inbound_ephemeral" {
  network_acl_id = aws_network_acl.db.id
  rule_number    = 200
  egress         = false
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = "0.0.0.0/0"
  from_port      = 1024
  to_port        = 65535
}
resource "aws_network_acl_rule" "db_outbound_ephemeral" {
  network_acl_id = aws_network_acl.db.id
  rule_number    = 200
  egress         = true
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = var.vpc_cidr
  from_port      = 1024
  to_port        = 65535
}
resource "aws_network_acl_rule" "db_outbound_web" {
  for_each       = { http = 80, https = 443 }
  network_acl_id = aws_network_acl.db.id
  rule_number    = each.key == "http" ? 100 : 110
  egress         = true
  protocol       = "tcp"
  rule_action    = "allow"
  cidr_block     = "0.0.0.0/0"
  from_port      = each.value
  to_port        = each.value
}

resource "aws_network_acl_rule" "deny_public_postgres" {
  network_acl_id = aws_network_acl.db.id
  rule_number    = 150
  egress         = false
  protocol       = "tcp"
  rule_action    = "deny"
  cidr_block     = "0.0.0.0/0"
  from_port      = 5432
  to_port        = 5432
}

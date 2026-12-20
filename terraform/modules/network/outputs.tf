output "vpc_id" {
  value = aws_vpc.main.id
}
output "subnets" {
  value = {
    for name, subnet in aws_subnet.tier : name => {
      id   = subnet.id
      cidr = subnet.cidr_block
      az   = subnet.availability_zone
    }
  }
}
output "security_groups" {
  value = {
    alb = aws_security_group.alb.id
    app = aws_security_group.app.id
    db  = aws_security_group.db.id
  }
}

output "dns_name" {
  value = aws_lb.main.dns_name
}
output "target_group_arn" {
  value = aws_lb_target_group.app.arn
}
output "alb_suffix" {
  value = aws_lb.main.arn_suffix
}
output "tg_suffix" {
  value = aws_lb_target_group.app.arn_suffix
}

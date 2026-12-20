output "server_id" {
  value = aws_instance.server.id
}
output "asg_name" {
  value = aws_autoscaling_group.agents.name
}

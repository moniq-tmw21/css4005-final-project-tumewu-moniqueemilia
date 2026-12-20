output "parameter_paths" {
  value = merge(
    { for role, param in aws_ssm_parameter.db : role => param.name },
    { app_key = aws_ssm_parameter.app_key.name, k3s_token = aws_ssm_parameter.k3s_token.name }
  )
}

resource "aws_cloudwatch_log_group" "app" {
  name              = "/${var.resource_prefix}/app"
  retention_in_days = 7
}

resource "aws_cloudwatch_log_group" "postgresql" {
  name              = "/${var.resource_prefix}/postgresql"
  retention_in_days = 7
}

resource "aws_cloudwatch_query_definition" "request_trace" {
  name = "${var.resource_prefix}/request-tracing"

  log_group_names = [
    aws_cloudwatch_log_group.app.name
  ]

  query_string = <<-QUERY
    fields @timestamp, request_id, method, path, status, duration_ms
    | filter ispresent(request_id)
    | sort @timestamp desc
    | limit 100
  QUERY
}

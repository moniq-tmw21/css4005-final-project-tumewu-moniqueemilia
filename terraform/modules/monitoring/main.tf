data "aws_region" "current" {}

resource "aws_sns_topic" "alarms" {
  name = "${var.resource_prefix}-alerts"
}
resource "aws_cloudwatch_metric_alarm" "cpu" {
  alarm_name          = "${var.resource_prefix}-cpu"
  alarm_description   = "Agent ASG average CPU above assigned threshold"
  namespace           = "AWS/EC2"
  metric_name         = "CPUUtilization"
  dimensions          = { AutoScalingGroupName = var.asg_name }
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 1
  threshold           = var.cpu_threshold
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alarms.arn]
  ok_actions          = [aws_sns_topic.alarms.arn]
}
resource "aws_cloudwatch_metric_alarm" "errors" {
  alarm_name          = "${var.resource_prefix}-5xx"
  alarm_description   = "Combined ALB and target HTTP 5xx errors per minute"
  evaluation_periods  = 1
  threshold           = var.error_threshold
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alarms.arn]
  ok_actions          = [aws_sns_topic.alarms.arn]
  metric_query {
    id          = "total"
    expression  = "FILL(target5xx, 0) + FILL(alb5xx, 0)"
    label       = "HTTP 5xx per minute"
    return_data = true
  }
  metric_query {
    id = "target5xx"
    metric {
      metric_name = "HTTPCode_Target_5XX_Count"
      namespace   = "AWS/ApplicationELB"
      period      = 60
      stat        = "Sum"
      dimensions  = { LoadBalancer = var.alb_suffix }
    }
  }
  metric_query {
    id = "alb5xx"
    metric {
      metric_name = "HTTPCode_ELB_5XX_Count"
      namespace   = "AWS/ApplicationELB"
      period      = 60
      stat        = "Sum"
      dimensions  = { LoadBalancer = var.alb_suffix }
    }
  }
}
resource "aws_cloudwatch_metric_alarm" "unhealthy" {
  alarm_name          = "${var.resource_prefix}-unhealthy"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "UnHealthyHostCount"
  dimensions          = { LoadBalancer = var.alb_suffix, TargetGroup = var.tg_suffix }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alarms.arn]
  ok_actions          = [aws_sns_topic.alarms.arn]
}
resource "aws_cloudwatch_metric_alarm" "latency" {
  alarm_name          = "${var.resource_prefix}-latency-p95"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "TargetResponseTime"
  dimensions          = { LoadBalancer = var.alb_suffix }
  extended_statistic  = "p95"
  period              = 60
  evaluation_periods  = 3
  threshold           = 1
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alarms.arn]
  ok_actions          = [aws_sns_topic.alarms.arn]
}
resource "aws_cloudwatch_dashboard" "platform" {
  dashboard_name = "${var.resource_prefix}-dashboard"
  dashboard_body = jsonencode({
    widgets = concat([
      { type = "metric", x = 0, y = 0, width = 12, height = 6,
        properties = { region = data.aws_region.current.name, title = "ALB request rate and 5xx", metrics = [
          ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", var.alb_suffix, { stat = "Sum" }],
          ["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count", "LoadBalancer", var.alb_suffix, { stat = "Sum" }],
          ["AWS/ApplicationELB", "HTTPCode_ELB_5XX_Count", "LoadBalancer", var.alb_suffix, { stat = "Sum" }]
        ], period = 60, view = "timeSeries" }
      },
      { type = "metric", x = 12, y = 0, width = 12, height = 6,
        properties = { region = data.aws_region.current.name, title = "ALB p95 latency", metrics = [
          ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", var.alb_suffix, { stat = "p95" }]
        ], period = 60, view = "timeSeries" }
      },
      { type = "metric", x = 0, y = 6, width = 12, height = 6,
        properties = { region = data.aws_region.current.name, title = "Agent CPU", metrics = [
          ["AWS/EC2", "CPUUtilization", "AutoScalingGroupName", var.asg_name]
        ], period = 300, stat = "Average", view = "timeSeries" }
      },
      { type = "metric", x = 12, y = 6, width = 12, height = 6,
        properties = { region = data.aws_region.current.name, title = "Healthy targets and ASG capacity", metrics = [
          ["AWS/ApplicationELB", "HealthyHostCount", "TargetGroup", var.tg_suffix, "LoadBalancer", var.alb_suffix],
          ["AWS/AutoScaling", "GroupInServiceInstances", "AutoScalingGroupName", var.asg_name]
        ], period = 60, view = "timeSeries" }
      }
    ], local.custom_metric_widgets)
  })
}

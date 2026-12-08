# terraform/monitoring_lambda.tf — CloudWatch CPU Alarm -> SNS -> Python Lambda -> DynamoDB & S3

locals {
  incidents_bucket = "shopops-incidents-858956930459"
}

resource "aws_lambda_function" "incident_remediation" {
  filename         = "${path.module}/../lambda/incident_remediation.zip"
  source_code_hash = filebase64sha256("${path.module}/../lambda/incident_remediation.zip")
  function_name    = "shopops-incident-remediation"
  role             = data.aws_iam_role.lab_role.arn
  handler          = "incident_remediation.lambda_handler"
  runtime          = "python3.12"
  timeout          = 30

  environment {
    variables = {
      INCIDENTS_TABLE  = aws_dynamodb_table.incidents.name
      INCIDENTS_BUCKET = local.incidents_bucket
    }
  }
}

resource "aws_sns_topic" "alerts" {
  name = "shopops-alerts"
}

resource "aws_sns_topic_subscription" "lambda" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "lambda"
  endpoint  = aws_lambda_function.incident_remediation.arn
}

resource "aws_lambda_permission" "sns" {
  statement_id  = "AllowExecutionFromSNS"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.incident_remediation.function_name
  principal     = "sns.amazonaws.com"
  source_arn    = aws_sns_topic.alerts.arn
}

resource "aws_cloudwatch_metric_alarm" "eks_node_cpu" {
  alarm_name          = "shopops-eks-node-high-cpu"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "CPUUtilization"
  namespace           = "AWS/EC2"
  period              = 300
  statistic           = "Average"
  threshold           = 75
  alarm_description   = "Triggers when EKS node CPU exceeds 75%"
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    AutoScalingGroupName = aws_eks_node_group.workers.resources[0].autoscaling_groups[0].name
  }
}

output "incidents_bucket_name" {
  value = local.incidents_bucket
}

output "sns_topic_arn" {
  value = aws_sns_topic.alerts.arn
}

output "lambda_function_name" {
  value = aws_lambda_function.incident_remediation.function_name
}

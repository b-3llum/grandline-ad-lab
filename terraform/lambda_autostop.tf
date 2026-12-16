# ---------------------------------------------------------------------------
# Nightly auto-stop Lambda + EventBridge schedule. Stops all project=grandline-lab
# instances on var.auto_stop_cron. Role is in iam.tf.
# ---------------------------------------------------------------------------

data "archive_file" "autostop" {
  type        = "zip"
  source_file = "${path.module}/lambda/autostop.py"
  output_path = "${path.module}/lambda/autostop.zip"
}

resource "aws_lambda_function" "autostop" {
  function_name    = "${var.project}-autostop"
  role             = aws_iam_role.autostop.arn
  handler          = "autostop.handler"
  runtime          = "python3.12"
  filename         = data.archive_file.autostop.output_path
  source_code_hash = data.archive_file.autostop.output_base64sha256
  timeout          = 60

  environment {
    variables = { PROJECT = var.project }
  }
}

resource "aws_cloudwatch_event_rule" "autostop" {
  name                = "${var.project}-autostop"
  description         = "Nightly stop of lab instances"
  schedule_expression = var.auto_stop_cron
}

resource "aws_cloudwatch_event_target" "autostop" {
  rule      = aws_cloudwatch_event_rule.autostop.name
  target_id = "autostop-lambda"
  arn       = aws_lambda_function.autostop.arn
}

resource "aws_lambda_permission" "autostop_events" {
  statement_id  = "AllowEventBridgeInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.autostop.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.autostop.arn
}

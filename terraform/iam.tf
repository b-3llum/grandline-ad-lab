# ---------------------------------------------------------------------------
# Only the two roles the brief permits: an SSM instance profile (so Run Command
# can drive the AD build over the SSM channel) and the auto-stop Lambda's
# execution role.
# ---------------------------------------------------------------------------

# --- SSM instance profile for every lab instance ---------------------------
data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ssm_instance" {
  name               = "${var.project}-ssm-instance"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

# Core SSM agent permissions (Run Command, session channel, inventory).
resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.ssm_instance.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Let instances read their own passwords from Secrets Manager (and the lab's
# S3 installer bucket). Scoped to this project's secrets + bucket only.
data "aws_iam_policy_document" "instance_extra" {
  statement {
    sid       = "ReadLabSecrets"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = ["arn:aws:secretsmanager:${var.region}:${data.aws_caller_identity.current.account_id}:secret:${var.project}/*"]
  }
  statement {
    sid       = "ReadInstallerBucket"
    actions   = ["s3:GetObject", "s3:ListBucket"]
    resources = [aws_s3_bucket.installers.arn, "${aws_s3_bucket.installers.arn}/*"]
  }
}

resource "aws_iam_role_policy" "instance_extra" {
  name   = "${var.project}-instance-extra"
  role   = aws_iam_role.ssm_instance.id
  policy = data.aws_iam_policy_document.instance_extra.json
}

resource "aws_iam_instance_profile" "ssm_instance" {
  name = "${var.project}-ssm-instance"
  role = aws_iam_role.ssm_instance.name
}

# --- Auto-stop Lambda execution role ---------------------------------------
data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "autostop" {
  name               = "${var.project}-autostop"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

data "aws_iam_policy_document" "autostop" {
  statement {
    sid       = "Logs"
    actions   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["arn:aws:logs:${var.region}:${data.aws_caller_identity.current.account_id}:*"]
  }
  statement {
    sid       = "DescribeInstances"
    actions   = ["ec2:DescribeInstances"]
    resources = ["*"] # Describe does not support resource-level scoping
  }
  statement {
    sid       = "StopProjectInstances"
    actions   = ["ec2:StopInstances"]
    resources = ["arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:instance/*"]
    condition {
      test     = "StringEquals"
      variable = "ec2:ResourceTag/project"
      values   = [var.project]
    }
  }
}

resource "aws_iam_role_policy" "autostop" {
  name   = "${var.project}-autostop"
  role   = aws_iam_role.autostop.id
  policy = data.aws_iam_policy_document.autostop.json
}

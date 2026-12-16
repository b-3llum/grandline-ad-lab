# Private bucket for installer payloads (Jenkins war, SQL config, helper
# scripts the SSM docs pull down). Reached via the free S3 gateway endpoint.
# No public access. Emptied + removed by `terraform destroy` (force_destroy).

resource "aws_s3_bucket" "installers" {
  bucket        = "${var.project}-installers-${data.aws_caller_identity.current.account_id}"
  force_destroy = true
  tags          = { Name = "${var.project}-installers" }
}

resource "aws_s3_bucket_public_access_block" "installers" {
  bucket                  = aws_s3_bucket.installers.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "installers" {
  bucket = aws_s3_bucket.installers.id
  versioning_configuration { status = "Disabled" }
}

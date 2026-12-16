# ---------------------------------------------------------------------------
# SSM-driven AD build.
#
# The real logic lives in ../ssm/*.ps1 (one file per phase) + ../ssm/lib. We
# upload them to the installer bucket and expose ONE generic launcher SSM
# document. To run a phase against a host:
#
#   aws ssm send-command \
#     --document-name grandline-lab-run-phase \
#     --parameters phaseScript=phase1_wg_dc.ps1 \
#     --targets Key=instanceids,Values=<id> --region us-east-1
#
# The launcher persists the phase script to C:\lab\bin so the phase's
# resume-on-boot scheduled task can re-invoke it across the promotion reboots.
# ---------------------------------------------------------------------------

locals {
  phase_scripts = fileset("${path.module}/../ssm", "*.ps1")
}

resource "aws_s3_object" "labcommon" {
  bucket = aws_s3_bucket.installers.id
  key    = "lib/labcommon.ps1"
  source = "${path.module}/../ssm/lib/labcommon.ps1"
  etag   = filemd5("${path.module}/../ssm/lib/labcommon.ps1")
}

resource "aws_s3_object" "phases" {
  for_each = local.phase_scripts
  bucket   = aws_s3_bucket.installers.id
  key      = "phases/${each.value}"
  source   = "${path.module}/../ssm/${each.value}"
  etag     = filemd5("${path.module}/../ssm/${each.value}")
}

resource "aws_ssm_document" "run_phase" {
  name            = "${var.project}-run-phase"
  document_type   = "Command"
  document_format = "YAML"

  content = templatefile("${path.module}/templates/run_phase.yaml.tftpl", {
    installer_bucket = aws_s3_bucket.installers.id
    region           = var.region
  })

  tags = { Name = "${var.project}-run-phase" }
}

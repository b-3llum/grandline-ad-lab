provider "aws" {
  region = var.region

  # Every resource that supports tagging gets these automatically. The
  # auto-stop Lambda and `terraform destroy` both rely on project=grandline-lab.
  default_tags {
    tags = {
      project   = var.project
      managed   = "terraform"
      workspace = "grandline-ad-lab"
    }
  }
}

provider "random" {}
provider "archive" {}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

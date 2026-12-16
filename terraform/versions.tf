terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.60"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.4"
    }
  }

  # Local state only. The brief says: keep no state I can't rebuild from these
  # files. Everything here is reproducible from code + random_password (whose
  # values also land in Secrets Manager), so local state is fine and
  # `terraform destroy` fully removes the lab.
}

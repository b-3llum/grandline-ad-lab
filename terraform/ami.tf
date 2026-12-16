# AMIs resolved from SSM public parameters so they are always the latest
# patched image at apply time (brief section 3).

data "aws_ssm_parameter" "win2022_core" {
  name = "/aws/service/ami-windows-latest/Windows_Server-2022-English-Core-Base"
}

data "aws_ssm_parameter" "win2022_full" {
  name = "/aws/service/ami-windows-latest/Windows_Server-2022-English-Full-Base"
}

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

locals {
  ami_for_edition = {
    core  = data.aws_ssm_parameter.win2022_core.value
    full  = data.aws_ssm_parameter.win2022_full.value
    linux = data.aws_ssm_parameter.al2023.value
  }
}

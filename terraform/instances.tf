# ---------------------------------------------------------------------------
# The fleet. One aws_instance per inventory host, fixed private IP, 30 GB gp3,
# shared lab SG, SSM instance profile, and the minimal bootstrap user_data.
# AD promotion / misconfigs are NOT here; they run as SSM documents (../ssm).
# ---------------------------------------------------------------------------

locals {
  # NetBIOS name = uppercased host label without domain suffix, <=15 chars.
  netbios = {
    for name, _ in var.hosts :
    name => upper(replace(name, "-", ""))
  }
}

resource "aws_instance" "lab" {
  # Gated by var.active_hosts so the fleet can be launched in waves under a
  # tight vCPU quota. Non-instance infra is unaffected.
  for_each = { for k, v in var.hosts : k => v if contains(var.active_hosts, k) }

  ami                    = local.ami_for_edition[each.value.edition]
  instance_type          = each.value.instance_type
  subnet_id              = aws_subnet.public.id
  private_ip             = each.value.private_ip
  vpc_security_group_ids = [aws_security_group.lab.id]
  iam_instance_profile   = aws_iam_instance_profile.ssm_instance.name

  # Public IPv4 for OUTBOUND only (SSM + installers). Inbound stays closed by
  # the SG. Auto-assigned => released on stop => $0 while the lab is off.
  associate_public_ip_address = true

  user_data = base64encode(templatefile("${path.module}/templates/bootstrap.ps1.tftpl", {
    hostname = each.key
    netbios  = local.netbios[each.key]
  }))

  metadata_options {
    http_tokens   = "required" # IMDSv2 only
    http_endpoint = "enabled"
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_gb
    delete_on_termination = true
    encrypted             = true
    tags                  = { Name = "${var.project}-${each.key}-root" }
  }

  tags = {
    Name = each.key
    host = each.key
    role = each.value.role
  }

  # A promoted DC must not be rebuilt just because AWS published a newer base
  # AMI or we tweaked the bootstrap template after first boot.
  # associate_public_ip_address refreshes to false while an instance is stopped
  # (the auto-assigned IP is released), and it forces replacement - which would
  # destroy a built DC on any apply done while the lab is stopped. Ignore it.
  lifecycle {
    ignore_changes = [ami, user_data, associate_public_ip_address]
  }
}

locals {
  # Instance id per host, or a placeholder when that host has not been launched
  # yet (staged build under the vCPU quota). Keeps outputs from erroring when
  # var.active_hosts is a subset.
  iid = { for k in keys(var.hosts) : k => try(aws_instance.lab[k].id, "<not-launched-yet>") }
}

output "region" {
  value = var.region
}

output "rdp" {
  description = "How to reach the cp-student box. Public IP is auto-assigned and changes on stop/start."
  value = {
    cp-student_public_ip  = try(aws_instance.lab["cp-student"].public_ip, "<not-launched-yet>")
    cp-student_private_ip = try(aws_instance.lab["cp-student"].private_ip, var.hosts["cp-student"].private_ip)
    allowed_from          = var.my_home_ip
    hint                  = "mstsc to cp-student_public_ip:3389 as .\\Administrator (password in secret grandline-lab/cp-student-local)"
  }
}

output "instances" {
  description = "Instance id + private IP + role per launched host."
  value = {
    for name, inst in aws_instance.lab :
    name => {
      id         = inst.id
      private_ip = inst.private_ip
      public_ip  = inst.public_ip
      type       = inst.instance_type
      role       = var.hosts[name].role
    }
  }
}

output "secret_arns" {
  description = "Secrets Manager entries. Read a value with: aws secretsmanager get-secret-value --secret-id <name> --query SecretString --output text"
  value = merge(
    { for k, s in aws_secretsmanager_secret.strong : "grandline-lab/${k}" => s.arn },
    { for k, s in aws_secretsmanager_secret.weak : "grandline-lab/${k}" => s.arn },
  )
}

output "ssm_run_phase_document" {
  value = aws_ssm_document.run_phase.name
}

output "phase_commands" {
  description = "Copy/paste order to drive the AD build after apply. Run each, watch the box, then the next."
  value = {
    phase1_wg_dc      = "aws ssm send-command --document-name ${aws_ssm_document.run_phase.name} --parameters phaseScript=phase1_wg_dc.ps1 --targets Key=instanceids,Values=${local.iid["wg-dc"]} --region ${var.region}"
    phase2_flip_dns   = "terraform apply -var=\"use_dc_dns=true\"   # then run phase2 on each host"
    phase2_cp_dc      = "aws ssm send-command --document-name ${aws_ssm_document.run_phase.name} --parameters phaseScript=phase2_dns_forwarders.ps1 --targets Key=instanceids,Values=${local.iid["wg-dc"]} --region ${var.region}"
    phase3_cp_dc      = "aws ssm send-command --document-name ${aws_ssm_document.run_phase.name} --parameters phaseScript=phase3_cp_dc.ps1 --targets Key=instanceids,Values=${local.iid["cp-dc"]} --region ${var.region}"
    phase4_wano_dc    = "aws ssm send-command --document-name ${aws_ssm_document.run_phase.name} --parameters phaseScript=phase4_wano_dc.ps1 --targets Key=instanceids,Values=${local.iid["wano-dc"]} --region ${var.region}"
    phase5_members    = "aws ssm send-command --document-name ${aws_ssm_document.run_phase.name} --parameters phaseScript=phase5_join_members.ps1 --targets Key=instanceids,Values=${local.iid["cp-ci"]},${local.iid["cp-adminsrv"]},${local.iid["cp-mgmt"]} --region ${var.region}"
    phase6_dc         = "aws ssm send-command --document-name ${aws_ssm_document.run_phase.name} --parameters phaseScript=phase6_misconfigs.ps1 --targets Key=instanceids,Values=${local.iid["cp-dc"]} --region ${var.region}"
    phase6_hosts      = "aws ssm send-command --document-name ${aws_ssm_document.run_phase.name} --parameters phaseScript=phase6_misconfigs.ps1 --targets Key=instanceids,Values=${local.iid["cp-ci"]},${local.iid["cp-adminsrv"]},${local.iid["cp-mgmt"]} --region ${var.region}"
    phase7_cp-student = "aws ssm send-command --document-name ${aws_ssm_document.run_phase.name} --parameters phaseScript=phase7_cp-student.ps1 --targets Key=instanceids,Values=${local.iid["cp-student"]} --region ${var.region}"
  }
}

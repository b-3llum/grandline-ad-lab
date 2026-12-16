# ---------------------------------------------------------------------------
# One security group for the whole lab.
#   * Inbound RDP 3389 from var.my_home_ip/32 ONLY, and only to hosts in this
#     SG (cp-student is the only box you RDP to from outside; the SG is shared but
#     only cp-student is internet-reachable in practice because the others, though
#     they hold a public IP for outbound, still sit behind this same deny-by-
#     default SG and you simply never target them from your home IP).
#   * Inbound ALL from the SG to itself  -> lab-internal traffic (AD, SMB,
#     Kerberos, LDAP, SQL, Jenkins, WinRM) flows freely between lab hosts.
#   * Egress all -> outbound for SSM + installers.
#   * NEVER 0.0.0.0/0 on RDP.
# ---------------------------------------------------------------------------

resource "aws_security_group" "lab" {
  name        = "${var.project}-sg"
  description = "Lab: RDP from your IP only; all internal; egress all"
  vpc_id      = aws_vpc.lab.id
  tags        = { Name = "${var.project}-sg" }
}

# RDP from your home IP only.
resource "aws_vpc_security_group_ingress_rule" "rdp_home" {
  security_group_id = aws_security_group.lab.id
  description       = "RDP 3389 from home IP only"
  cidr_ipv4         = var.my_home_ip
  from_port         = 3389
  to_port           = 3389
  ip_protocol       = "tcp"
  tags              = { Name = "rdp-home" }
}

# Everything inside the lab can talk to everything inside the lab.
resource "aws_vpc_security_group_ingress_rule" "self_all" {
  security_group_id            = aws_security_group.lab.id
  description                  = "All traffic from the lab SG to itself"
  referenced_security_group_id = aws_security_group.lab.id
  ip_protocol                  = "-1"
  tags                         = { Name = "lab-internal" }
}

# Outbound: unrestricted (SSM agent control channel, Windows Update, Jenkins
# and SQL Server installer downloads).
resource "aws_vpc_security_group_egress_rule" "all_out" {
  security_group_id = aws_security_group.lab.id
  description       = "All outbound"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
  tags              = { Name = "egress-all" }
}

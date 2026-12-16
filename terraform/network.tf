# ===========================================================================
# NETWORKING  (read DESIGN NOTE before editing)
# ===========================================================================
#
# DESIGN NOTE — why there is no NAT instance
# -------------------------------------------
# The brief asks for a single public subnet AND a t3.micro NAT instance giving
# the private boxes outbound. With inventory.csv's fixed IPs this is provably
# impossible:
#
#   * A NAT-instance topology needs TWO subnets: an IGW-routed one for the NAT
#     box, and a NAT-routed one for the private hosts. Route tables bind to a
#     subnet, not to a host, so one subnet cannot send the NAT box to the IGW
#     while sending every other host through the NAT box.
#   * Splitting into two subnets needs the public and private hosts to fall in
#     two non-overlapping CIDRs. They do not: public 172.16.0.5 / 172.16.3.100
#     interleave with private 172.16.1.10 / 172.16.2.x / 172.16.3.11. No
#     contiguous split exists (see the ipaddress proof in the build log).
#
# The brief's own fallback covers exactly this: "fall back to giving each
# server a public IP with all inbound still blocked — never the interface
# endpoints." That is what we do:
#
#   * ONE subnet (honors the brief), associated with ONE route table -> IGW.
#   * Every box gets an auto-assigned public IPv4 for OUTBOUND (SSM agent,
#     Jenkins/SQL installer downloads).
#   * INBOUND stays fully closed by the security group: the internet can reach
#     nothing except RDP:3389 on `cp-student` from your home IP. See security.tf.
#   * Auto-assigned public IPv4 is RELEASED when an instance stops, so the
#     nightly auto-stop Lambda means $0 of IP charges while the lab is off —
#     the credit-drain the brief was trying to avoid with endpoints does not
#     happen here.
#   * The `nat` host from inventory.csv is intentionally NOT created; it has no
#     role in this topology. Noted in the final report.
#
# A free S3 gateway endpoint is kept for installer delivery and to keep S3
# traffic off the public path.
# ===========================================================================

resource "aws_vpc" "lab" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${var.project}-vpc" }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.lab.id
  tags   = { Name = "${var.project}-igw" }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.lab.id
  cidr_block              = var.subnet_cidr
  availability_zone       = "${var.region}a"
  map_public_ip_on_launch = true # outbound only; inbound is closed by the SG
  tags                    = { Name = "${var.project}-public" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.lab.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }
  tags = { Name = "${var.project}-rt" }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# Free S3 gateway endpoint for installer delivery (no hourly charge).
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.lab.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.public.id]
  tags              = { Name = "${var.project}-s3-gw" }
}

# ---------------------------------------------------------------------------
# DHCP option set. Phase 2 switch via var.use_dc_dns.
#   false -> AmazonProvidedDNS (initial boot, before DCs are promoted)
#   true  -> resolvers = the DC private IPs, so domain members resolve the
#            worldgov.local / wano.local zones.
# Order matters: wg-dc (root) first, then cp-dc (child), then wano-dc.
# ---------------------------------------------------------------------------
locals {
  dc_dns_ips = [
    var.hosts["wg-dc"].private_ip,
    var.hosts["cp-dc"].private_ip,
    var.hosts["wano-dc"].private_ip,
  ]
}

resource "aws_vpc_dhcp_options" "dc_dns" {
  count               = var.use_dc_dns ? 1 : 0
  domain_name         = "worldgov.local"
  domain_name_servers = local.dc_dns_ips
  tags                = { Name = "${var.project}-dhcp-dcdns" }
}

resource "aws_vpc_dhcp_options_association" "dc_dns" {
  count           = var.use_dc_dns ? 1 : 0
  vpc_id          = aws_vpc.lab.id
  dhcp_options_id = aws_vpc_dhcp_options.dc_dns[0].id
}

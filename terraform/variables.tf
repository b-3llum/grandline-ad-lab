variable "region" {
  description = "AWS region to deploy into. Tested on us-east-1; override for another region."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Project tag applied to every resource. Used by the auto-stop Lambda to find instances."
  type        = string
  default     = "grandline-lab"
}

variable "my_home_ip" {
  description = <<-EOT
    REQUIRED. Your own public IP in CIDR form (e.g. "203.0.113.10/32"). RDP
    (3389) to the cp-student box is allowed from this address ONLY; there is no
    default, so you must set it (in terraform.tfvars or -var) - that is on
    purpose, so nobody ever deploys this deliberately vulnerable lab open to the
    internet. Find yours with: curl -s https://checkip.amazonaws.com
    When your IP changes, re-apply with the new value. NEVER set it to 0.0.0.0/0.
  EOT
  type        = string

  validation {
    condition     = can(cidrhost(var.my_home_ip, 0)) && !startswith(var.my_home_ip, "0.0.0.0")
    error_message = "my_home_ip must be a valid CIDR and must not be 0.0.0.0/0."
  }
}

variable "vpc_cidr" {
  description = "Lab VPC CIDR. Chosen to keep the lab's 172.16.x.x IPs valid."
  type        = string
  default     = "172.16.0.0/16"
}

variable "subnet_cidr" {
  description = "Single public subnet. /20 covers 172.16.0.x - 172.16.15.x."
  type        = string
  default     = "172.16.0.0/20"
}

variable "use_dc_dns" {
  description = <<-EOT
    Phase 2 switch. false = instances use AmazonProvidedDNS (initial boot /
    pre-promotion). true = VPC DHCP option set points resolvers at the DC
    private IPs so domain-joined hosts resolve worldgov.local. Flip to true
    and re-apply once wg-dc (and later the child/euro DCs) are promoted.
  EOT
  type        = bool
  default     = false
}

variable "auto_stop_cron" {
  description = "EventBridge cron (UTC) for the nightly auto-stop Lambda. Default 06:00 UTC = 01:00 America/Chicago."
  type        = string
  default     = "cron(0 6 * * ? *)"
}

variable "root_volume_gb" {
  description = "Root gp3 volume size per instance (GB)."
  type        = number
  default     = 30
}

# ---------------------------------------------------------------------------
# Host model. Private IPs, sizing and image edition come straight from
# inventory.csv. Keeping it as one map means instances.tf stays a single
# for_each and the whole fleet is described in one readable place.
# ---------------------------------------------------------------------------
variable "active_hosts" {
  description = <<-EOT
    Which hosts to actually launch. Defaults to all. Used to stage the build
    under a tight vCPU quota: launch only the DCs first (phases 1-4), then
    re-apply with the default (all 7) once the quota increase lands.
    Must be a subset of keys(var.hosts). Non-instance infra (network, secrets,
    S3, SSM doc, Lambda, budget) always builds regardless of this value.
  EOT
  type        = set(string)
  default     = ["wg-dc", "cp-dc", "cp-ci", "cp-adminsrv", "cp-mgmt", "wano-dc", "cp-student"]
}

variable "hosts" {
  description = "Per-host definition derived from inventory.csv."
  type = map(object({
    private_ip    = string
    instance_type = string
    edition       = string # "core" | "full" | "linux"
    public_ip     = bool
    role          = string
  }))

  # NOTE: inventory.csv's `nat` host is intentionally absent. See the DESIGN
  # NOTE in network.tf — a NAT instance is unbuildable in one subnet with these
  # fixed IPs, so we use the brief's public-IP-with-blocked-inbound fallback and
  # the NAT box has no role. All 7 boxes below get a public IP for outbound only.
  default = {
    wg-dc = {
      private_ip    = "172.16.1.10"
      instance_type = "t3.small"
      edition       = "core"
      public_ip     = false
      role          = "worldgov.local forest root DC + DNS"
    }
    cp-dc = {
      private_ip    = "172.16.2.10"
      instance_type = "t3.small"
      edition       = "core"
      public_ip     = false
      role          = "cipherpol.worldgov.local child DC + DNS + AD CS"
    }
    cp-ci = {
      private_ip    = "172.16.3.11"
      instance_type = "t3.small"
      edition       = "core"
      public_ip     = false
      role          = "Jenkins LTS on :8080"
    }
    cp-adminsrv = {
      private_ip    = "172.16.2.11"
      instance_type = "t3.small"
      edition       = "core"
      public_ip     = false
      role          = "AppLocker GPO + unconstrained delegation"
    }
    cp-mgmt = {
      private_ip    = "172.16.2.12"
      instance_type = "t3.small"
      edition       = "full"
      public_ip     = false
      role          = "DA session + Kerberoastable SQL svc + SQL 2019 + DB link"
    }
    wano-dc = {
      private_ip    = "172.16.4.10"
      instance_type = "c7i-flex.large"
      edition       = "core"
      public_ip     = false
      role          = "wano.local forest root DC + DNS + SQL 2019 (wano-sql)"
    }
    cp-student = {
      private_ip    = "172.16.3.100"
      instance_type = "t3.small"
      edition       = "full"
      public_ip     = true
      role          = "Attacker foothold box (hardened, strong password)"
    }
  }
}

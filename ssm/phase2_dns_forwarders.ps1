# ===========================================================================
# PHASE 2  -  VPC DHCP now points at the DC DNS IPs (set in Terraform via
# -var="use_dc_dns=true" + apply). This script:
#   * on a worldgov DC: adds a conditional forwarder wano.local -> euro DC
#     (harmless until wano-dc exists in phase 4; the reciprocal is added in
#     phase 4 on wano-dc).
#   * on any box: renews DHCP and verifies it can resolve worldgov.local.
# Gate: non-DC hosts resolve worldgov.local.
# No reboot here.
# ===========================================================================
$Phase = 'phase2'
. 'C:\lab\bin\labcommon.ps1'

$EuroDcIp  = '172.16.4.10'
$RootDcIp  = '172.16.1.10'

try {
    $isDC = (Get-CimInstance Win32_ComputerSystem).DomainRole -ge 4

    if ($isDC) {
        Import-Module DnsServer
        if (-not (Get-DnsServerZone -Name 'wano.local' -ErrorAction SilentlyContinue)) {
            Add-DnsServerConditionalForwarderZone -Name 'wano.local' -MasterServers $EuroDcIp -ErrorAction SilentlyContinue
            Log "added conditional forwarder wano.local -> $EuroDcIp"
        } else {
            Log "conditional forwarder wano.local already present"
        }
    }

    # Pick up DNS servers handed out by the new DHCP option set.
    ipconfig /renew | Out-Null
    Clear-DnsClientCache
    Log "DHCP renewed; DNS servers: $((Get-DnsClientServerAddress -AddressFamily IPv4).ServerAddresses -join ',')"

    $r = Resolve-DnsName 'worldgov.local' -Type A -ErrorAction SilentlyContinue
    if ($r) {
        Log "PHASE 2 PASS on $env:COMPUTERNAME: worldgov.local resolves -> $($r.IPAddress -join ',')"
        Mark-Done 'validated'
    } else {
        Log "PHASE 2 PENDING on $env:COMPUTERNAME: worldgov.local did not resolve. Confirm use_dc_dns=true was applied and re-run."
    }
}
catch {
    Log "PHASE 2 ERROR: $($_.Exception.Message)"
    throw
}

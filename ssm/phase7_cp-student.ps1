# ===========================================================================
# PHASE 7  (cp-student)  -  join the attacker foothold box to cipherpol and set a
# STRONG local password (Convention: the attacker box is hardened; only
# the target services hold weak creds). Enable RDP. Gate: you can RDP in from
# your home IP. Resume-across-reboot via RunLabPhase.
# ===========================================================================
$Phase = 'phase7'
. 'C:\lab\bin\labcommon.ps1'

$DomainFqdn = 'cipherpol.worldgov.local'
$ChildDcIp  = '172.16.2.10'
$SelfPath   = 'C:\lab\bin\phase7_cp-student.ps1'

try {
    # Strong local Administrator password (works even before/without domain).
    if (-not (Stage-Done 'localpw')) {
        net user Administrator (Get-LabSecretPassword 'cp-student-local') | Out-Null
        Log "strong local Administrator password set from cp-student-local"
        Mark-Done 'localpw'
    }

    # Enable RDP + firewall (inbound 3389 is still limited to your IP by the SG).
    if (-not (Stage-Done 'rdp')) {
        Set-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections -Value 0
        Enable-NetFirewallRule -DisplayGroup 'Remote Desktop' -ErrorAction SilentlyContinue
        Log "RDP enabled"
        Mark-Done 'rdp'
    }

    $cs = Get-CimInstance Win32_ComputerSystem
    if ($cs.PartOfDomain -and $cs.Domain -eq $DomainFqdn) {
        $ok = Test-ComputerSecureChannel -ErrorAction SilentlyContinue
        Log "domain joined; secure channel = $ok"
        Clear-ResumeOnBoot
        Mark-Done 'validated'
        Log "PHASE 7 PASS: cp-student joined to $DomainFqdn, RDP enabled. Final check: RDP in from your home IP."
        return
    }

    if (-not (Stage-Done 'preconfig')) {
        $nic = Get-NetAdapter | Where-Object Status -eq 'Up' | Select-Object -First 1
        Set-DnsClientServerAddress -InterfaceIndex $nic.ifIndex -ServerAddresses $ChildDcIp
        Clear-DnsClientCache
        Mark-Done 'preconfig'
    }

    $cred = New-Object System.Management.Automation.PSCredential(
        'Administrator@cipherpol.worldgov.local', (To-SecureString (Get-LabSecretPassword 'da-cipherpol')))
    Log "joining cp-student to $DomainFqdn (reboots)"
    Set-ResumeOnBoot -ScriptPath $SelfPath
    Add-Computer -DomainName $DomainFqdn -Credential $cred -Force -Restart
}
catch {
    Log "PHASE 7 ERROR: $($_.Exception.Message)"
    throw
}

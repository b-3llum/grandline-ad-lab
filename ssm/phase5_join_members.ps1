# ===========================================================================
# PHASE 5  -  join a member server (cp-ci, cp-adminsrv, cp-mgmt) to
# cipherpol.worldgov.local. Run once per member host. Gate:
# Test-ComputerSecureChannel returns True. Resume-across-reboot via RunLabPhase.
# ===========================================================================
$Phase = 'phase5'
. 'C:\lab\bin\labcommon.ps1'

$DomainFqdn = 'cipherpol.worldgov.local'
$ChildDcIp  = '172.16.2.10'
$SelfPath   = 'C:\lab\bin\phase5_join_members.ps1'

try {
    $cs = Get-CimInstance Win32_ComputerSystem
    if ($cs.PartOfDomain -and $cs.Domain -eq $DomainFqdn) {
        Log "$env:COMPUTERNAME already in $DomainFqdn; validating"
        $ok = Test-ComputerSecureChannel -ErrorAction SilentlyContinue
        Log "Test-ComputerSecureChannel = $ok"
        if ($ok) {
            Clear-ResumeOnBoot
            Mark-Done 'validated'
            Log "PHASE 5 PASS on $env:COMPUTERNAME: secure channel healthy"
        } else {
            Log "PHASE 5 PENDING on $env:COMPUTERNAME: secure channel not healthy; re-run"
        }
        return
    }

    if (-not (Stage-Done 'preconfig')) {
        $nic = Get-NetAdapter | Where-Object Status -eq 'Up' | Select-Object -First 1
        Set-DnsClientServerAddress -InterfaceIndex $nic.ifIndex -ServerAddresses $ChildDcIp
        Clear-DnsClientCache
        Log "DNS pinned to child DC $ChildDcIp"
        Mark-Done 'preconfig'
    }

    $cred = New-Object System.Management.Automation.PSCredential(
        'Administrator@cipherpol.worldgov.local', (To-SecureString (Get-LabSecretPassword 'da-cipherpol')))

    Log "joining $env:COMPUTERNAME to $DomainFqdn (reboots)"
    Set-ResumeOnBoot -ScriptPath $SelfPath
    Add-Computer -DomainName $DomainFqdn -Credential $cred -Force -Restart
}
catch {
    Log "PHASE 5 ERROR: $($_.Exception.Message)"
    throw
}

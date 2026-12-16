# ===========================================================================
# PHASE 1  (wg-dc)  -  promote the worldgov.local FOREST ROOT + DNS
# Gate: dcdiag clean; the box resolves its own FQDN.
# Resume-across-reboot: Install-ADDSForest reboots; the RunLabPhase task
# re-invokes this file afterwards and the state machine continues.
# ===========================================================================
$Phase = 'phase1'
. 'C:\lab\bin\labcommon.ps1'

$Domain   = 'worldgov.local'
$SelfPath = 'C:\lab\bin\phase1_wg_dc.ps1'

try {
    $role = (Get-CimInstance Win32_ComputerSystem).DomainRole  # 4/5 = DC

    if ($role -lt 4) {
        # ---- not yet a DC: set the Administrator password that will become
        #      the worldgov Domain/Enterprise Admin password, then promote.
        if (-not (Stage-Done 'preconfig')) {
            Ensure-ADDSFeature
            $da = Get-LabSecretPassword 'da-worldgov'
            net user Administrator "$da" | Out-Null
            Log "local Administrator password set from da-worldgov (becomes EA on promotion)"
            Mark-Done 'preconfig'
        }

        Log "promoting forest root $Domain (this reboots the box)"
        Set-ResumeOnBoot -ScriptPath $SelfPath
        $dsrm = To-SecureString (Get-LabSecretPassword 'dsrm-wg-dc')
        Import-Module ADDSDeployment
        Install-ADDSForest `
            -DomainName $Domain `
            -DomainNetbiosName 'WORLDGOV' `
            -ForestMode 'WinThreshold' -DomainMode 'WinThreshold' `
            -InstallDns `
            -SafeModeAdministratorPassword $dsrm `
            -NoRebootOnCompletion:$false -Force
        # Install-ADDSForest reboots; execution ends here.
        return
    }

    # ---- re-entry after promotion reboot: finish + validate -------------
    Log "box is a DC (DomainRole=$role); running post-config"

    # Restore public name resolution so the SSM agent reconnects (runs locally,
    # every re-entry, independent of SSM).
    Ensure-DcDnsForwarder

    if (-not (Stage-Done 'postconfig')) {
        Import-Module ActiveDirectory
        # Make sure the DNS server service is up (InstallDns handles this; be safe).
        if (-not (Get-WindowsFeature DNS).Installed) { Install-WindowsFeature DNS -IncludeManagementTools | Out-Null }
        Mark-Done 'postconfig'
    }

    # ---- validation gate -------------------------------------------------
    $fqdn = "$env:COMPUTERNAME.$Domain"
    $resolve = Resolve-DnsName $fqdn -ErrorAction SilentlyContinue
    Log "resolve $fqdn -> $($resolve.IPAddress -join ',')"

    $dcdiag = Invoke-NativeCapture { dcdiag }
    # The SystemLog and DFSREvent tests routinely flag benign event-log noise on
    # a freshly promoted DC (Windows Update preshutdown warnings, SYSVOL initial
    # sync). Gate on the CORE tests only; a failure outside the allowlist is real.
    $failed = @([regex]::Matches($dcdiag, 'failed test (\w+)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    $realFailures = @($failed | Where-Object { $_ -notin @('SystemLog', 'DFSREvent') })
    Log "dcdiag failed tests: [$($failed -join ', ')]; real (non-noise): [$($realFailures -join ', ')]"

    if ($resolve -and $realFailures.Count -eq 0) {
        Clear-ResumeOnBoot
        Mark-Done 'validated'
        Log "PHASE 1 PASS: forest root up, dcdiag core tests clean, FQDN resolves"
    } else {
        Log "PHASE 1 VALIDATION PENDING: real dcdiag failures [$($realFailures -join ', ')] or FQDN unresolved. Re-run to re-check."
    }
}
catch {
    Log "PHASE 1 ERROR: $($_.Exception.Message)"
    throw
}

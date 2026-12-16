# ===========================================================================
# PHASE 4  (wano-dc)  -  promote SEPARATE forest wano.local + DNS,
# install SQL 2019 (wano-sql), create a BIDIRECTIONAL FOREST TRUST with
# worldgov.local. Gate: trust visible both ways; SQL reachable.
# Resume-across-reboot via RunLabPhase.
# ===========================================================================
$Phase = 'phase4'
. 'C:\lab\bin\labcommon.ps1'

$Domain    = 'wano.local'
$RootDcIp  = '172.16.1.10'   # worldgov root DC
$SelfPath  = 'C:\lab\bin\phase4_wano_dc.ps1'

try {
    $role = (Get-CimInstance Win32_ComputerSystem).DomainRole

    if ($role -lt 4) {
        if (-not (Stage-Done 'preconfig')) {
            Ensure-ADDSFeature
            net user Administrator (Get-LabSecretPassword 'da-wano') | Out-Null
            Log "local admin pw set from da-wano"
            Mark-Done 'preconfig'
        }
        Log "promoting separate forest $Domain (reboots)"
        Set-ResumeOnBoot -ScriptPath $SelfPath
        Import-Module ADDSDeployment
        Install-ADDSForest `
            -DomainName $Domain -DomainNetbiosName 'WANO' `
            -ForestMode 'WinThreshold' -DomainMode 'WinThreshold' `
            -InstallDns `
            -SafeModeAdministratorPassword (To-SecureString (Get-LabSecretPassword 'dsrm-wano-dc')) `
            -NoRebootOnCompletion:$false -Force
        return
    }

    Log "wano DC up (role=$role); SQL + trust + validate"

    # Restore public name resolution so the SSM agent reconnects after the
    # promotion reboot (local, every re-entry). Global forwarder; the
    # conditional worldgov.local forwarder below still takes precedence for it.
    Ensure-DcDnsForwarder

    # --- conditional forwarder back to worldgov so the trust can resolve ---
    if (-not (Stage-Done 'forwarder')) {
        Import-Module DnsServer
        if (-not (Get-DnsServerZone -Name 'worldgov.local' -ErrorAction SilentlyContinue)) {
            Add-DnsServerConditionalForwarderZone -Name 'worldgov.local' -MasterServers $RootDcIp
        }
        Log "conditional forwarder worldgov.local -> $RootDcIp set"
        Mark-Done 'forwarder'
    }

    # --- SQL Server 2019 Express (wano-sql) ----------------------------------
    if (-not (Stage-Done 'sql')) {
        Install-SqlExpress -InstanceName 'SQLEXPRESS' -SaPassword (Get-LabSecretPassword 'mssql-sa')
        Mark-Done 'sql'
    }

    # --- bidirectional forest trust via System.DirectoryServices -----------
    if (-not (Stage-Done 'trust')) {
        # UPN usernames (not NetBIOS): the DS locator resolves the DNS domain
        # reliably in this isolated, WINS-less environment.
        $euCtx = New-Object System.DirectoryServices.ActiveDirectory.DirectoryContext(
            'Forest','wano.local','Administrator@wano.local',(Get-LabSecretPassword 'da-wano'))
        $mcCtx = New-Object System.DirectoryServices.ActiveDirectory.DirectoryContext(
            'Forest','worldgov.local','Administrator@worldgov.local',(Get-LabSecretPassword 'da-worldgov'))
        $euForest = [System.DirectoryServices.ActiveDirectory.Forest]::GetForest($euCtx)
        $mcForest = [System.DirectoryServices.ActiveDirectory.Forest]::GetForest($mcCtx)
        try {
            $euForest.CreateTrustRelationship($mcForest,'Bidirectional')
            Log "bidirectional forest trust wano <-> worldgov created"
        } catch {
            if ($_.Exception.Message -match 'already exists') { Log "forest trust already exists" }
            else { throw }
        }
        Mark-Done 'trust'
    }

    # --- validation --------------------------------------------------------
    $trusts = Invoke-NativeCapture { nltest /domain_trusts /all_trusts }
    Log "nltest /domain_trusts /all_trusts:`n$trusts"
    $sqlUp = (Get-Service 'MSSQL$SQLEXPRESS' -ErrorAction SilentlyContinue).Status -eq 'Running'
    Log "wano-sql service running: $sqlUp"

    if ($trusts -match 'worldgov' -and $sqlUp) {
        Clear-ResumeOnBoot
        Mark-Done 'validated'
        Log "PHASE 4 PASS: wano forest up, trust to worldgov present, wano-sql running"
    } else {
        Log "PHASE 4 PENDING: trust or SQL not confirmed yet; re-run to re-check"
    }
}
catch {
    Log "PHASE 4 ERROR: $($_.Exception.Message)"
    throw
}

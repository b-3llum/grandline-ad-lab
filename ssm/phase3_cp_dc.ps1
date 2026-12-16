# ===========================================================================
# PHASE 3  (cp-dc)  -  promote CHILD domain cipherpol.worldgov.local + DNS,
# then install AD CS (Enterprise Root CA; the ESC3 template is planted later in
# phase 6). Gate: nltest /domain_trusts shows the parent-child relationship.
# Resume-across-reboot via RunLabPhase.
# ===========================================================================
$Phase = 'phase3'
. 'C:\lab\bin\labcommon.ps1'

$Parent   = 'worldgov.local'
$Child    = 'cipherpol'
$RootDcIp = '172.16.1.10'
$SelfPath = 'C:\lab\bin\phase3_cp_dc.ps1'

function Get-EaCred {
    # UPN form (not NetBIOS WORLDGOV\): Install-ADDSDomain verifies the
    # credential's domain is DNS-resolvable, and the NetBIOS name is not one in
    # this isolated, WINS-less environment.
    New-Object System.Management.Automation.PSCredential(
        'Administrator@worldgov.local', (To-SecureString (Get-LabSecretPassword 'da-worldgov')))
}

try {
    $role = (Get-CimInstance Win32_ComputerSystem).DomainRole

    if ($role -lt 4) {
        if (-not (Stage-Done 'preconfig')) {
            Ensure-ADDSFeature
            # point DNS at the forest root so the parent is discoverable
            $nic = Get-NetAdapter | Where-Object Status -eq 'Up' | Select-Object -First 1
            Set-DnsClientServerAddress -InterfaceIndex $nic.ifIndex -ServerAddresses $RootDcIp
            # this password becomes the cipherpol domain Administrator
            net user Administrator (Get-LabSecretPassword 'da-cipherpol') | Out-Null
            Log "DNS pinned to $RootDcIp; local admin pw set from da-cipherpol"
            Mark-Done 'preconfig'
        }

        # Install-ADDSDomain's credential pre-check races DNS warm-up and time
        # sync right after we pin DNS; a cold DC-locator or >5min Kerberos skew
        # yields "supply a DNS resolvable domain name". Gate on readiness first.
        Clear-DnsClientCache
        Invoke-NativeQuiet { w32tm /resync /force }
        $located = $false
        for ($i = 0; $i -lt 20; $i++) {
            if ((Invoke-NativeCapture { nltest /dsgetdc:$Parent }) -match 'completed successfully') { $located = $true; break }
            Start-Sleep -Seconds 15
        }
        if (-not $located) { throw "parent domain $Parent not locatable after wait; cannot promote child" }
        Log "parent $Parent locatable and time synced; promoting child"

        Log "promoting child domain $Child.$Parent (reboots)"
        Set-ResumeOnBoot -ScriptPath $SelfPath
        Import-Module ADDSDeployment
        Install-ADDSDomain `
            -Credential (Get-EaCred) `
            -NewDomainName $Child `
            -ParentDomainName $Parent `
            -DomainType ChildDomain `
            -DomainMode 'WinThreshold' `
            -InstallDns `
            -SafeModeAdministratorPassword (To-SecureString (Get-LabSecretPassword 'dsrm-cp-dc')) `
            -NoRebootOnCompletion:$false -Force
        return
    }

    Log "box is a DC (role=$role); installing AD CS + validating"

    # Restore public name resolution so the SSM agent reconnects after the
    # promotion reboot (local, every re-entry).
    Ensure-DcDnsForwarder

    if (-not (Stage-Done 'adcs')) {
        Install-WindowsFeature ADCS-Cert-Authority -IncludeManagementTools | Out-Null
        try {
            # Pin the software KSP explicitly. The default selection can land on
            # the TPM-backed "Microsoft Platform Crypto Provider", which on an
            # EC2 instance with no ready TPM fails with NTE_DEVICE_NOT_READY ->
            # NTE_BAD_KEYSET, surfaced as ERROR_DS_RANGE_CONSTRAINT.
            Install-AdcsCertificationAuthority -CAType EnterpriseRootCA `
                -CACommonName 'cipherpol-CA' `
                -CryptoProviderName 'RSA#Microsoft Software Key Storage Provider' `
                -KeyLength 2048 -HashAlgorithmName SHA256 `
                -Credential (Get-EaCred) -Force -ErrorAction Stop
            Log "Enterprise Root CA installed"
        } catch {
            if ($_.Exception.Message -match 'already installed') { Log "CA already installed" }
            else { throw }
        }
        Mark-Done 'adcs'
    }

    $trusts = Invoke-NativeCapture { nltest /domain_trusts }
    Log "nltest /domain_trusts:`n$trusts"
    if ($trusts -match 'cipherpol' -and $trusts -match 'worldgov') {
        Clear-ResumeOnBoot
        Mark-Done 'validated'
        Log "PHASE 3 PASS: child domain promoted; parent-child trust visible; AD CS up"
    } else {
        Log "PHASE 3 PENDING: trust not yet visible in nltest; re-run to re-check"
    }
}
catch {
    Log "PHASE 3 ERROR: $($_.Exception.Message)"
    throw
}

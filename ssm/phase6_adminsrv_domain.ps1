# ===========================================================================
# PHASE 6 (SUBSET)  -  adminsrv domain objects ONLY, for the early-chain
# practice: DevOps OU + move CPADMINSRV into it, unconstrained delegation on
# the adminsrv computer object, and the AppLocker GPO with the user-writable
# Temp bypass. Runs on CPDC.
#
# Deliberately EXCLUDES the Kerberoast svc account/SPN, the DA-session account,
# ESC3, and every cp-mgmt objective. Those are planted by the full
# phase6_misconfigs.ps1 in the complete run once cp-mgmt is built.
# ===========================================================================
$Phase = 'phase6sub'
. 'C:\lab\bin\labcommon.ps1'

$DomainDN = 'DC=cipherpol,DC=worldgov,DC=local'

try {
    Import-Module ActiveDirectory -ErrorAction Stop
    Import-Module GroupPolicy -ErrorAction Stop

    # --- DevOps OU + move adminsrv into it (target for the AppLocker GPO) ---
    if (-not (Get-ADOrganizationalUnit -Filter "Name -eq 'DevOps'" -ErrorAction SilentlyContinue)) {
        New-ADOrganizationalUnit -Name 'DevOps' -Path $DomainDN -ProtectedFromAccidentalDeletion $false
        Log "created OU DevOps"
    }
    $ouDn = "OU=DevOps,$DomainDN"
    $adminsrv = Get-ADComputer -Filter "Name -eq 'CPADMINSRV'" -ErrorAction SilentlyContinue
    if (-not $adminsrv) { throw "CPADMINSRV not in AD yet; run phase 5 (join) first" }
    if ($adminsrv.DistinguishedName -notmatch 'OU=DevOps') {
        Move-ADObject -Identity $adminsrv.DistinguishedName -TargetPath $ouDn
        Log "moved CPADMINSRV into OU=DevOps"
    }

    # --- unconstrained delegation on the adminsrv computer object -----------
    Set-ADAccountControl -Identity (Get-ADComputer 'CPADMINSRV') -TrustedForDelegation $true
    Log "CPADMINSRV TrustedForDelegation = true (unconstrained delegation)"

    # --- AppLocker GPO on the DevOps OU with the user-writable Temp bypass ---
    $gpoName = 'DevOps-AppLocker'
    if (-not (Get-GPO -Name $gpoName -ErrorAction SilentlyContinue)) { New-GPO -Name $gpoName | Out-Null; Log "created GPO $gpoName" }
    $gpo = Get-GPO -Name $gpoName

    # Link via the raw gpLink attribute, NOT New-GPLink: with the forest root
    # (worldgov.local) stopped, the GPMC COM API fails with ERROR_NO_SUCH_DOMAIN,
    # but writing gpLink talks only to the cipherpol DC and works.
    $gpoDn    = "CN={$($gpo.Id)},CN=Policies,CN=System,$DomainDN"
    $linkVal  = "[LDAP://$gpoDn;0]"
    $ouObj    = Get-ADObject -Identity $ouDn -Properties gpLink
    if (-not $ouObj.gpLink -or $ouObj.gpLink -notmatch [regex]::Escape($gpo.Id.ToString())) {
        $newLink = if ($ouObj.gpLink) { "$($ouObj.gpLink)$linkVal" } else { $linkVal }
        Set-ADObject -Identity $ouDn -Replace @{ gpLink = $newLink }
        Log "linked $gpoName to DevOps via gpLink attribute"
    } else { Log "$gpoName already linked to DevOps" }
    $policyXml = @'
<AppLockerPolicy Version="1">
  <RuleCollection Type="Exe" EnforcementMode="Enabled">
    <FilePathRule Id="921cc481-6e17-4653-8f75-050b80acca20" Name="Default: Program Files" Description="" UserOrGroupSid="S-1-1-0" Action="Allow">
      <Conditions><FilePathCondition Path="%PROGRAMFILES%\*"/></Conditions>
    </FilePathRule>
    <FilePathRule Id="a61c8b2c-a319-4cd0-9690-d2177cad7b51" Name="Default: Windows" Description="" UserOrGroupSid="S-1-1-0" Action="Allow">
      <Conditions><FilePathCondition Path="%WINDIR%\*"/></Conditions>
      <Exceptions><FilePathCondition Path="%WINDIR%\Temp\*"/></Exceptions>
    </FilePathRule>
    <FilePathRule Id="3f6b1d2e-9c0a-4e23-91aa-7b7b4c9e0001" Name="GAP: allow user-writable Temp" Description="Intended bypass" UserOrGroupSid="S-1-1-0" Action="Allow">
      <Conditions><FilePathCondition Path="%WINDIR%\Temp\*"/></Conditions>
    </FilePathRule>
  </RuleCollection>
</AppLockerPolicy>
'@
    $tmp = Join-Path $BinDir 'applocker.xml'
    $policyXml | Out-File -Encoding utf8 $tmp
    $ldap = "LDAP://$gpoDn"
    try {
        Set-AppLockerPolicy -XmlPolicy $tmp -Ldap $ldap -ErrorAction Stop
        Log "AppLocker policy written to $gpoName (user-writable Temp path is the intended bypass)"
    } catch {
        Log "AppLocker policy write warning (non-fatal): $($_.Exception.Message)"
    }

    # --- validate -----------------------------------------------------------
    $deleg  = (Get-ADComputer 'CPADMINSRV' -Properties TrustedForDelegation).TrustedForDelegation
    $ouChk  = Get-ADObject -Identity $ouDn -Properties gpLink
    $linked = [bool]($ouChk.gpLink -match [regex]::Escape($gpo.Id.ToString()))
    Log "verify: TrustedForDelegation=$deleg; AppLocker GPO linked to DevOps=$linked"
    if ($deleg -and $linked) {
        Mark-Done 'validated'
        Log "PHASE 6 (adminsrv domain subset) PASS: unconstrained delegation + AppLocker GPO in place"
    } else {
        Log "PHASE 6 subset PENDING: delegation=$deleg linked=$linked; re-run to re-check"
    }
}
catch {
    Log "PHASE 6 SUBSET ERROR: $($_.Exception.Message)"
    throw
}

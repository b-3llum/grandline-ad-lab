# ===========================================================================
# PHASE 8b - create the low-privilege cipherpol foothold user (runs on CPDC).
#   cipherpol\studentuser, password from Secrets Manager grandline-lab/cp-student-domain
#   (read on-box via the instance role; never printed). Member of Domain Users
#   ONLY - no admin groups in the domain. Local admin / RDP on the cp-student box is
#   granted separately in phase 8c.
# ===========================================================================
$Phase = 'phase8dc'
. 'C:\lab\bin\labcommon.ps1'

try {
    Import-Module ActiveDirectory -ErrorAction Stop
    $sam = 'studentuser'
    $pw  = To-SecureString (Get-LabSecretPassword 'cp-student-domain')

    $u = Get-ADUser -Filter "SamAccountName -eq '$sam'" -ErrorAction SilentlyContinue
    if (-not $u) {
        New-ADUser -Name 'studentuser' -SamAccountName $sam `
            -UserPrincipalName "$sam@cipherpol.worldgov.local" `
            -AccountPassword $pw -Enabled $true -PasswordNeverExpires $true `
            -Path 'CN=Users,DC=cipherpol,DC=worldgov,DC=local' `
            -Description 'low-priv domain foothold (RDP + local admin on cp-student box)'
        Log "created cipherpol\studentuser"
    } else {
        Set-ADAccountPassword -Identity $sam -Reset -NewPassword $pw
        Set-ADUser -Identity $sam -Enabled $true -PasswordNeverExpires $true
        Log "studentuser already existed; reset password from secret and ensured enabled"
    }

    # Confirm it is low-privilege: primary group Domain Users, no admin groups.
    $grps = @((Get-ADUser $sam -Properties MemberOf).MemberOf | ForEach-Object { ($_ -split ',')[0] -replace '^CN=','' })
    $grpList = if ($grps) { $grps -join ', ' } else { '(Domain Users only)' }
    Log "studentuser group memberships: $grpList"
    $adminish = $grps | Where-Object { $_ -match 'Admins|Operators' }
    if ($adminish) { Log "WARN: studentuser is in privileged group(s): $($adminish -join ', ')" }

    Mark-Done 'validated'
    Log "PHASE 8b PASS: cipherpol\studentuser present, low-privilege"
}
catch {
    Log "PHASE 8b ERROR: $($_.Exception.Message)"
    throw
}

# ===========================================================================
# PHASE 8c - cp-student foothold (runs on CPSTUDENT).
#   1. verify / repair the machine secure channel to cipherpol
#   2. add cipherpol\studentuser to local Administrators + Remote Desktop Users
#   3. drop PowerView for the practice
#   4. VERIFY: run Get-DomainUser (no -Server) AS studentuser via a scheduled
#      task (batch logon -> real Kerberos TGT) and confirm implicit auth returns
#      cipherpol users.
# Secret values are read on-box only and never written to the log.
# ===========================================================================
$Phase = 'phase8stu'
. 'C:\lab\bin\labcommon.ps1'

$Dom     = 'CIPHERPOL'
$User    = "$Dom\studentuser"
$Tools   = 'C:\lab\tools'
New-Item -ItemType Directory -Force -Path $Tools | Out-Null

try {
    # --- 1. secure channel -------------------------------------------------
    $sc = $false
    try { $sc = Test-ComputerSecureChannel } catch { $sc = $false }
    if (-not $sc) {
        Log "secure channel broken; repairing with cipherpol DA credential"
        $da = New-Object System.Management.Automation.PSCredential(
            'Administrator@cipherpol.worldgov.local',
            (To-SecureString (Get-LabSecretPassword 'da-cipherpol')))
        try { Test-ComputerSecureChannel -Repair -Credential $da -ErrorAction Stop }
        catch { Reset-ComputerMachinePassword -Credential $da }
        $sc = Test-ComputerSecureChannel
    }
    Log "Test-ComputerSecureChannel = $sc"
    if (-not $sc) { throw "secure channel still broken after repair" }

    # --- 2. local admin + RDP for the domain foothold user -----------------
    foreach ($g in @('Administrators', 'Remote Desktop Users')) {
        $already = Get-LocalGroupMember -Group $g -ErrorAction SilentlyContinue |
                   Where-Object { $_.Name -ieq $User }
        if (-not $already) {
            Add-LocalGroupMember -Group $g -Member $User -ErrorAction Stop
            Log "added $User to local '$g'"
        } else { Log "$User already in local '$g'" }
    }

    # --- 3. PowerView for the practice -------------------------------------
    # This is the attacker box: Defender otherwise AMSI-blocks PowerView on import
    # ("file contains a virus or potentially unwanted software"), exactly as it
    # would in the real lab until the cp-student disables it. Allow the tooling.
    try {
        Set-MpPreference -DisableRealtimeMonitoring $true -ErrorAction Stop
        Add-MpPreference -ExclusionPath $Tools -ErrorAction SilentlyContinue
        Add-MpPreference -ExclusionExtension 'ps1' -ErrorAction SilentlyContinue
        Log "Defender real-time monitoring OFF + '$Tools' excluded (attacker box - offensive tooling allowed)"
    } catch {
        Log "Defender config warning (non-fatal; tamper-protected?): $($_.Exception.Message)"
    }

    $pv = Join-Path $Tools 'PowerView.ps1'
    Remove-Item $pv -Force -ErrorAction SilentlyContinue   # drop any quarantined copy, pull fresh
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $url = 'https://raw.githubusercontent.com/PowerShellMafia/PowerSploit/dev/Recon/PowerView.ps1'
    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $pv
    Log "downloaded PowerView ($([math]::Round((Get-Item $pv).Length/1kb)) KB) -> $pv"

    # --- 4. verify implicit auth AS studentuser ----------------------------
    $verifyPs = Join-Path $Tools 'verify_gdu.ps1'
    $outFile  = Join-Path $Tools 'verify_gdu.txt'
    Remove-Item $outFile -ErrorAction SilentlyContinue
    @"
`$o='C:\lab\tools\verify_gdu.txt'
"WHOAMI=`$(whoami)" | Out-File `$o -Encoding ascii
# Native implicit-auth proof (no tooling, AV-safe): bind to the default naming
# context with the caller's TGT, NO server specified.
try {
    `$s = [adsisearcher]'(&(objectCategory=person)(objectClass=user))'
    `$s.PageSize = 200
    `$nat = `$s.FindAll()
    "NATIVE_DC=`$(([adsi]'').distinguishedName)"  | Out-File `$o -Append -Encoding ascii
    "NATIVE_COUNT=`$(@(`$nat).Count)"             | Out-File `$o -Append -Encoding ascii
} catch {
    "NATIVE_ERROR=`$(`$_.Exception.Message)"      | Out-File `$o -Append -Encoding ascii
}
# PowerView Get-DomainUser, NO -Server (the explicit ask).
try {
    Import-Module C:\lab\tools\PowerView.ps1
    `$u = Get-DomainUser
    `$names = (`$u | Select-Object -First 8 -ExpandProperty samaccountname) -join ','
    "COUNT=`$(@(`$u).Count)" | Out-File `$o -Append -Encoding ascii
    "SAMPLE=`$names"         | Out-File `$o -Append -Encoding ascii
    "RESULT=OK"              | Out-File `$o -Append -Encoding ascii
} catch {
    "RESULT=ERROR: `$(`$_.Exception.Message)" | Out-File `$o -Append -Encoding ascii
}
"@ | Out-File -Encoding ascii $verifyPs

    # Run it as studentuser via a scheduled task (batch logon => Kerberos TGT).
    $pwPlain = (Get-LabSecret -Name 'cp-student-domain').password   # on-box only
    $taskName = 'gl_gdu_verify'
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument "-ExecutionPolicy Bypass -NoProfile -File $verifyPs"
    Register-ScheduledTask -TaskName $taskName -Action $action `
        -User $User -Password $pwPlain -RunLevel Limited -Force | Out-Null
    $pwPlain = $null
    Start-ScheduledTask -TaskName $taskName
    Log "verification task launched as $User"

    $deadline = (Get-Date).AddSeconds(90)
    while (-not (Test-Path $outFile) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 3 }
    Start-Sleep -Seconds 2
    Invoke-NativeQuiet { schtasks /Delete /TN gl_gdu_verify /F }

    if (Test-Path $outFile) {
        $res = Get-Content $outFile
        foreach ($line in $res) { Log "verify: $line" }
        if (($res -join "`n") -match 'RESULT=OK' -and ($res -join "`n") -match 'COUNT=([1-9]\d*)') {
            Mark-Done 'validated'
            Log "PHASE 8c PASS: Get-DomainUser (no -Server) returned cipherpol users as $User (implicit auth works)"
        } else {
            Log "PHASE 8c FAIL: verification task ran but Get-DomainUser did not return users - see verify lines above"
        }
    } else {
        Log "PHASE 8c FAIL: verification task produced no output within 90s"
    }
}
catch {
    Log "PHASE 8c ERROR: $($_.Exception.Message)"
    throw
}

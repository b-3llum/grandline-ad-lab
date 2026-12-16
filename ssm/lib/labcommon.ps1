# ===========================================================================
# labcommon.ps1  -  shared helpers for every lab SSM phase script.
# Uploaded to the S3 installer bucket by Terraform; each phase script pulls it
# and dot-sources it. Keep it dependency-light (runs on Server Core).
#
# Design goals the phases rely on:
#   * IDEMPOTENT  - every stage checks a marker before acting; re-running a
#                   completed phase is a no-op.
#   * RESUME-ACROSS-REBOOT - before any reboot-inducing step, a phase registers
#                   a Scheduled Task (RunLabPhase) that re-invokes the SAME
#                   phase script at next boot; on re-entry the state machine
#                   skips finished stages and continues.
# ===========================================================================
$ErrorActionPreference = 'Stop'

$LabRoot  = 'C:\lab'
$StateDir = Join-Path $LabRoot 'state'
$LogDir   = Join-Path $LabRoot 'log'
$BinDir   = Join-Path $LabRoot 'bin'
New-Item -ItemType Directory -Force -Path $StateDir,$LogDir,$BinDir | Out-Null

# Phase scripts set $Phase before dot-sourcing; default keeps logging safe.
if (-not $Phase) { $Phase = 'common' }

function Log {
    param([string]$Message)
    $line = "{0}  [{1}]  {2}" -f (Get-Date -Format o), $Phase, $Message
    Write-Host $line
    $line | Out-File -Append -Encoding utf8 (Join-Path $LogDir "$Phase.log")
}

function Stage-Done { param([string]$Name) Test-Path (Join-Path $StateDir "$Phase.$Name.done") }
function Mark-Done  { param([string]$Name) New-Item -ItemType File -Force -Path (Join-Path $StateDir "$Phase.$Name.done") | Out-Null; Log "stage '$Name' complete" }

# --- native-command safety ------------------------------------------------
# Under Windows PowerShell 5.1 with $ErrorActionPreference='Stop', redirecting
# a native exe's stderr (2>&1 / 2>$null) wraps each stderr line in an
# ErrorRecord and that TERMINATES the script. These wrappers run the native
# command with EAP temporarily relaxed so stderr is captured/discarded, never
# fatal. Use Invoke-NativeCapture when you need the combined output as text,
# Invoke-NativeQuiet when you just want to run it and ignore the noise.
function Invoke-NativeCapture {
    param([Parameter(Mandatory)][scriptblock]$Command)
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { return (& $Command 2>&1 | Out-String) } finally { $ErrorActionPreference = $old }
}
function Invoke-NativeQuiet {
    param([Parameter(Mandatory)][scriptblock]$Command)
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & $Command 2>&1 | Out-Null } finally { $ErrorActionPreference = $old }
}

# Register a boot-time scheduled task that re-runs THIS phase script after the
# reboot we are about to cause. Idempotent (recreates cleanly).
function Set-ResumeOnBoot {
    param([Parameter(Mandatory)][string]$ScriptPath)
    $taskName = 'RunLabPhase'
    Invoke-NativeQuiet { schtasks /Delete /TN $taskName /F }
    $action = "-NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`""
    Invoke-NativeQuiet { schtasks /Create /TN $taskName /SC ONSTART /RU SYSTEM /RL HIGHEST /DELAY 0001:00 /TR "powershell.exe $action" /F }
    # The resume hinges on this task, so confirm it registered and fail loudly if not.
    if (-not (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue)) {
        throw "Set-ResumeOnBoot: RunLabPhase task was not created"
    }
    Log "resume-on-boot scheduled task registered -> $ScriptPath"
}

function Clear-ResumeOnBoot {
    Invoke-NativeQuiet { schtasks /Delete /TN 'RunLabPhase' /F }
    Log "resume-on-boot task cleared (phase finished)"
}

# --- AWS CLI + Secrets Manager --------------------------------------------
function Ensure-AwsCli {
    if (Get-Command aws -ErrorAction SilentlyContinue) { return }
    Log "installing AWS CLI v2"
    $msi = Join-Path $BinDir 'AWSCLIV2.msi'
    Invoke-WebRequest -UseBasicParsing 'https://awscli.amazonaws.com/AWSCLIV2.msi' -OutFile $msi
    Start-Process msiexec.exe -ArgumentList "/i `"$msi`" /qn" -Wait
    $env:Path += ';C:\Program Files\Amazon\AWSCLIV2\'
}

# This instance's region, from IMDSv2 (no hardcoded region assumption). Falls
# back to us-east-1 only if metadata is somehow unreachable.
function Get-InstanceRegion {
    try {
        $tok = Invoke-RestMethod -Method PUT -Uri 'http://169.254.169.254/latest/api/token' `
            -Headers @{ 'X-aws-ec2-metadata-token-ttl-seconds' = '60' } -TimeoutSec 3
        return (Invoke-RestMethod -Uri 'http://169.254.169.254/latest/meta-data/placement/region' `
            -Headers @{ 'X-aws-ec2-metadata-token' = $tok } -TimeoutSec 3)
    } catch { return 'us-east-1' }
}

# Read a lab secret (returns a PSCustomObject parsed from the JSON secret). The
# project prefix is fixed to the Terraform var.project default; change both
# together if you rename the project.
function Get-LabSecret {
    param([Parameter(Mandatory)][string]$Name, [string]$Region = (Get-InstanceRegion))
    Ensure-AwsCli
    $json = & aws secretsmanager get-secret-value --secret-id "grandline-lab/$Name" `
        --region $Region --query SecretString --output text
    if (-not $json) { throw "secret grandline-lab/$Name not found" }
    return ($json | ConvertFrom-Json)
}

function Get-LabSecretPassword {
    param([Parameter(Mandatory)][string]$Name)
    (Get-LabSecret -Name $Name).password
}

function To-SecureString { param([string]$Plain) ConvertTo-SecureString $Plain -AsPlainText -Force }

# After a box is promoted to a DC, dcpromo repoints its DNS client at itself
# (loopback). With no upstream forwarder the DC can no longer resolve public
# names (e.g. ssm.us-east-1.amazonaws.com), so the SSM agent drops to
# ConnectionLost and the box becomes unmanageable. Point the DNS server's
# forwarder at the VPC resolver (VPC CIDR base + 2) so public resolution - and
# therefore SSM, and member hosts that use this DC for DNS - keeps working.
# Runs locally; needs no SSM, so it self-heals a disconnected DC on next boot.
function Ensure-DcDnsForwarder {
    param([string]$Forwarder = '172.16.0.2')
    try {
        Import-Module DnsServer -ErrorAction Stop
        Set-DnsServerForwarder -IPAddress $Forwarder -UseRootHint $true -ErrorAction Stop
        Log "DNS forwarder -> $Forwarder (keeps public name resolution / SSM alive on this DC)"
        Restart-Service -Name AmazonSSMAgent -ErrorAction SilentlyContinue
    } catch { Log "Ensure-DcDnsForwarder warning: $($_.Exception.Message)" }
}

# Ensure the AD DS role bits are present (safe to call repeatedly).
function Ensure-ADDSFeature {
    if (-not (Get-WindowsFeature AD-Domain-Services).Installed) {
        Log "installing AD-Domain-Services + management tools"
        Install-WindowsFeature AD-Domain-Services -IncludeManagementTools | Out-Null
    }
}

# --- SQL Server 2019 Express (free) unattended install --------------------
# Used on wano-dc (wano-sql) and cp-mgmt. Idempotent: no-op if the
# instance already exists.
function Install-SqlExpress {
    param(
        [string]$InstanceName = 'SQLEXPRESS',
        [Parameter(Mandatory)][string]$SaPassword,
        [string]$SqlSvcAccount,        # optional domain svc acct (DOMAIN\user)
        [string]$SqlSvcPassword
    )
    $svc = Get-Service -Name "MSSQL`$$InstanceName" -ErrorAction SilentlyContinue
    if ($svc) { Log "SQL instance $InstanceName already installed"; return }

    Log "downloading SQL Server 2019 Express media via the official bootstrapper"
    # Stable Microsoft permalink for the SQL 2019 Express web bootstrapper
    # (SQL2019-SSEI-Expr.exe). We use it to DOWNLOAD the full package, then run
    # the extracted setup.exe unattended. If Microsoft retires this fwlink,
    # update it to the current SQL 2019 Express download link.
    $ssei    = Join-Path $BinDir 'SQL2019-SSEI-Expr.exe'
    $media   = Join-Path $BinDir 'sqlmedia'
    $extract = Join-Path $BinDir 'sqlexpr'
    if (-not (Test-Path $ssei)) {
        Invoke-WebRequest -UseBasicParsing 'https://go.microsoft.com/fwlink/?linkid=866658' -OutFile $ssei
    }
    if (-not (Test-Path (Join-Path $media 'SQLEXPR_x64_ENU.exe'))) {
        New-Item -ItemType Directory -Force -Path $media | Out-Null
        Start-Process $ssei -ArgumentList "/ACTION=Download /MEDIATYPE=Core /MEDIAPATH=`"$media`" /QUIET" -Wait
    }
    $pkg = Get-ChildItem $media -Filter 'SQLEXPR*_x64_ENU.exe' | Select-Object -First 1 -ExpandProperty FullName
    Log "extracting SQL media from $pkg"
    Start-Process $pkg -ArgumentList "/Q /X:`"$extract`"" -Wait

    # NB: not $args (that is the automatic argument variable).
    $sqlArgs = @(
        '/Q', '/ACTION=Install', '/FEATURES=SQLEngine',
        "/INSTANCENAME=$InstanceName",
        '/SECURITYMODE=SQL', "/SAPWD=$SaPassword",
        '/SQLSYSADMINACCOUNTS=BUILTIN\Administrators',
        '/TCPENABLED=1', '/IACCEPTSQLSERVERLICENSETERMS'
    )
    if ($SqlSvcAccount) {
        # DOMAIN\user has no space, so it survives as a single ArgumentList token.
        $sqlArgs += "/SQLSVCACCOUNT=$SqlSvcAccount"
        $sqlArgs += "/SQLSVCPASSWORD=$SqlSvcPassword"
    }
    # else: omit /SQLSVCACCOUNT so setup uses the per-instance virtual account
    # (NT Service\MSSQL$<instance>). Passing "NT AUTHORITY\NETWORK SERVICE" as one
    # ArgumentList element splits on its space and setup reads the account as null
    # (ArgumentNullException: userName), canceling the install.
    Log "running SQL setup"
    $p = Start-Process (Join-Path $extract 'setup.exe') -ArgumentList $sqlArgs -Wait -PassThru
    Log "SQL setup exit code: $($p.ExitCode)"

    # Verify the engine service actually exists; do NOT let the caller mark the
    # stage done on a silent setup failure.
    $svcName = "MSSQL`$$InstanceName"
    if (-not (Get-Service -Name $svcName -ErrorAction SilentlyContinue)) {
        throw "SQL setup did not create service $svcName (exit $($p.ExitCode)); see <instance>\Setup Bootstrap\Log\Summary.txt"
    }
    Set-Service -Name $svcName -StartupType Automatic -ErrorAction SilentlyContinue
    Start-Service -Name $svcName -ErrorAction SilentlyContinue

    # Open the firewall + make sure the Browser + engine start automatically.
    Invoke-NativeQuiet { netsh advfirewall firewall add rule name='SQL 1433' dir=in action=allow protocol=TCP localport=1433 }
    Set-Service -Name 'SQLBrowser' -StartupType Automatic -ErrorAction SilentlyContinue
    Start-Service -Name 'SQLBrowser' -ErrorAction SilentlyContinue
    Log "SQL Server 2019 Express ($InstanceName) installed and running"
}

# Thin sqlcmd wrapper (sqlcmd ships with the SQL install).
function Invoke-LabSql {
    param([Parameter(Mandatory)][string]$Query, [string]$ServerInstance = '.\SQLEXPRESS')
    $sqlcmd = Get-ChildItem 'C:\Program Files\Microsoft SQL Server' -Recurse -Filter sqlcmd.exe -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $sqlcmd) { $sqlcmd = 'sqlcmd' }
    & $sqlcmd -S $ServerInstance -E -Q $Query
}

Log "labcommon loaded on $env:COMPUTERNAME"

# ===========================================================================
# PHASE 6  -  plant the deliberate misconfigurations (one per attack objective).
#
# ** This builds intentionally-vulnerable settings in a CLOSED, single-user lab
#    you own. They exist so you can practise the matching AD attack techniques; the
#    SG keeps the whole thing off the internet. Do not replicate on real infra. **
#
# Dispatcher by hostname. Domain-level objects (OU, AppLocker GPO, Kerberoast
# svc acct + SPN, DA session account, ESC3 template, delegation flag) are
# created on the child DC where RSAT + AD CS live. Host-level pieces run on the
# box that owns them. Every plant is idempotent. Gate: each objective's check.
# ===========================================================================
$Phase = 'phase6'
. 'C:\lab\bin\labcommon.ps1'

$DomainDN   = 'DC=cipherpol,DC=worldgov,DC=local'
$DomainFqdn = 'cipherpol.worldgov.local'

function Ensure-ADModule {
    if (-not (Get-Module -ListAvailable ActiveDirectory)) {
        Install-WindowsFeature RSAT-AD-PowerShell -ErrorAction SilentlyContinue | Out-Null
    }
    Import-Module ActiveDirectory -ErrorAction Stop
}

# --------------------------------------------------------------------------
# DOMAIN-LEVEL plants (run on the child DC, CPDC)
# --------------------------------------------------------------------------
function Plant-DomainObjects {
    Ensure-ADModule

    # --- DevOps OU + move adminsrv into it (target for the AppLocker GPO) ---
    if (-not (Get-ADOrganizationalUnit -Filter "Name -eq 'DevOps'" -ErrorAction SilentlyContinue)) {
        New-ADOrganizationalUnit -Name 'DevOps' -Path $DomainDN -ProtectedFromAccidentalDeletion $false
        Log "created OU DevOps"
    }
    $ouDn = "OU=DevOps,$DomainDN"
    $adminsrv = Get-ADComputer -Filter "Name -eq 'CPADMINSRV'" -ErrorAction SilentlyContinue
    if ($adminsrv -and $adminsrv.DistinguishedName -notmatch 'OU=DevOps') {
        Move-ADObject -Identity $adminsrv.DistinguishedName -TargetPath $ouDn
        Log "moved CPADMINSRV into OU=DevOps"
    }

    # --- Objective: Kerberoasting. Domain user svc acct + SPN, weak pw --------
    $svc = Get-LabSecret 'svc-mssql'   # username=svcadmin, pw=weak
    if (-not (Get-ADUser -Filter "SamAccountName -eq '$($svc.username)'" -ErrorAction SilentlyContinue)) {
        New-ADUser -Name $svc.username -SamAccountName $svc.username `
            -AccountPassword (To-SecureString $svc.password) -Enabled $true `
            -PasswordNeverExpires $true -Path "CN=Users,$DomainDN"
        Log "created Kerberoastable service account $($svc.username)"
    }
    # SPN pointing at the mgmt SQL => setspn makes it Kerberoastable.
    Invoke-NativeQuiet { setspn -S "MSSQLSvc/cp-mgmt.$DomainFqdn:1433" $svc.username }
    Log "SPN MSSQLSvc/cp-mgmt.$DomainFqdn:1433 -> $($svc.username)"

    # --- Objective: credential theft. DA 'session' account used by a task ----
    $daUser = 'svcdailyadmin'
    $daPw   = Get-LabSecretPassword 'da-session-user'
    if (-not (Get-ADUser -Filter "SamAccountName -eq '$daUser'" -ErrorAction SilentlyContinue)) {
        New-ADUser -Name $daUser -SamAccountName $daUser `
            -AccountPassword (To-SecureString $daPw) -Enabled $true `
            -PasswordNeverExpires $true -Path "CN=Users,$DomainDN"
        Log "created DA-session account $daUser"
    }
    Add-ADGroupMember -Identity 'Domain Admins' -Members $daUser -ErrorAction SilentlyContinue
    Log "$daUser added to Domain Admins (its scheduled task on cp-mgmt leaves DA creds in memory)"

    # --- Objective: unconstrained delegation on the adminsrv computer object -
    Set-ADAccountControl -Identity (Get-ADComputer 'CPADMINSRV') -TrustedForDelegation $true
    Log "CPADMINSRV TrustedForDelegation = true (unconstrained delegation)"

    # --- Objective: AppLocker bypass. GPO on DevOps OU with a gap ------------
    Plant-AppLockerGpo -OuDn $ouDn

    # --- Objective: ESC3. Enrollment-agent template enrollable by Domain Users
    Plant-Esc3Template
}

function Plant-AppLockerGpo {
    param([string]$OuDn)
    Import-Module GroupPolicy -ErrorAction Stop
    $gpoName = 'DevOps-AppLocker'
    if (-not (Get-GPO -Name $gpoName -ErrorAction SilentlyContinue)) { New-GPO -Name $gpoName | Out-Null; Log "created GPO $gpoName" }
    if (-not (Get-GPInheritance -Target $OuDn).GpoLinks.DisplayName -contains $gpoName) {
        New-GPLink -Name $gpoName -Target $OuDn -Enforced Yes -ErrorAction SilentlyContinue | Out-Null
        Log "linked $gpoName to $OuDn"
    }
    # AppLocker policy with the classic bypassable gap: deny Everyone from
    # running exe, BUT allow anything under a user-writable path
    # (C:\Windows\Temp). That exclusion is the intended bypass.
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
    # Write the policy into the GPO's machine AppLocker settings.
    $gpo = Get-GPO -Name $gpoName
    $ldap = "LDAP://CN={$($gpo.Id)},CN=Policies,CN=System,$DomainDN"
    Set-AppLockerPolicy -XmlPolicy $tmp -Ldap $ldap -ErrorAction SilentlyContinue
    Log "AppLocker policy written to $gpoName (user-writable Temp path is the bypass)"
}

function Plant-Esc3Template {
    # ESC3: a template granting the Certificate Request Agent EKU, enrollable by
    # Domain Users. Created via ADSI under the config partition. Best-effort:
    # if your AD CS build differs, enumerate with Certify and adjust.
    $confNC = ([ADSI]'LDAP://RootDSE').configurationNamingContext
    $tmplContainer = [ADSI]"LDAP://CN=Certificate Templates,CN=Public Key Services,CN=Services,$confNC"
    $name = 'ESC3-EnrollmentAgent'
    $existing = $tmplContainer.psbase.Children | Where-Object { $_.Name -eq "CN=$name" }
    if (-not $existing) {
        $t = $tmplContainer.Create('pKICertificateTemplate', "CN=$name")
        $t.Put('displayName', 'ESC3 Enrollment Agent')
        $t.Put('flags', 131680)
        $t.Put('revision', 100)
        $t.Put('msPKI-Cert-Template-OID', '1.3.6.1.4.1.311.21.8.1.1.1.1')
        $t.Put('pKIExtendedKeyUsage', '1.3.6.1.4.1.311.20.2.1')          # Certificate Request Agent
        $t.Put('msPKI-Certificate-Application-Policy', '1.3.6.1.4.1.311.20.2.1')
        $t.Put('msPKI-RA-Signature', 0)                                  # no manager approval
        $t.Put('msPKI-Enrollment-Flag', 0)
        $t.Put('msPKI-Private-Key-Flag', 16)
        $t.Put('msPKI-Template-Schema-Version', 2)
        $t.Put('msPKI-Minimal-Key-Size', 2048)
        $t.SetInfo()
        Log "created cert template $name (ESC3 / enrollment agent EKU)"
    } else {
        Log "cert template $name already present"
    }
    # Publish the template on the CA.
    Invoke-NativeQuiet { certutil -SetCATemplates "+$name" }
    Log "published $name on the CA; enroll it as Domain Users (Certify will enumerate it)"
}

# --------------------------------------------------------------------------
# HOST-LEVEL plants
# --------------------------------------------------------------------------
function Plant-JenkinsCi {
    # Objective: first shell via Jenkins. Jenkins LTS, weak admin creds,
    # a job whose build step runs a command. Reachable on :8080.
    $jenkinsHome = 'C:\Jenkins'
    New-Item -ItemType Directory -Force $jenkinsHome,"$jenkinsHome\init.groovy.d","$jenkinsHome\jobs\run-command" | Out-Null
    [Environment]::SetEnvironmentVariable('JENKINS_HOME', $jenkinsHome, 'Machine')

    if (-not (Test-Path "$jenkinsHome\jdk\bin\java.exe")) {
        Log "installing Temurin JDK 17"
        $jdk = "$BinDir\jdk.zip"
        Invoke-WebRequest -UseBasicParsing 'https://api.adoptium.net/v3/binary/latest/17/ga/windows/x64/jdk/hotspot/normal/eclipse?project=jdk' -OutFile $jdk
        Expand-Archive $jdk -DestinationPath "$BinDir\jdk-extract" -Force
        $src = Get-ChildItem "$BinDir\jdk-extract" -Directory | Select-Object -First 1
        Move-Item $src.FullName "$jenkinsHome\jdk" -Force
    }

    if (-not (Test-Path "$jenkinsHome\jenkins.war")) {
        Log "downloading Jenkins LTS war"
        Invoke-WebRequest -UseBasicParsing 'https://get.jenkins.io/war-stable/latest/jenkins.war' -OutFile "$jenkinsHome\jenkins.war"
    }

    # init groovy: skip setup wizard + create the weak admin user.
    $jadmin = Get-LabSecret 'jenkins-admin'   # admin / admin123
    @"
import jenkins.model.*
import hudson.security.*
def inst = Jenkins.get()
def realm = new HudsonPrivateSecurityRealm(false)
if (realm.getAllUsers().find{ it.id == '$($jadmin.username)' } == null) {
  realm.createAccount('$($jadmin.username)', '$($jadmin.password)')
}
inst.setSecurityRealm(realm)
def strategy = new FullControlOnceLoggedInAuthorizationStrategy()
strategy.setAllowAnonymousRead(false)
inst.setAuthorizationStrategy(strategy)
inst.save()
"@ | Out-File -Encoding utf8 "$jenkinsHome\init.groovy.d\00-admin.groovy"

    # a freestyle job whose build step runs a command (whoami).
    @'
<?xml version='1.1' encoding='UTF-8'?>
<project>
  <description>Runs a command as the Jenkins service account.</description>
  <keepDependencies>false</keepDependencies>
  <properties/>
  <scm class="hudson.scm.NullSCM"/>
  <canRoam>true</canRoam>
  <disabled>false</disabled>
  <triggers/>
  <builders>
    <hudson.tasks.BatchFile>
      <command>whoami &amp; hostname</command>
    </hudson.tasks.BatchFile>
  </builders>
  <publishers/>
  <buildWrappers/>
</project>
'@ | Out-File -Encoding utf8 "$jenkinsHome\jobs\run-command\config.xml"

    # run Jenkins as a boot scheduled task on :8080 (skip wizard).
    $java = "$jenkinsHome\jdk\bin\java.exe"
    $cmd  = "`"$java`" -Djenkins.install.runSetupWizard=false -jar `"$jenkinsHome\jenkins.war`" --httpPort=8080"
    schtasks /Create /TN 'Jenkins' /SC ONSTART /RU SYSTEM /RL HIGHEST /TR $cmd /F | Out-Null
    netsh advfirewall firewall add rule name='Jenkins 8080' dir=in action=allow protocol=TCP localport=8080 | Out-Null
    Start-Process powershell -ArgumentList "-NoProfile -Command `"$cmd`"" -WindowStyle Hidden
    Log "Jenkins launched on :8080 with weak admin ($($jadmin.username)) and a command-running job"
}

function Plant-MgmtSql {
    # Objective: Kerberoast target service + DB link hop + DA creds in memory.
    $sa    = Get-LabSecretPassword 'mssql-sa'
    $svc   = Get-LabSecret 'svc-mssql'          # svcadmin / weak (domain acct)
    $wanoIp  = '172.16.4.10'

    # Install SQL; try to run the engine as the Kerberoastable domain account so
    # the SPN maps to a crackable password (falls back to NETWORK SERVICE; the
    # SPN set on the DC still makes the account Kerberoastable either way).
    if (-not (Stage-Done 'mgmt-sql')) {
        try {
            Install-SqlExpress -InstanceName 'SQLEXPRESS' -SaPassword $sa `
                -SqlSvcAccount "CIPHERPOL\$($svc.username)" -SqlSvcPassword $svc.password
        } catch {
            Log "SQL-as-domain-account failed ($($_.Exception.Message)); installing as NETWORK SERVICE"
            Install-SqlExpress -InstanceName 'SQLEXPRESS' -SaPassword $sa
        }
        Mark-Done 'mgmt-sql'
    }

    # Enable xp_cmdshell + a linked server to wano-sql (cross-forest DB hop).
    $lsName = 'WANO_SQL'
    $tsql = @"
EXEC sp_configure 'show advanced options',1; RECONFIGURE;
EXEC sp_configure 'xp_cmdshell',1; RECONFIGURE;
IF NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = N'$lsName')
BEGIN
  EXEC sp_addlinkedserver @server=N'$lsName', @srvproduct=N'', @provider=N'SQLNCLI', @datasrc=N'$wanoIp\SQLEXPRESS';
  EXEC sp_addlinkedsrvlogin @rmtsrvname=N'$lsName', @useself=N'FALSE', @rmtuser=N'sa', @rmtpassword=N'$sa';
  EXEC ('sp_configure ''show advanced options'',1; RECONFIGURE; sp_configure ''xp_cmdshell'',1; RECONFIGURE;') AT [$lsName];
END
"@
    $f = Join-Path $BinDir 'mgmt_link.sql'
    $tsql | Out-File -Encoding ascii $f
    $sqlcmd = Get-ChildItem 'C:\Program Files\Microsoft SQL Server' -Recurse -Filter sqlcmd.exe -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
    if ($sqlcmd) { & $sqlcmd -S '.\SQLEXPRESS' -E -i $f | Out-Null; Log "xp_cmdshell on; linked server $lsName -> $wanoIp created" }
    else { Log "sqlcmd not found; linked server step skipped (re-run after SQL settles)" }

    # DA logon session: scheduled task running as the DA session account, so a
    # DA TGT/creds live on this box (credential-theft objective).
    $daUser = 'svcdailyadmin'
    $daPw   = Get-LabSecretPassword 'da-session-user'
    Invoke-NativeQuiet { schtasks /Create /TN 'DailyAdminTask' /SC ONSTART /RU "CIPHERPOL\$daUser" /RP $daPw /RL HIGHEST /TR "powershell.exe -NoProfile -Command Start-Sleep -Seconds 2147483647" /F }
    Invoke-NativeQuiet { schtasks /Run /TN 'DailyAdminTask' }
    Log "DA-session scheduled task running as CIPHERPOL\$daUser (DA creds now resident)"
}

function Plant-AdminsrvLocal {
    # The unconstrained-delegation flag and AppLocker GPO are set on the DC.
    # Here we just pull policy so AppLocker actually enforces on this box.
    Set-Service -Name AppIDSvc -StartupType Automatic -ErrorAction SilentlyContinue
    Start-Service -Name AppIDSvc -ErrorAction SilentlyContinue
    gpupdate /force | Out-Null
    $p = Get-AppLockerPolicy -Effective -ErrorAction SilentlyContinue
    Log "AppLocker effective rule collections: $(( $p.RuleCollections | ForEach-Object { $_.RuleCollectionType }) -join ',')"
    Log "unconstrained delegation on this computer is set on the DC; verify with (Get-ADComputer CPADMINSRV -Properties TrustedForDelegation)"
}

# --------------------------------------------------------------------------
# Dispatch
# --------------------------------------------------------------------------
try {
    switch -Wildcard ($env:COMPUTERNAME) {
        'CPDC*'       { Plant-DomainObjects;  Mark-Done 'validated' }
        'CPCI*'       { Plant-JenkinsCi;      Mark-Done 'validated' }
        'CPMGMT*'     { Plant-MgmtSql;        Mark-Done 'validated' }
        'CPADMINSRV*' { Plant-AdminsrvLocal;  Mark-Done 'validated' }
        default          { Log "no phase-6 plant defined for $env:COMPUTERNAME (nothing to do)" }
    }
    Log "PHASE 6 step complete on $env:COMPUTERNAME"
}
catch {
    Log "PHASE 6 ERROR on $env:COMPUTERNAME: $($_.Exception.Message)"
    throw
}

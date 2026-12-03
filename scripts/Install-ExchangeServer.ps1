<#
.SYNOPSIS
    Installs and configures Exchange Server SE on the lab VM.

.DESCRIPTION
    Phase 'Orchestrate' (default, Azure Managed Run Command as LocalSystem):
      - waits until the domain join including its restart is finished
      - stores secrets protected with DPAPI and starts phase 'Install' as a scheduled task
        under the domain admin with highest privileges (full admin token for Exchange setup)
      - waits for the result, cleans up task and secrets, restarts the server with a delay

    Phase 'Install' (scheduled task as <NETBIOS>\<AdminUser>):
      - OU structure and lab users from LabUsers.psd1, UPN suffix of the public domain,
        password expiry off for lab accounts, AD Recycle Bin on
      - check of the DC build (Windows Server 2025 needs at least 26100.7171 for PrepareSchema)
      - Exchange setup: PrepareSchema, PrepareAD, Mailbox role (DB and logs on F:)
      - post-configuration: accepted domain, address policy, mailboxes, certificate (IIS/SMTP),
        internal/external URLs, Autodiscover SCP
      - sample recipients from LabUsers.psd1: distribution groups, shared mailboxes (FullAccess/SendAs),
        room mailboxes, external contacts; managers of the lab users
      - GPO 'LAB - Outlook klassisch' (the new Outlook cannot do Exchange on-premises)
      - moves the optional Windows 11 client into the client OU
      - registers the one-time update task on the Exchange server and the daily
        maintenance task (Invoke-LabMaintenance.ps1); the DCs start their update run only at the end
        of the deployment (module lab-finalize, Start-LabUpdate.ps1)
      - all AD calls go to the first DC, so that newly created objects are readable at once
      - stores Lab-Info.txt and shortcuts (OWA, ECP, logs) on the public desktop

    The script is idempotent and deliberately contains only ASCII characters (Windows PowerShell 5.1).
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', 'AdminPasswordB64', Justification = 'Run Command passes parameters only as strings; the value is Base64 and comes from protectedParameters.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', 'LabUserPasswordB64', Justification = 'Run Command passes parameters only as strings; the value is Base64 and comes from protectedParameters.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'The passwords come as protectedParameters or protected with DPAPI and are used only locally.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingUsernameAndPasswordParams', '', Justification = 'Run Command cannot pass a PSCredential.')]
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $DomainName,

    [Parameter(Mandatory)]
    [string] $NetbiosName,

    [Parameter(Mandatory)]
    [string] $AdminUser,

    [Parameter(Mandatory)]
    [string] $PublicDomainName,

    [Parameter(Mandatory)]
    [string] $CompanyOu,

    [Parameter(Mandatory)]
    [string] $DcComputerName,

    [string] $OrganizationName = 'ExchOrg',

    # Optional second DC: waiting time for its initial replication and Lab-Info.txt.
    [string] $SecondDcComputerName = '',

    # Optional Windows 11 client, moved into the client OU from LabUsers.psd1.
    [string] $ClientComputerName = '',

    # Optional file server, only for Lab-Info.txt.
    [string] $FileServerComputerName = '',

    # Language of the lab data: mailbox language, GPO name and Lab-Info.txt.
    [ValidateSet('de', 'en')]
    [string] $LabLanguage = 'de',

    # Phase 'Orchestrate' only. LabUsers.psd1 comes from the userData of the VM (see Get-LabUsersText).
    [string] $AdminPasswordB64,
    [string] $LabUserPasswordB64,
    [string] $UpdateScriptB64,
    [string] $MaintenanceScriptB64,

    [ValidateSet('Orchestrate', 'Install')]
    [string] $Phase = 'Orchestrate',

    [int] $TimeoutMinutes = 140
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$LabRoot = 'C:\ExchangeLab'
$LogDir = Join-Path $LabRoot 'Logs'
$ScriptDir = Join-Path $LabRoot 'Scripts'
$SecretDir = Join-Path $LabRoot 'Secrets'
$SecretFile = Join-Path $SecretDir 'install.dat'
$ResultFile = Join-Path $LabRoot 'exchange-install.result'
$StartedMarker = Join-Path $LabRoot 'exchange-install.started'
$DoneMarker = Join-Path $LabRoot 'exchange-install.done'
$LabUsersFile = Join-Path $ScriptDir 'LabUsers.psd1'
$UpdateScriptFile = Join-Path $ScriptDir 'Update-LabServer.ps1'
$MaintenanceScriptFile = Join-Path $ScriptDir 'Invoke-LabMaintenance.ps1'
$MediaDir = Join-Path $LabRoot 'Media\ExchangeSE'
$CertDir = 'C:\Certificates'
$InstallTaskName = 'ExchangeLab-InstallExchange'
$UpdateTaskName = 'ExchangeLab-InitialUpdates'
$MaintenanceTaskName = 'ExchangeLab-Maintenance'
$PfxPassword = 'poshacme'
$SelfText = $MyInvocation.MyCommand.ScriptBlock.ToString()

# Language-dependent settings of the mailboxes and the GPO. Time zone in both languages as on the VMs.
$LanguageSetting = @{
    de = @{
        Culture = 'de-DE'; DateFormat = 'dd.MM.yyyy'; TimeFormat = 'HH:mm'; OutlookPolicy = 'LAB - Outlook klassisch'
        OutlookPolicyComment = 'Exchange-Lab: neues Outlook ausblenden, klassisches Outlook fuer Exchange on Premises behalten.'
    }
    en = @{
        Culture = 'en-GB'; DateFormat = 'dd/MM/yyyy'; TimeFormat = 'HH:mm'; OutlookPolicy = 'LAB - Classic Outlook'
        OutlookPolicyComment = 'Exchange lab: hide the new Outlook, keep classic Outlook for Exchange on-premises.'
    }
}[$LabLanguage]
$MailboxTimeZone = 'W. Europe Standard Time'

New-Item -Path $LogDir, $ScriptDir -ItemType Directory -Force | Out-Null
$LogFile = Join-Path $LogDir "Install-ExchangeServer-$Phase.log"

function Write-LabLog {
    param([Parameter(Mandatory)][string] $Message)
    $line = '{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}' -f (Get-Date), $Phase, $Message
    Add-Content -Path $LogFile -Value $line
    Write-Information -MessageData $line -InformationAction Continue
}

function ConvertFrom-Base64String {
    param([Parameter(Mandatory)][string] $Value)
    [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Value))
}

function Invoke-NativeCommand {
    # External program with output and exit code. Windows PowerShell 5.1 with "2>&1" under ErrorActionPreference
    # Stop throws the first stderr line as an error before the exit code can be checked (test deployment 2026-11-26).
    param(
        [Parameter(Mandatory)][string] $FilePath,
        [string[]] $ArgumentList = @(),
        [int[]] $SuccessExitCodes = @(0),
        [switch] $NoThrow
    )
    $null = Get-Command -Name $FilePath -CommandType Application -ErrorAction Stop  # otherwise an old exit code would remain
    $previousPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { $raw = @(& $FilePath @ArgumentList 2>&1) }
    finally { $ErrorActionPreference = $previousPreference }
    $exitCode = $LASTEXITCODE
    $output = @($raw | ForEach-Object { "$_" })
    # stdout only (e.g. summaries): the order relative to stderr is not guaranteed with 2>&1.
    $stdOut = @($raw | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] } | ForEach-Object { "$_" })
    if ($SuccessExitCodes -notcontains $exitCode -and -not $NoThrow) {
        throw ('{0} exited with exit code {1}: {2}' -f (Split-Path -Path $FilePath -Leaf), $exitCode, (($output | Select-Object -Last 5) -join ' '))
    }
    [pscustomobject]@{ ExitCode = $exitCode; Output = $output; StdOut = $stdOut }
}

function Invoke-WithRetry {
    param(
        [Parameter(Mandatory)][scriptblock] $ScriptBlock,
        [Parameter(Mandatory)][string] $Activity,
        [int] $Attempts = 3,
        [int] $DelaySeconds = 30
    )
    for ($i = 1; $i -le $Attempts; $i++) {
        try {
            return & $ScriptBlock
        }
        catch {
            Write-LabLog "$Activity - attempt $i/$Attempts failed: $($_.Exception.Message)"
            if ($i -eq $Attempts) { throw }
            Start-Sleep -Seconds $DelaySeconds
        }
    }
}

function Write-Utf8File {
    param([Parameter(Mandatory)][string] $Path, [Parameter(Mandatory)][string] $Content)
    # With BOM, so that Windows PowerShell 5.1 reads umlauts correctly.
    [IO.File]::WriteAllText($Path, $Content, (New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $true))
}

function Protect-Directory {
    param([Parameter(Mandatory)][string] $Path)
    New-Item -Path $Path -ItemType Directory -Force | Out-Null
    Invoke-NativeCommand -FilePath 'icacls.exe' -ArgumentList @($Path, '/inheritance:r', '/grant:r', '*S-1-5-32-544:(OI)(CI)F', '*S-1-5-18:(OI)(CI)F') | Out-Null
}

function Register-LabUpdateTask {
    param(
        [Parameter(Mandatory)][string] $ScriptContent,
        [Parameter(Mandatory)][string] $TaskName
    )
    $scriptFolder = 'C:\ExchangeLab\Scripts'
    New-Item -Path $scriptFolder -ItemType Directory -Force | Out-Null
    $scriptPath = Join-Path $scriptFolder 'Update-LabServer.ps1'
    Set-Content -Path $scriptPath -Value $ScriptContent -Encoding ASCII

    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$scriptPath`" -TaskName $TaskName"
    $trigger = New-ScheduledTaskTrigger -AtStartup
    $trigger.Delay = 'PT5M'
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 4) -StartWhenAvailable
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
}

#region Phase Orchestrate

function Get-PendingRebootReason {
    $reasons = @()
    if (Test-Path -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') {
        $reasons += 'Component Based Servicing'
    }
    if (Test-Path -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') {
        $reasons += 'Windows Update'
    }
    if (Test-Path -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Netlogon\JoinDomain') {
        $reasons += 'domain join'
    }
    return $reasons
}

function Wait-DomainJoinComplete {
    $deadline = (Get-Date).AddMinutes(30)
    while ($true) {
        $computerSystem = Get-CimInstance -ClassName Win32_ComputerSystem
        $joinPending = Test-Path -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Netlogon\JoinDomain'
        $secureChannel = $false
        if ($computerSystem.PartOfDomain -and -not $joinPending) {
            try { $secureChannel = Test-ComputerSecureChannel } catch { $secureChannel = $false }
        }
        if ($secureChannel) {
            Write-LabLog "Domain join to $($computerSystem.Domain) finished, secure channel ok."
            return
        }
        if ((Get-Date) -gt $deadline) {
            throw 'Domain join not finished after 30 minutes.'
        }
        Write-LabLog "Waiting for the domain join (part of domain: $($computerSystem.PartOfDomain), restart pending: $joinPending)."
        Start-Sleep -Seconds 20
    }
}

function Save-InstallSecret {
    Add-Type -AssemblyName System.Security
    Protect-Directory -Path $SecretDir
    $payload = @{
        AdminPassword   = ConvertFrom-Base64String $AdminPasswordB64
        LabUserPassword = ConvertFrom-Base64String $LabUserPasswordB64
    } | ConvertTo-Json -Compress
    $protected = [Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($payload), $null, [Security.Cryptography.DataProtectionScope]::LocalMachine)
    [IO.File]::WriteAllBytes($SecretFile, $protected)
}

function Save-OwnScript {
    param([Parameter(Mandatory)][string] $Destination)
    if ($PSCommandPath -and (Test-Path -Path $PSCommandPath)) {
        Copy-Item -Path $PSCommandPath -Destination $Destination -Force
    }
    else {
        Set-Content -Path $Destination -Value $SelfText -Encoding ASCII
    }
}

function Get-LabUsersText {
    # LabUsers.psd1 as Base64 in the userData of the VM (IMDS). As a Run Command parameter the command line
    # with the other Base64 parameters would be too long (Windows limit 32,767 characters, PowerShell then does not start).
    $b64 = Invoke-WithRetry -Activity 'userData lesen (IMDS)' -Attempts 5 -DelaySeconds 15 -ScriptBlock {
        $request = [Net.WebRequest]::Create('http://169.254.169.254/metadata/instance/compute/userData?api-version=2021-01-01&format=text')
        $request.Headers.Add('Metadata', 'true')
        $request.Proxy = $null
        $request.Timeout = 15000
        $response = $request.GetResponse()
        try {
            $reader = New-Object -TypeName System.IO.StreamReader -ArgumentList $response.GetResponseStream()
            $reader.ReadToEnd().Trim()
        }
        finally { $response.Dispose() }
    }
    if (-not $b64) { throw 'userData of the VM is empty, LabUsers.psd1 missing.' }
    ConvertFrom-Base64String $b64
}

function Register-InstallTask {
    # Registers and starts the installation task and checks that phase 'Install' really starts (start marker).
    # Shortly after the domain join the sign-in as domain admin can fail (DC locator, replication); then the task
    # does not start at all and is registered and started again after a minute.
    param(
        [Parameter(Mandatory)][object] $Action,
        [Parameter(Mandatory)][object] $Settings
    )
    $attempts = 10
    $adminPassword = ConvertFrom-Base64String $AdminPasswordB64
    for ($attempt = 1; ; $attempt++) {
        Remove-Item -Path $StartedMarker -Force -ErrorAction SilentlyContinue
        try {
            Register-ScheduledTask -TaskName $InstallTaskName -Action $Action -Settings $Settings -User "$NetbiosName\$AdminUser" -Password $adminPassword -RunLevel Highest -Force | Out-Null
            Start-ScheduledTask -TaskName $InstallTaskName
            $deadline = (Get-Date).AddMinutes(5)
            while (-not (Test-Path -Path $StartedMarker) -and (Get-Date) -lt $deadline) {
                Start-Sleep -Seconds 5
                $task = Get-ScheduledTask -TaskName $InstallTaskName
                if ($task.State -ne 'Running' -and -not (Test-Path -Path $StartedMarker)) {
                    # Task already ended without the phase having started (e.g. sign-in error).
                    Start-Sleep -Seconds 5
                    break
                }
            }
            if ((Test-Path -Path $StartedMarker) -or (Get-ScheduledTask -TaskName $InstallTaskName).State -eq 'Running') {
                Write-LabLog "Installation phase started as $NetbiosName\$AdminUser (task $InstallTaskName)."
                return
            }
            $info = Get-ScheduledTaskInfo -TaskName $InstallTaskName
            $reason = 'Task-Code 0x{0:X8}, Status {1}' -f $info.LastTaskResult, (Get-ScheduledTask -TaskName $InstallTaskName).State
        }
        catch {
            $reason = $_.Exception.Message
        }
        Stop-ScheduledTask -TaskName $InstallTaskName -ErrorAction SilentlyContinue
        if ($attempt -ge $attempts) {
            throw "Installation task does not start ($reason)."
        }
        Write-LabLog "Installation task did not start ($reason), next attempt in 60 seconds ($attempt/$attempts)."
        Start-Sleep -Seconds 60
    }
}

function Invoke-InstallTask {
    $scriptCopy = Join-Path $ScriptDir 'Install-ExchangeServer.ps1'
    Save-OwnScript -Destination $scriptCopy
    Write-Utf8File -Path $LabUsersFile -Content (Get-LabUsersText)
    Write-Utf8File -Path $UpdateScriptFile -Content (ConvertFrom-Base64String $UpdateScriptB64)
    Write-Utf8File -Path $MaintenanceScriptFile -Content (ConvertFrom-Base64String $MaintenanceScriptB64)
    Save-InstallSecret
    Remove-Item -Path $ResultFile -Force -ErrorAction SilentlyContinue

    $arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -Phase Install -DomainName {1} -NetbiosName {2} -AdminUser {3} -PublicDomainName {4} -CompanyOu {5} -DcComputerName {6} -OrganizationName {7} -LabLanguage {8}' -f $scriptCopy, $DomainName, $NetbiosName, $AdminUser, $PublicDomainName, $CompanyOu, $DcComputerName, $OrganizationName, $LabLanguage
    if ($SecondDcComputerName) {
        $arguments += " -SecondDcComputerName $SecondDcComputerName"
    }
    if ($ClientComputerName) {
        $arguments += " -ClientComputerName $ClientComputerName"
    }
    if ($FileServerComputerName) {
        $arguments += " -FileServerComputerName $FileServerComputerName"
    }
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arguments
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 3)
    Register-InstallTask -Action $action -Settings $settings

    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    while ((Get-ScheduledTask -TaskName $InstallTaskName).State -eq 'Running') {
        if ((Get-Date) -gt $deadline) {
            Stop-ScheduledTask -TaskName $InstallTaskName
            throw "Installation phase aborted after $TimeoutMinutes minutes."
        }
        Start-Sleep -Seconds 30
    }

    $taskInfo = Get-ScheduledTaskInfo -TaskName $InstallTaskName
    Unregister-ScheduledTask -TaskName $InstallTaskName -Confirm:$false
    Remove-Item -Path $SecretFile -Force -ErrorAction SilentlyContinue

    $result = if (Test-Path -Path $ResultFile) { (Get-Content -Path $ResultFile -Raw).Trim() } else { 'missing' }
    if ($result -ne '0') {
        $installLog = Join-Path $LogDir 'Install-ExchangeServer-Install.log'
        $tail = Get-Content -Path $installLog -Tail 40 -ErrorAction SilentlyContinue
        throw "Installation phase failed (result $result, task code $($taskInfo.LastTaskResult)).`n$($tail -join "`n")"
    }
}

function Invoke-OrchestratePhase {
    if (Test-Path -Path $DoneMarker) {
        Write-LabLog 'Exchange is already installed and configured, nothing to do.'
        return
    }
    foreach ($name in 'AdminPasswordB64', 'LabUserPasswordB64', 'UpdateScriptB64', 'MaintenanceScriptB64') {
        if (-not (Get-Variable -Name $name -ValueOnly)) {
            throw "Parameter $name missing."
        }
    }

    Wait-DomainJoinComplete
    # The sign-in of the installation task asks the nearest DC; DC02 must know the admin account.
    Import-Module -Name ActiveDirectory
    Wait-SecondDomainController
    $pending = Get-PendingRebootReason
    if ($pending) {
        Write-LabLog "Note: restart pending ($($pending -join ', ')). Exchange setup checks this itself."
    }

    Invoke-InstallTask

    Set-Content -Path $DoneMarker -Value (Get-Date -Format o) -Encoding ASCII
    Write-LabLog 'Exchange installed and configured. Restart in 120 seconds, then the update run.'
    & shutdown.exe /r /t 120 /c 'ExchangeLab: restart after the Exchange installation' /d p:4:2 | Out-Null
}

#endregion

#region Phase Install

function Get-InstallSecret {
    Add-Type -AssemblyName System.Security
    $bytes = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($SecretFile), $null, [Security.Cryptography.DataProtectionScope]::LocalMachine)
    [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
}

function Initialize-LabDirectory {
    param([Parameter(Mandatory)][securestring] $LabUserPassword)

    Import-Module ActiveDirectory
    $forest = Get-ADForest
    if ($forest.UPNSuffixes -notcontains $PublicDomainName) {
        Set-ADForest -Identity $forest -UPNSuffixes @{ Add = $PublicDomainName }
        Write-LabLog "UPN suffix $PublicDomainName added."
    }

    $domainDn = (Get-ADDomain).DistinguishedName
    $companyDn = "OU=$CompanyOu,$domainDn"
    if (-not [adsi]::Exists("LDAP://$DcComputerName.$DomainName/$companyDn")) {
        New-ADOrganizationalUnit -Name $CompanyOu -Path $domainDn
        Write-LabLog "OU $companyDn created."
    }

    $data = Import-PowerShellDataFile -Path $LabUsersFile
    foreach ($relativeOu in $data.OrganizationalUnits) {
        $ouDn = "$relativeOu,$companyDn"
        if ([adsi]::Exists("LDAP://$DcComputerName.$DomainName/$ouDn")) { continue }
        $parts = $relativeOu -split ',', 2
        $name = $parts[0] -replace '^OU=', ''
        $parentDn = if ($parts.Count -gt 1) { "$($parts[1]),$companyDn" } else { $companyDn }
        New-ADOrganizationalUnit -Name $name -Path $parentDn
        Write-LabLog "OU $ouDn created."
    }

    foreach ($user in $data.Users) {
        # OU, address and fax come from the site of the user (Sites in LabUsers.psd1).
        $site = $data.Sites[$user.Site]
        $displayName = "$($user.GivenName) $($user.Surname)"
        $attributes = @{
            GivenName         = $user.GivenName
            Surname           = $user.Surname
            DisplayName       = $displayName
            UserPrincipalName = '{0}@{1}' -f $user.SamAccountName.ToLowerInvariant(), $PublicDomainName
            StreetAddress     = $site.StreetAddress
            City              = $site.City
            PostalCode        = $site.PostalCode
            Country           = $data.Country.Code
            Company           = $data.Company
            Office            = $user.Office
            Title             = $user.Title
            OfficePhone       = $user.OfficePhone
            MobilePhone       = $user.MobilePhone
            Fax               = $site.Fax
            # Lab compromise: without this the password expires after 42 days (Default Domain Policy).
            PasswordNeverExpires = $true
        }
        if ($user.Department) { $attributes.Department = $user.Department }

        $existing = Get-ADUser -Filter "SamAccountName -eq '$($user.SamAccountName)'"
        if ($existing) {
            Set-ADUser -Identity $existing @attributes
        }
        else {
            New-ADUser -Name $displayName -SamAccountName $user.SamAccountName -Path "$($site.OrganizationalUnit),$companyDn" -AccountPassword $LabUserPassword -Enabled $true @attributes
            Write-LabLog "User $($user.SamAccountName) created."
        }
        # -Country sets only c; ADUC and the address book show the name (co) and the country code (countryCode).
        Set-ADUser -Identity $user.SamAccountName -Replace @{ co = $data.Country.Name; countryCode = $data.Country.Number }
    }

    # Second pass, because managers must exist first.
    if ($data.Managers) {
        foreach ($entry in $data.Managers.GetEnumerator()) {
            Set-ADUser -Identity $entry.Key -Manager $entry.Value
        }
        Write-LabLog "Managers set for $($data.Managers.Count) users."
    }

    Set-ADUser -Identity $AdminUser -PasswordNeverExpires $true
    Write-LabLog "Password expiry turned off for $AdminUser and the lab users."
    return $data
}

function Enable-AdRecycleBin {
    # Not fatal: the Recycle Bin is a convenience feature and must not abort the Exchange installation.
    # Runs as domain admin of the forest creator, who is also Enterprise Admin.
    try {
        $feature = Get-ADOptionalFeature -Identity 'Recycle Bin Feature'
        if ($feature.EnabledScopes.Count -gt 0) {
            Write-LabLog 'AD Recycle Bin is already enabled.'
            return
        }
        Enable-ADOptionalFeature -Identity 'Recycle Bin Feature' -Scope ForestOrConfigurationSet -Target (Get-ADForest).Name -Confirm:$false
        Write-LabLog 'AD Recycle Bin enabled.'
    }
    catch {
        Write-LabLog "WARNING: AD Recycle Bin not enabled: $($_.Exception.Message)"
    }
}

function Assert-DomainControllerBuild {
    $dcFqdn = "$DcComputerName.$DomainName"
    try {
        $build = Invoke-Command -ComputerName $dcFqdn -ScriptBlock {
            $currentVersion = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
            [pscustomobject]@{ Build = [int]$currentVersion.CurrentBuildNumber; Ubr = [int]$currentVersion.UBR }
        }
    }
    catch {
        # Only the check is skipped; Marketplace images "latest" meet the condition.
        Write-LabLog "WARNING: build of DC $dcFqdn not checkable: $($_.Exception.Message)"
        return
    }
    Write-LabLog "DC $dcFqdn has build $($build.Build).$($build.Ubr)."
    if ($build.Build -eq 26100 -and $build.Ubr -lt 7171) {
        throw "DC $dcFqdn needs at least build 26100.7171 (update November 2025) for PrepareSchema."
    }
}

function Wait-SecondDomainController {
    # The deployment does not wait for the initial replication of the second DC. Until it knows the admin account,
    # sign-ins that the DC locator sends to it fail (same site). Not fatal: setup runs against DC01.
    if (-not $SecondDcComputerName) { return }
    $dc2 = "$SecondDcComputerName.$DomainName"
    $deadline = (Get-Date).AddMinutes(30)
    while ($true) {
        try {
            Get-ADUser -Identity $AdminUser -Server $dc2 -ErrorAction Stop | Out-Null
            Write-LabLog "Second DC $dc2 knows $AdminUser (initial replication done)."
            return
        }
        catch {
            if ((Get-Date) -gt $deadline) {
                Write-LabLog "WARNING: second DC $dc2 not ready after 30 minutes ($($_.Exception.Message)), Exchange setup runs against the first DC."
                return
            }
            Write-LabLog "Waiting for the second DC ${dc2}: $($_.Exception.Message)"
            Start-Sleep -Seconds 30
        }
    }
}

function Invoke-ExchangeSetup {
    param([Parameter(Mandatory)][string] $Step, [Parameter(Mandatory)][string[]] $Arguments)

    $setupExe = Join-Path $MediaDir 'Setup.exe'
    # Always against the first DC: a second DC in the same site may not know azadmin yet during its initial
    # replication ("credential is invalid", CannotAccessAD; test deployment 2026-11-26).
    $allArguments = $Arguments + "/DomainController:$DcComputerName.$DomainName" + '/IAcceptExchangeServerLicenseTerms_DiagnosticDataOFF'
    # Two attempts: a transient AD error aborts the setup, calling it again continues where it stopped.
    Invoke-WithRetry -Activity "Exchange-Setup $Step" -Attempts 2 -DelaySeconds 120 -ScriptBlock {
        $outFile = Join-Path $LogDir "ExchangeSetup-$Step.out.log"
        Write-LabLog "Exchange-Setup ${Step}: $($allArguments -join ' ')"
        $process = Start-Process -FilePath $setupExe -ArgumentList $allArguments -Wait -PassThru -NoNewWindow -RedirectStandardOutput $outFile -RedirectStandardError "$outFile.err"
        if ($process.ExitCode -ne 0) {
            $tail = Get-Content -Path 'C:\ExchangeSetupLogs\ExchangeSetup.log' -Tail 30 -ErrorAction SilentlyContinue
            throw "Exchange setup $Step ended with exit code $($process.ExitCode).`n$($tail -join "`n")"
        }
    }
    Write-LabLog "Exchange-Setup $Step erfolgreich."
}

function Install-Exchange {
    if (Get-Service -Name MSExchangeIS -ErrorAction SilentlyContinue) {
        Write-LabLog 'Exchange is already installed.'
        return
    }
    Assert-DomainControllerBuild
    Wait-SecondDomainController
    Invoke-ExchangeSetup -Step 'PrepareSchema' -Arguments '/PrepareSchema'
    Invoke-ExchangeSetup -Step 'PrepareAD' -Arguments '/PrepareAD', "/OrganizationName:$OrganizationName"
    Invoke-ExchangeSetup -Step 'Install' -Arguments '/Mode:Install', '/Roles:Mailbox', '/MdbName:DB01', '/DbFilePath:F:\ExchangeDatabases\DB01\DB01.edb', '/LogFolderPath:F:\ExchangeDatabases\DB01\Logs'
}

function Connect-ExchangeSession {
    # New Kerberos ticket, so that the group "Organization Management" granted during PrepareAD takes effect.
    & klist.exe purge | Out-Null
    $uri = ('http://{0}.{1}/PowerShell/' -f $env:COMPUTERNAME, $DomainName).ToLowerInvariant()
    $session = Invoke-WithRetry -Activity 'Exchange PowerShell connection' -Attempts 20 -DelaySeconds 30 -ScriptBlock {
        New-PSSession -ConfigurationName Microsoft.Exchange -ConnectionUri $uri -Authentication Kerberos
    }
    Import-PSSession -Session $session -DisableNameChecking -AllowClobber | Out-Null
    Write-LabLog "Exchange-PowerShell verbunden ($uri)."
}

function Initialize-ExchangeConfiguration {
    param([Parameter(Mandatory)][object[]] $Users)

    $server = $env:COMPUTERNAME
    $mailHost = "mail.$PublicDomainName"
    $baseUrl = "https://$mailHost"

    # Accepted domain and address policy
    if (-not (Get-AcceptedDomain | Where-Object { "$($_.DomainName)" -eq $PublicDomainName })) {
        New-AcceptedDomain -Name $PublicDomainName -DomainName $PublicDomainName -DomainType Authoritative | Out-Null
    }
    Set-AcceptedDomain -Identity $PublicDomainName -MakeDefault $true
    $policy = Get-EmailAddressPolicy | Where-Object { "$($_.Priority)" -eq 'Lowest' } | Select-Object -First 1
    Set-EmailAddressPolicy -Identity $policy.Name -EnabledEmailAddressTemplates "SMTP:%m@$PublicDomainName", "smtp:%m@$DomainName"
    Update-EmailAddressPolicy -Identity $policy.Name
    Write-LabLog "Accepted domain $PublicDomainName is default, address policy '$($policy.Name)' applied."

    # Mailboxes
    $database = (Get-MailboxDatabase -Server $server | Select-Object -First 1).Name
    foreach ($user in $Users) {
        $upn = '{0}@{1}' -f $user.SamAccountName.ToLowerInvariant(), $PublicDomainName
        $recipient = Get-User -Identity $upn
        if ("$($recipient.RecipientType)" -ne 'UserMailbox') {
            Invoke-WithRetry -Activity "Enable-Mailbox $upn" -Attempts 5 -DelaySeconds 30 -ScriptBlock {
                Enable-Mailbox -Identity $upn -Database $database | Out-Null
            }
            Write-LabLog "Mailbox for $upn created."
        }
    }

    # Zertifikat
    $pfxFile = Join-Path $CertDir 'fullchain.pfx'
    if (Test-Path -Path $pfxFile) {
        $certificate = New-Object -TypeName System.Security.Cryptography.X509Certificates.X509Certificate2 -ArgumentList $pfxFile, $PfxPassword
        $thumbprint = $certificate.Thumbprint
        if (-not (Get-ExchangeCertificate -Server $server | Where-Object { $_.Thumbprint -eq $thumbprint })) {
            Import-ExchangeCertificate -Server $server -FileData ([IO.File]::ReadAllBytes($pfxFile)) -Password (ConvertTo-SecureString -String $PfxPassword -AsPlainText -Force) -PrivateKeyExportable $true | Out-Null
        }
        Enable-ExchangeCertificate -Server $server -Thumbprint $thumbprint -Services 'IIS,SMTP' -Force -Confirm:$false
        Write-LabLog "Certificate $($certificate.Subject) ($thumbprint, valid until $($certificate.NotAfter)) enabled for IIS and SMTP."
    }
    else {
        Write-LabLog "WARNING: $pfxFile missing, Exchange keeps using the self-signed certificate."
    }

    # Internal and external URLs
    Set-OwaVirtualDirectory -Identity "$server\owa (Default Web Site)" -InternalUrl "$baseUrl/owa" -ExternalUrl "$baseUrl/owa"
    Set-EcpVirtualDirectory -Identity "$server\ecp (Default Web Site)" -InternalUrl "$baseUrl/ecp" -ExternalUrl "$baseUrl/ecp"
    Set-WebServicesVirtualDirectory -Identity "$server\EWS (Default Web Site)" -InternalUrl "$baseUrl/EWS/Exchange.asmx" -ExternalUrl "$baseUrl/EWS/Exchange.asmx"
    Set-OabVirtualDirectory -Identity "$server\OAB (Default Web Site)" -InternalUrl "$baseUrl/OAB" -ExternalUrl "$baseUrl/OAB"
    Set-ActiveSyncVirtualDirectory -Identity "$server\Microsoft-Server-ActiveSync (Default Web Site)" -InternalUrl "$baseUrl/Microsoft-Server-ActiveSync" -ExternalUrl "$baseUrl/Microsoft-Server-ActiveSync"
    Set-MapiVirtualDirectory -Identity "$server\mapi (Default Web Site)" -InternalUrl "$baseUrl/mapi" -ExternalUrl "$baseUrl/mapi"
    # With ExternalHostname Exchange requires an external authentication method; keep the existing ones.
    $outlookAnywhere = Get-OutlookAnywhere -Identity "$server\Rpc (Default Web Site)"
    $externalAuth = "$($outlookAnywhere.ExternalClientAuthenticationMethod)"
    if (-not $externalAuth) { $externalAuth = 'Ntlm' }
    Set-OutlookAnywhere -Identity "$server\Rpc (Default Web Site)" -InternalHostname $mailHost -ExternalHostname $mailHost -InternalClientsRequireSsl $true -ExternalClientsRequireSsl $true -ExternalClientAuthenticationMethod $externalAuth
    Set-ClientAccessService -Identity $server -AutoDiscoverServiceInternalUri "https://autodiscover.$PublicDomainName/Autodiscover/Autodiscover.xml"
    Write-LabLog "Internal and external URLs set to $baseUrl, Autodiscover SCP configured."
}

function Get-LabRecipientByAlias {
    param([Parameter(Mandatory)][string] $Alias)
    Get-Recipient -Filter "Alias -eq '$Alias'" -ResultSize 1 -ErrorAction SilentlyContinue
}

function Initialize-LabRecipient {
    # Sample recipients for the exercises. Existing objects stay unchanged, missing permissions
    # are added. Not fatal: the samples must not make the Exchange installation fail.
    param([Parameter(Mandatory)][hashtable] $LabData)

    try {
        $companyDn = "OU=$CompanyOu,$((Get-ADDomain).DistinguishedName)"
        $database = (Get-MailboxDatabase -Server $env:COMPUTERNAME | Select-Object -First 1).Name

        foreach ($group in $LabData.DistributionGroups) {
            if (Get-LabRecipientByAlias -Alias $group.Alias) { continue }
            New-DistributionGroup -Name $group.Name -Alias $group.Alias -SamAccountName $group.Alias -Type Distribution -OrganizationalUnit "$($group.OrganizationalUnit),$companyDn" -Members $group.Members | Out-Null
            Write-LabLog "Distribution group $($group.Alias) with $($group.Members.Count) members created."
        }

        foreach ($shared in $LabData.SharedMailboxes) {
            if (-not (Get-LabRecipientByAlias -Alias $shared.Alias)) {
                Invoke-WithRetry -Activity "Freigegebenes Postfach $($shared.Alias)" -Attempts 5 -DelaySeconds 30 -ScriptBlock {
                    New-Mailbox -Shared -Name $shared.Name -Alias $shared.Alias -SamAccountName $shared.Alias -OrganizationalUnit "$($shared.OrganizationalUnit),$companyDn" -Database $database | Out-Null
                }
                Write-LabLog "Shared mailbox $($shared.Alias) created."
            }
            foreach ($user in $shared.FullAccess) {
                $existing = Get-MailboxPermission -Identity $shared.Alias -User $user -ErrorAction SilentlyContinue | Where-Object { "$($_.AccessRights)" -match 'FullAccess' }
                if (-not $existing) {
                    # AutoMapping: Outlook adds the mailbox for the user automatically.
                    Add-MailboxPermission -Identity $shared.Alias -User $user -AccessRights FullAccess -InheritanceType All -AutoMapping $true | Out-Null
                    Write-LabLog "Full access to $($shared.Alias) for $user."
                }
            }
            $mailboxDn = (Get-Mailbox -Identity $shared.Alias).DistinguishedName
            foreach ($user in $shared.SendAs) {
                $existing = Get-ADPermission -Identity $mailboxDn -User $user -ErrorAction SilentlyContinue | Where-Object { "$($_.ExtendedRights)" -match 'Send-As' }
                if (-not $existing) {
                    Add-ADPermission -Identity $mailboxDn -User $user -ExtendedRights 'Send As' | Out-Null
                    Write-LabLog "Send as $($shared.Alias) for $user."
                }
            }
        }

        foreach ($room in $LabData.RoomMailboxes) {
            if (Get-LabRecipientByAlias -Alias $room.Alias) { continue }
            Invoke-WithRetry -Activity "Raumpostfach $($room.Alias)" -Attempts 5 -DelaySeconds 30 -ScriptBlock {
                New-Mailbox -Room -Name $room.Name -Alias $room.Alias -SamAccountName $room.Alias -OrganizationalUnit "$($room.OrganizationalUnit),$companyDn" -Database $database | Out-Null
            }
            Invoke-WithRetry -Activity "Capacity $($room.Alias)" -Attempts 5 -DelaySeconds 30 -ScriptBlock {
                Set-Mailbox -Identity $room.Alias -ResourceCapacity $room.Capacity
            }
            Write-LabLog "Room mailbox $($room.Alias) (capacity $($room.Capacity)) created."
        }

        foreach ($contact in $LabData.Contacts) {
            if (-not (Get-LabRecipientByAlias -Alias $contact.Alias)) {
                New-MailContact -Name $contact.Name -Alias $contact.Alias -ExternalEmailAddress $contact.ExternalEmailAddress -OrganizationalUnit "$($contact.OrganizationalUnit),$companyDn" | Out-Null
                Write-LabLog "Contact $($contact.Alias) created."
            }
            Set-Contact -Identity $contact.Alias -Phone $contact.Phone -Fax $contact.Fax -City $contact.City
        }
    }
    catch {
        Write-LabLog "WARNING: sample recipients incomplete: $($_.Exception.Message)"
    }
}

function Initialize-LabMailboxLanguage {
    # Language, date format and time zone of all lab mailboxes; afterwards the default folders are called e.g.
    # "Posteingang" or "Inbox", without a prompt at the first OWA sign-in. Not fatal.
    param([Parameter(Mandatory)][hashtable] $LabData)

    $identities = @($LabData.Users | ForEach-Object { $_.SamAccountName }) + @($LabData.SharedMailboxes | ForEach-Object { $_.Alias }) + @($LabData.RoomMailboxes | ForEach-Object { $_.Alias })
    foreach ($identity in $identities) {
        try {
            Invoke-WithRetry -Activity "Postfachsprache $identity" -Attempts 3 -DelaySeconds 20 -ScriptBlock {
                Set-MailboxRegionalConfiguration -Identity $identity -Language $LanguageSetting.Culture -DateFormat $LanguageSetting.DateFormat -TimeFormat $LanguageSetting.TimeFormat -TimeZone $MailboxTimeZone -LocalizeDefaultFolderName
            }
        }
        catch {
            Write-LabLog "WARNING: mailbox language for $identity not set: $($_.Exception.Message)"
        }
    }
    Write-LabLog "Mailbox language $($LanguageSetting.Culture) set for $($identities.Count) mailboxes."
}

function Register-InitialUpdate {
    $content = Get-Content -Path $UpdateScriptFile -Raw
    Register-LabUpdateTask -ScriptContent $content -TaskName $UpdateTaskName
    Write-LabLog 'Update task registered on the Exchange server (runs after the restart). The DCs follow at the end of the deployment.'
}

function Register-LabMaintenance {
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$MaintenanceScriptFile`""
    # At night the VM is usually off (auto-shutdown): at noon plus StartWhenAvailable catches up missed runs.
    $trigger = New-ScheduledTaskTrigger -Daily -At '12:00'
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 1) -StartWhenAvailable
    Register-ScheduledTask -TaskName $MaintenanceTaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
    Write-LabLog "Maintenance task $MaintenanceTaskName registered (daily at 12:00, log cleanup and certificate renewal)."
}

function Initialize-LabOutlookPolicy {
    # The new Outlook for Windows does not support Exchange on-premises. The GPO hides the toggle
    # in the classic Outlook and turns off the automatic migration. Not fatal.
    $name = $LanguageSetting.OutlookPolicy
    try {
        Import-Module -Name GroupPolicy
        if (-not (Get-GPO -Name $name -ErrorAction SilentlyContinue)) {
            New-GPO -Name $name -Comment $LanguageSetting.OutlookPolicyComment | Out-Null
            Write-LabLog "GPO '$name' created."
        }
        Set-GPRegistryValue -Name $name -Key 'HKCU\Software\Policies\Microsoft\office\16.0\outlook\options\general' -ValueName 'HideNewOutlookToggle' -Type DWord -Value 1 | Out-Null
        Set-GPRegistryValue -Name $name -Key 'HKCU\Software\Policies\Microsoft\office\16.0\outlook\preferences' -ValueName 'NewOutlookMigrationUserSetting' -Type DWord -Value 0 | Out-Null

        $target = "OU=$CompanyOu,$((Get-ADDomain).DistinguishedName)"
        if (-not ((Get-GPInheritance -Target $target).GpoLinks | Where-Object { $_.DisplayName -eq $name })) {
            New-GPLink -Name $name -Target $target | Out-Null
            Write-LabLog "GPO '$name' linked to $target."
        }
    }
    catch {
        Write-LabLog "WARNING: GPO '$name' not completely set up: $($_.Exception.Message)"
    }
}

function Move-LabClientComputer {
    # The client joins the default container in parallel to the Exchange installation and is moved here into
    # the lab structure, so that group policies of the company OU apply. Not fatal.
    param([Parameter(Mandatory)][hashtable] $LabData)

    if (-not $ClientComputerName) { return }
    try {
        $target = "$($LabData.ClientOrganizationalUnit),OU=$CompanyOu,$((Get-ADDomain).DistinguishedName)"
        $computer = $null
        for ($i = 1; $i -le 20 -and -not $computer; $i++) {
            $computer = Get-ADComputer -Filter "Name -eq '$ClientComputerName'"
            if (-not $computer) {
                Write-LabLog "Client $ClientComputerName not in the domain yet, waiting (attempt $i/20)."
                Start-Sleep -Seconds 30
            }
        }
        if (-not $computer) {
            Write-LabLog "WARNING: client $ClientComputerName not found, please move it to $target yourself."
            return
        }
        if ($computer.DistinguishedName -like "*,$target") {
            Write-LabLog "Client $ClientComputerName is already in $target."
            return
        }
        Move-ADObject -Identity $computer.DistinguishedName -TargetPath $target
        Write-LabLog "Client $ClientComputerName moved to $target."
    }
    catch {
        Write-LabLog "WARNING: client $ClientComputerName not moved: $($_.Exception.Message)"
    }
}

function Write-UrlShortcut {
    param([Parameter(Mandatory)][string] $Path, [Parameter(Mandatory)][string] $Url)
    Set-Content -Path $Path -Value "[InternetShortcut]`r`nURL=$Url" -Encoding ASCII
}

function Publish-LabDesktop {
    # Orientation for the trainees directly on the desktop of all users. Not fatal.
    param([Parameter(Mandatory)][hashtable] $LabData)

    try {
        $desktop = Join-Path $env:PUBLIC 'Desktop'
        $mailHost = "mail.$PublicDomainName"
        $dcNames = @($DcComputerName, $SecondDcComputerName) | Where-Object { $_ }
        # Local certificate store instead of Get-ExchangeCertificate: in the remote session the filter
        # on Services returns nothing (shown in a test deployment).
        $certificate = Get-ChildItem -Path Cert:\LocalMachine\My | Where-Object { $_.Subject -like "*$PublicDomainName*" } |
            Sort-Object -Property NotAfter -Descending | Select-Object -First 1
        # Lab-Info texts per language; share names as in FileServer.psd1 of the language.
        $text = @{
            de = @{
                Certificate = 'Aussteller {0}, gueltig bis {1}'; SelfSigned = 'selbstsigniert, kein Let''s-Encrypt-Zertifikat (siehe C:\ExchangeLab\letsencrypt-failed.txt)'
                None = 'keiner'; PublicDomain = 'Oeffentliche Domain'; Certificate2 = 'Zertifikat (IIS)'
                Client = '{0} (Windows 11, Microsoft 365 Apps, RDP direkt ueber Ausgabe clientRdpHost)'
                FileServer = '\\{0} (Freigaben Abteilungen, Projekte, Archiv, Scans, Home$; RDP vom Client aus)'
                Users = 'LAB-BENUTZER (Kennwort = Deployment-Parameter labUserPassword)'; Groups = 'VERTEILER'
                Shared = 'FREIGEGEBENE POSTFAECHER'; SharedLine = 'Vollzugriff: {0}; Senden als: {1}'
                Rooms = 'RAEUME'; RoomLine = '{0}, {1} Plaetze'; Contacts = 'EXTERNE KONTAKTE'
                Tail = @(
                    'WERKZEUGE (Exchange Management Shell als Administrator, Ordner C:\ExchangeLab\Tools)'
                    '  .\HealthChecker.ps1                      Gesundheitscheck des Servers'
                    '  .\HealthChecker.ps1 -BuildHtmlServersReport   HTML-Bericht aus dem letzten Lauf'
                    '  .\SetupAssist.ps1                        Pruefung vor Setup oder CU-Update'
                    '  .\SetupLogReviewer.ps1 -SetupLog C:\ExchangeSetupLogs\ExchangeSetup.log   Setup-Log auswerten'
                    ''
                    'STATUS UND LOGS (C:\ExchangeLab\Logs)'
                    '  Update-LabServer.log       Update-Lauf nach der Installation, fertig bei "No pending updates"'
                    '  Invoke-LabMaintenance.log  taegliche Wartung: Log-Bereinigung, Zertifikatserneuerung'
                    '  Die Exchange-VM faehrt abends automatisch herunter (falls aktiviert), der erste DC laeuft durch.'
                )
            }
            en = @{
                Certificate = 'issued by {0}, valid until {1}'; SelfSigned = 'self-signed, no Let''s Encrypt certificate (see C:\ExchangeLab\letsencrypt-failed.txt)'
                None = 'none'; PublicDomain = 'Public domain'; Certificate2 = 'Certificate (IIS)'
                Client = '{0} (Windows 11, Microsoft 365 Apps, RDP via deployment output clientRdpHost)'
                FileServer = '\\{0} (shares Departments, Projects, Archive, Scans, Home$; RDP from the client)'
                Users = 'LAB USERS (password = deployment parameter labUserPassword)'; Groups = 'DISTRIBUTION GROUPS'
                Shared = 'SHARED MAILBOXES'; SharedLine = 'Full access: {0}; Send as: {1}'
                Rooms = 'ROOMS'; RoomLine = '{0}, {1} seats'; Contacts = 'EXTERNAL CONTACTS'
                Tail = @(
                    'TOOLS (Exchange Management Shell as administrator, folder C:\ExchangeLab\Tools)'
                    '  .\HealthChecker.ps1                      server health check'
                    '  .\HealthChecker.ps1 -BuildHtmlServersReport   HTML report from the last run'
                    '  .\SetupAssist.ps1                        checks before setup or a CU update'
                    '  .\SetupLogReviewer.ps1 -SetupLog C:\ExchangeSetupLogs\ExchangeSetup.log   analyse the setup log'
                    ''
                    'STATUS AND LOGS (C:\ExchangeLab\Logs)'
                    '  Update-LabServer.log       update run after the installation, done at "No pending updates"'
                    '  Invoke-LabMaintenance.log  daily maintenance: log cleanup, certificate renewal'
                    '  The Exchange VM shuts down every evening (if enabled), the first DC keeps running.'
                )
            }
        }[$LabLanguage]
        $certificateText = if ($certificate) {
            '{0}, {1}' -f $certificate.Subject, ($text.Certificate -f $certificate.Issuer, $certificate.NotAfter)
        }
        else {
            $text.SelfSigned
        }

        $lines = @(
            "EXCHANGE-LAB $NetbiosName"
            ''
            "AD-Domain:           $DomainName (NetBIOS $NetbiosName)"
            '{0,-21}{1}' -f "$($text.PublicDomain):", $PublicDomainName
            "Exchange-Server:     $env:COMPUTERNAME"
            "Domain Controller:   $($dcNames -join ', ')"
            "Client:              $(if ($ClientComputerName) { $text.Client -f $ClientComputerName } else { $text.None })"
            "Fileserver:          $(if ($FileServerComputerName) { $text.FileServer -f $FileServerComputerName } else { $text.None })"
            "Administrator:       $NetbiosName\$AdminUser"
            "OWA:                 https://$mailHost/owa"
            "ECP:                 https://$mailHost/ecp"
            '{0,-21}{1}' -f "$($text.Certificate2):", $certificateText
            ''
            $text.Users
        )
        foreach ($user in $LabData.Users) {
            $address = '{0}@{1}' -f $user.SamAccountName.ToLowerInvariant(), $PublicDomainName
            $lines += '  {0,-40} {1} {2}, {3}, {4}' -f $address, $user.GivenName, $user.Surname, $user.Title, $LabData.Sites[$user.Site].City
        }
        $lines += ''
        $lines += $text.Groups
        foreach ($group in $LabData.DistributionGroups) {
            $lines += '  {0,-40} {1}' -f "$($group.Alias)@$PublicDomainName", $group.Name
        }
        $lines += ''
        $lines += $text.Shared
        foreach ($shared in $LabData.SharedMailboxes) {
            $lines += '  {0,-40} {1}' -f "$($shared.Alias)@$PublicDomainName", ($text.SharedLine -f ($shared.FullAccess -join ', '), ($shared.SendAs -join ', '))
        }
        $lines += ''
        $lines += $text.Rooms
        foreach ($room in $LabData.RoomMailboxes) {
            $lines += '  {0,-40} {1}' -f "$($room.Alias)@$PublicDomainName", ($text.RoomLine -f $room.Name, $room.Capacity)
        }
        $lines += ''
        $lines += $text.Contacts
        foreach ($contact in $LabData.Contacts) {
            $lines += '  {0,-40} {1}' -f $contact.ExternalEmailAddress, $contact.Name
        }
        $lines += ''
        $lines += $text.Tail

        Write-Utf8File -Path (Join-Path $desktop 'Lab-Info.txt') -Content ($lines -join "`r`n")
        Write-UrlShortcut -Path (Join-Path $desktop 'OWA.url') -Url "https://$mailHost/owa"
        Write-UrlShortcut -Path (Join-Path $desktop 'ECP.url') -Url "https://$mailHost/ecp"
        Write-UrlShortcut -Path (Join-Path $desktop 'Lab-Logs.url') -Url 'file:///C:/ExchangeLab/Logs'
        Write-LabLog "Lab-Info and shortcuts stored on $desktop."
    }
    catch {
        Write-LabLog "WARNING: Lab-Info not stored: $($_.Exception.Message)"
    }
}

function Register-LabPtrRecord {
    # Azure DHCP does not register PTR records, and Windows leaves them to the DHCP server for DHCP adapters.
    # The reverse zone would stay empty (shown in a test deployment). Therefore created here for all lab computers from
    # their A records in the AD zone. Runs at the end, when all VMs are registered. Not fatal.
    try {
        Import-Module -Name DnsServer
        $dnsServer = "$DcComputerName.$DomainName"
        $ownIp = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } | Select-Object -First 1).IPAddress
        $octets = $ownIp.Split('.')
        $prefix = '{0}.{1}.{2}.' -f $octets[0], $octets[1], $octets[2]
        $zone = '{0}.{1}.{2}.in-addr.arpa' -f $octets[2], $octets[1], $octets[0]

        $records = Get-DnsServerResourceRecord -ComputerName $dnsServer -ZoneName $DomainName -RRType A |
            Where-Object { $_.HostName -notin '@', 'DomainDnsZones', 'ForestDnsZones' -and $_.RecordData.IPv4Address.IPAddressToString -like "$prefix*" }
        foreach ($record in $records) {
            $ip = $record.RecordData.IPv4Address.IPAddressToString
            $name = $ip.Split('.')[3]
            if (Get-DnsServerResourceRecord -ComputerName $dnsServer -ZoneName $zone -Name $name -RRType Ptr -ErrorAction SilentlyContinue) {
                continue
            }
            $fqdn = ('{0}.{1}.' -f $record.HostName, $DomainName).ToLowerInvariant()
            Add-DnsServerResourceRecordPtr -ComputerName $dnsServer -ZoneName $zone -Name $name -PtrDomainName $fqdn
            Write-LabLog "PTR record $ip -> $fqdn created."
        }
    }
    catch {
        Write-LabLog "WARNING: PTR records not completely created: $($_.Exception.Message)"
    }
}

function Initialize-AdDefaultServer {
    # All AD and GPO calls against the first DC: a second DC may not know an object that was just created.
    # Exchange cmdlets choose their DC themselves (topology) and have no parameter Server.
    $server = "$DcComputerName.$DomainName"
    foreach ($cmdlet in 'Get-ADForest', 'Set-ADForest', 'Get-ADDomain', 'Get-ADUser', 'Set-ADUser', 'New-ADUser',
        'New-ADOrganizationalUnit', 'Get-ADOptionalFeature', 'Enable-ADOptionalFeature', 'Get-ADComputer', 'Move-ADObject',
        'Get-GPO', 'New-GPO', 'Set-GPRegistryValue', 'Get-GPInheritance', 'New-GPLink') {
        $global:PSDefaultParameterValues["${cmdlet}:Server"] = $server
    }
    Write-LabLog "AD and GPO calls go to $server."
}

function Invoke-InstallPhase {
    Initialize-AdDefaultServer
    $secret = Get-InstallSecret
    $labUserPassword = ConvertTo-SecureString -String $secret.LabUserPassword -AsPlainText -Force
    # Both steps are idempotent and are repeated as a whole on transient AD or Exchange errors.
    $labData = Invoke-WithRetry -Activity 'Lab directory (OUs, users)' -Attempts 4 -DelaySeconds 60 -ScriptBlock {
        Initialize-LabDirectory -LabUserPassword $labUserPassword
    }
    Enable-AdRecycleBin
    Install-Exchange
    Connect-ExchangeSession
    Invoke-WithRetry -Activity 'Exchange-Konfiguration' -Attempts 3 -DelaySeconds 60 -ScriptBlock {
        Initialize-ExchangeConfiguration -Users $labData.Users
    }
    Initialize-LabRecipient -LabData $labData
    Initialize-LabMailboxLanguage -LabData $labData
    Initialize-LabOutlookPolicy
    Register-InitialUpdate
    Register-LabMaintenance
    Move-LabClientComputer -LabData $labData
    Register-LabPtrRecord
    Publish-LabDesktop -LabData $labData
}

#endregion

try {
    Write-LabLog "Start (Domain $DomainName, oeffentliche Domain $PublicDomainName)."
    switch ($Phase) {
        'Orchestrate' { Invoke-OrchestratePhase }
        'Install' {
            Set-Content -Path $StartedMarker -Value (Get-Date -Format o) -Encoding ASCII
            Invoke-InstallPhase
            Set-Content -Path $ResultFile -Value '0' -Encoding ASCII
        }
    }
    Write-LabLog 'Finished without errors.'
    exit 0
}
catch {
    Write-LabLog "ERROR: $($_.Exception.Message)"
    Write-LabLog $_.ScriptStackTrace
    if ($Phase -eq 'Install') {
        Set-Content -Path $ResultFile -Value '1' -Encoding ASCII
    }
    exit 1
}

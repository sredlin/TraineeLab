<#
.SYNOPSIS
    Sets up the domain controller of the Exchange lab.

.DESCRIPTION
    Runs as Azure Managed Run Command (LocalSystem) on the DC VM.

    Phase 'Install' (default):
      - data disk F: (NTFS) for NTDS and SYSVOL (host cache None, see Bicep)
      - regional settings of the lab language (locale, German keyboard)
      - AD DS + DNS
      - mode 'Forest': new forest with functional level 2016 (WinThreshold),
        because Exchange Server SE supports only FFL 2012 R2/2016
      - mode 'Replica': additional DC in the existing domain (domain admin in UPN format)
      - registers a one-time startup task for phase 'PostReboot'
      - delayed restart (120 s) so that the Run Command can report its status
      - if Windows servicing has scheduled a restart (dcpromo then refuses) or the promotion
        fails: store the passwords protected with DPAPI, register a startup task for phase 'Promote',
        restart (at most 3 restarts, then ERROR in the log)

    Phase 'Promote' (one-time startup task, SYSTEM, only after a restart as above):
      - reads and deletes the passwords, promotes as above, then continues with 'PostReboot'

    Phase 'PostReboot' (one-time startup task, SYSTEM, no secrets):
      - DNS forwarder 168.63.129.16, DNS registration of the DC
      - mode 'Forest' only: reverse zone of the subnet and split DNS (internal zone <PublicDomainName>
        with mail/autodiscover/MX pointing to the internal Exchange IP); further DCs get both by replication
      - Repl Perform Initial Synchronizations = 0 (no DNS hang after both DCs restart at the same time)
      - repeats the DNS steps for up to 30 minutes; writes a marker and removes the task
        (on ERROR the task stays and runs again at the next start)

    The script is idempotent and deliberately contains only ASCII characters (Windows PowerShell 5.1).
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', 'SafeModePasswordB64', Justification = 'Run Command passes parameters only as strings; the value is Base64 and comes from protectedParameters.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', 'AdminPasswordB64', Justification = 'Run Command passes parameters only as strings; the value is Base64 and comes from protectedParameters.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'The passwords come as protectedParameters and are needed only for the promotion.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingUsernameAndPasswordParams', '', Justification = 'Run Command cannot pass a PSCredential.')]
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $DomainName,

    [Parameter(Mandatory)]
    [string] $NetbiosName,

    [Parameter(Mandatory)]
    [string] $PublicDomainName,

    [Parameter(Mandatory)]
    [string] $ExchangeIp,

    [string] $SafeModePasswordB64,

    # Forest = first DC (creates the forest), Replica = additional DC in the existing domain.
    [ValidateSet('Forest', 'Replica')]
    [string] $Mode = 'Forest',

    # Mode Replica only:
    [string] $AdminUser,
    [string] $AdminPasswordB64,
    [string] $FirstDcIp,

    # Language of the lab data: locale of the VM (de = de-DE, en = en-GB with German keyboard) and AD sites.
    [ValidateSet('de', 'en')]
    [string] $LabLanguage = 'de',

    [ValidateSet('Install', 'Promote', 'PostReboot')]
    [string] $Phase = 'Install'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$LabRoot = 'C:\ExchangeLab'
$LogDir = Join-Path $LabRoot 'Logs'
$ScriptDir = Join-Path $LabRoot 'Scripts'
$TaskName = 'ExchangeLab-CompleteDomainController'
$PromoteTaskName = 'ExchangeLab-PromoteDomainController'
$SecretDir = Join-Path $LabRoot 'Secrets'
$SecretFile = Join-Path $SecretDir 'promote.dat'
$PromoteAttemptFile = Join-Path $LabRoot 'promote-attempts.txt'
$MaxPromoteReboots = 3
$MarkerFile = Join-Path $LabRoot 'dc-ready.txt'
$SelfText = $MyInvocation.MyCommand.ScriptBlock.ToString()

New-Item -Path $LogDir, $ScriptDir -ItemType Directory -Force | Out-Null
$LogFile = Join-Path $LogDir "Install-DomainController-$Phase.log"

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

function Initialize-DataDisk {
    param(
        [Parameter(Mandatory)][string] $DriveLetter,
        [Parameter(Mandatory)][ValidateSet('NTFS', 'ReFS')][string] $FileSystem,
        [Parameter(Mandatory)][string] $Label
    )

    if (Get-Volume -DriveLetter $DriveLetter -ErrorAction SilentlyContinue) {
        Write-LabLog "Drive ${DriveLetter}: already exists, the data disk is not formatted again."
        return
    }

    # A DVD drive, if present, must not block the letter.
    $cdrom = Get-CimInstance -ClassName Win32_Volume -Filter "DriveType = 5 AND DriveLetter = '${DriveLetter}:'"
    if ($cdrom) {
        Write-LabLog "DVD drive uses ${DriveLetter}: and is moved to Z:."
        Set-CimInstance -InputObject $cdrom -Property @{ DriveLetter = 'Z:' }
    }

    $disk = Get-Disk | Where-Object PartitionStyle -EQ 'RAW' | Sort-Object Number | Select-Object -First 1
    if (-not $disk) {
        throw 'No uninitialized data disk found.'
    }

    Write-LabLog "Initializing disk $($disk.Number) as ${DriveLetter}: ($FileSystem, label $Label)."
    Initialize-Disk -Number $disk.Number -PartitionStyle GPT
    New-Partition -DiskNumber $disk.Number -UseMaximumSize -DriveLetter $DriveLetter | Out-Null
    Format-Volume -DriveLetter $DriveLetter -FileSystem $FileSystem -NewFileSystemLabel $Label -Confirm:$false | Out-Null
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

function Test-CbsRebootPending {
    Test-Path -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
}

function Initialize-RegionalSetting {
    # Locale of the lab language. Time zone always W. Europe (maintenance times). English with a German
    # keyboard layout, because the trainees sit at German keyboards.
    $setting = @{
        de = @{ Culture = 'de-DE'; GeoId = 94; InputMethod = '0407:00000407' }
        en = @{ Culture = 'en-GB'; GeoId = 242; InputMethod = '0809:00000407' }
    }[$LabLanguage]
    Write-LabLog "Setting regional settings $($setting.Culture) (time zone, locale, keyboard)."
    Set-TimeZone -Id 'W. Europe Standard Time'
    Set-WinSystemLocale -SystemLocale $setting.Culture
    Set-WinHomeLocation -GeoId $setting.GeoId
    Set-Culture -CultureInfo $setting.Culture
    $languageList = New-WinUserLanguageList -Language $setting.Culture
    $languageList[0].InputMethodTips.Clear()
    $languageList[0].InputMethodTips.Add($setting.InputMethod)
    Set-WinUserLanguageList -LanguageList $languageList -Force
    if (Get-Command -Name Copy-UserInternationalSettingsToSystem -ErrorAction SilentlyContinue) {
        # Copies the settings to the sign-in screen and new user profiles.
        Copy-UserInternationalSettingsToSystem -WelcomeScreen $true -NewUser $true
    }
}

function Save-OwnScript {
    param([Parameter(Mandatory)][string] $Destination)
    if ($PSCommandPath -and (Test-Path -Path $PSCommandPath)) {
        # Startup tasks already run from the copy (phase Promote): do not copy onto itself.
        if ([IO.Path]::GetFullPath($PSCommandPath) -ieq [IO.Path]::GetFullPath($Destination)) {
            return
        }
        Copy-Item -Path $PSCommandPath -Destination $Destination -Force
    }
    else {
        Set-Content -Path $Destination -Value $SelfText -Encoding ASCII
    }
}

function Add-SplitDnsRecord {
    param(
        [Parameter(Mandatory)][string] $Zone,
        [Parameter(Mandatory)][string] $Name,
        [Parameter(Mandatory)][ValidateSet('A', 'CNAME', 'MX')][string] $Type,
        [Parameter(Mandatory)][string] $Value
    )

    $existing = Get-DnsServerResourceRecord -ZoneName $Zone -Name $Name -RRType $Type -ErrorAction SilentlyContinue
    if ($existing) {
        Write-LabLog "DNS record $Type $Name.$Zone already exists."
        return
    }

    switch ($Type) {
        'A' { Add-DnsServerResourceRecordA -ZoneName $Zone -Name $Name -IPv4Address $Value }
        'CNAME' { Add-DnsServerResourceRecordCName -ZoneName $Zone -Name $Name -HostNameAlias $Value }
        'MX' { Add-DnsServerResourceRecordMX -ZoneName $Zone -Name $Name -MailExchange $Value -Preference 10 }
    }
    Write-LabLog "DNS record $Type $Name.$Zone -> $Value created."
}

function Add-ReverseLookupZone {
    # /24 reverse zone of the lab subnet. Without it nslookup reports "UnKnown" and runs into timeouts.
    param([Parameter(Mandatory)][string] $IpAddress)

    $octets = $IpAddress.Split('.')
    $zoneName = '{0}.{1}.{2}.in-addr.arpa' -f $octets[2], $octets[1], $octets[0]
    if (Get-DnsServerZone -Name $zoneName -ErrorAction SilentlyContinue) {
        Write-LabLog "Reverse zone $zoneName already exists."
        return
    }
    $networkId = '{0}.{1}.{2}.0/24' -f $octets[0], $octets[1], $octets[2]
    Add-DnsServerPrimaryZone -NetworkId $networkId -ReplicationScope Domain -DynamicUpdate Secure
    Write-LabLog "Reverse zone $zoneName ($networkId) created."
}

# AD sites per language: head office (all lab servers) and branch (without DC). Same names as the
# site OUs in scripts/data/<language>/LabUsers.psd1 (a test checks this).
$LabSites = @{
    de = @{ Headquarters = 'Berlin'; Branch = 'Hamburg'; HeadquartersDescription = 'Zentrale'; BranchDescription = 'Niederlassung (ohne DC)' }
    en = @{ Headquarters = 'London'; Branch = 'Manchester'; HeadquartersDescription = 'Head office'; BranchDescription = 'Branch office (no DC)' }
}

function Initialize-LabSite {
    # Default-First-Site-Name becomes the head office with the /24 of the lab servers. The branch gets the
    # following /24 as a nominal subnet (no Azure subnet) and is attached to the same site link.
    # Idempotent and not fatal: sites are exercise material, the domain works without them too.
    param([Parameter(Mandatory)][string] $IpAddress)

    $site = $LabSites[$LabLanguage]
    $octets = $IpAddress.Split('.')
    $subnets = @(
        @{ Name = '{0}.{1}.{2}.0/24' -f $octets[0], $octets[1], $octets[2]; Site = $site.Headquarters }
        @{ Name = '{0}.{1}.{2}.0/24' -f $octets[0], $octets[1], ([int]$octets[2] + 1); Site = $site.Branch }
    )
    try {
        Invoke-WithRetry -Activity 'AD-Standorte' -Attempts 5 -DelaySeconds 60 -ScriptBlock { Invoke-LabSiteSetup -Site $site -Subnets $subnets }
    }
    catch {
        Write-LabLog "WARNING: AD sites not completely set up: $($_.Exception.Message)"
    }
}

function Invoke-LabSiteSetup {
    # Idempotent, see Initialize-LabSite.
    param([Parameter(Mandatory)][hashtable] $Site, [Parameter(Mandatory)][object[]] $Subnets)
    $default = Get-ADReplicationSite -Filter "Name -eq 'Default-First-Site-Name'"
    if ($default) {
        Rename-ADObject -Identity $default.DistinguishedName -NewName $site.Headquarters
        Write-LabLog "AD-Standort Default-First-Site-Name in $($site.Headquarters) umbenannt."
    }
    Set-ADReplicationSite -Identity $site.Headquarters -Description $site.HeadquartersDescription
    if (-not (Get-ADReplicationSite -Filter "Name -eq '$($site.Branch)'")) {
        New-ADReplicationSite -Name $site.Branch -Description $site.BranchDescription
        Write-LabLog "AD site $($site.Branch) created."
    }
    foreach ($subnet in $subnets) {
        if (-not (Get-ADReplicationSubnet -Filter "Name -eq '$($subnet.Name)'")) {
            New-ADReplicationSubnet -Name $subnet.Name -Site $subnet.Site -Location $subnet.Site
            Write-LabLog "Subnet $($subnet.Name) assigned to site $($subnet.Site)."
        }
    }
    $linkName = '{0}-{1}' -f $site.Headquarters, $site.Branch
    $link = Get-ADReplicationSiteLink -Filter "Name -eq 'DEFAULTIPSITELINK'"
    if ($link) {
        Rename-ADObject -Identity $link.DistinguishedName -NewName $linkName
        Write-LabLog "Site link DEFAULTIPSITELINK renamed to $linkName."
    }
    if (-not ((Get-ADReplicationSiteLink -Identity $linkName).SitesIncluded | Where-Object { $_ -like "CN=$($site.Branch),*" })) {
        Set-ADReplicationSiteLink -Identity $linkName -SitesIncluded @{ Add = $site.Branch }
        Write-LabLog "Site $($site.Branch) added to site link $linkName."
    }
}

function Register-PhaseTask {
    # Startup task for a later phase. No secrets in the arguments.
    param(
        [Parameter(Mandatory)][string] $Name,
        [Parameter(Mandatory)][ValidateSet('Promote', 'PostReboot')][string] $TargetPhase
    )
    $scriptCopy = Join-Path $ScriptDir 'Install-DomainController.ps1'
    Save-OwnScript -Destination $scriptCopy
    $arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -Phase {1} -DomainName {2} -NetbiosName {3} -PublicDomainName {4} -ExchangeIp {5} -Mode {6} -LabLanguage {7}' -f $scriptCopy, $TargetPhase, $DomainName, $NetbiosName, $PublicDomainName, $ExchangeIp, $Mode, $LabLanguage
    if ($Mode -eq 'Replica') {
        $arguments += " -AdminUser $AdminUser -FirstDcIp $FirstDcIp"
    }
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arguments
    $trigger = New-ScheduledTaskTrigger -AtStartup
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 2) -StartWhenAvailable
    Register-ScheduledTask -TaskName $Name -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
    Write-LabLog "Startup task $Name (phase $TargetPhase) registered."
}

function Save-PromotionSecret {
    # DPAPI (LocalMachine), folder only for administrators and SYSTEM; deleted after the promotion.
    Add-Type -AssemblyName System.Security
    New-Item -Path $SecretDir -ItemType Directory -Force | Out-Null
    Invoke-NativeCommand -FilePath 'icacls.exe' -ArgumentList @($SecretDir, '/inheritance:r', '/grant:r', '*S-1-5-32-544:(OI)(CI)F', '*S-1-5-18:(OI)(CI)F') | Out-Null
    $payload = @{ SafeModePasswordB64 = $SafeModePasswordB64; AdminPasswordB64 = $AdminPasswordB64 } | ConvertTo-Json -Compress
    $protected = [Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($payload), $null, [Security.Cryptography.DataProtectionScope]::LocalMachine)
    [IO.File]::WriteAllBytes($SecretFile, $protected)
}

function Get-PromotionSecret {
    Add-Type -AssemblyName System.Security
    $bytes = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($SecretFile), $null, [Security.Cryptography.DataProtectionScope]::LocalMachine)
    [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
}

function Request-PromotionAfterReboot {
    # Repeat the promotion after a restart with startup task 'Promote', at most $MaxPromoteReboots times.
    # After that the error is fatal and in the log; the DC02 barrier in the deployment reports it.
    param([Parameter(Mandatory)][string] $Reason)
    $attempt = 1
    if (Test-Path -Path $PromoteAttemptFile) {
        $attempt = [int](Get-Content -Path $PromoteAttemptFile -Raw) + 1
    }
    if ($attempt -gt $MaxPromoteReboots) {
        throw "Promotion not possible after $MaxPromoteReboots restarts: $Reason"
    }
    Set-Content -Path $PromoteAttemptFile -Value $attempt -Encoding ASCII
    Save-PromotionSecret
    Register-PhaseTask -Name $PromoteTaskName -TargetPhase Promote
    Write-LabLog "$Reason Promotion after the restart (restart $attempt of $MaxPromoteReboots), restart in 60 seconds."
    & shutdown.exe /r /t 60 /c 'ExchangeLab: restart before the DC promotion' /d p:4:2 | Out-Null
}

function Invoke-PromotionOrReboot {
    try {
        Invoke-Promotion
    }
    catch {
        if ((Get-CimInstance -ClassName Win32_ComputerSystem).DomainRole -ge 4) { throw }
        Request-PromotionAfterReboot -Reason "Promotion not possible ($($_.Exception.Message))."
    }
}

function Invoke-InstallPhase {
    $system = Get-CimInstance -ClassName Win32_ComputerSystem
    if ($system.DomainRole -ge 4) {
        # Repeated deployment over a lab with a different domain (e.g. <k>.intern before 2026-12-03): stop at once with a clear
        # message instead of later at the domain join of the other VMs.
        if ($system.Domain -ne $DomainName) {
            throw "Server is already a domain controller of $($system.Domain), the template expects $DomainName. The lab cannot be converted: delete the resources of the group and deploy again."
        }
        Write-LabLog 'Server is already a domain controller, nothing to do.'
        return
    }
    if (Get-ScheduledTask -TaskName $PromoteTaskName -ErrorAction SilentlyContinue) {
        Write-LabLog 'Promotion after restart is already scheduled, nothing to do.'
        return
    }

    if (-not $SafeModePasswordB64) {
        throw 'SafeModePasswordB64 missing.'
    }
    if ($Mode -eq 'Replica') {
        foreach ($name in 'AdminUser', 'AdminPasswordB64', 'FirstDcIp') {
            if (-not (Get-Variable -Name $name -ValueOnly)) {
                throw "Parameter $name missing (mode Replica)."
            }
        }
    }

    Initialize-DataDisk -DriveLetter 'F' -FileSystem NTFS -Label 'ADDS'
    Initialize-RegionalSetting

    Write-LabLog 'Installing AD DS and DNS.'
    Invoke-WithRetry -Activity 'Install AD DS and DNS' -Attempts 3 -DelaySeconds 120 -ScriptBlock {
        $feature = Install-WindowsFeature -Name AD-Domain-Services, DNS -IncludeManagementTools
        if (-not $feature.Success) {
            throw "Installation of AD Domain Services/DNS failed (exit code $($feature.ExitCode))."
        }
    }

    # Windows servicing after the first start (CbsTask, LanguageFeaturesOnDemand) schedules a restart after
    # about 12-16 minutes. After that dcpromo refuses the promotion ("Role change is in
    # progress or this computer needs to be restarted"), even with -SkipPreChecks. Depending on the timing this
    # hits the first or the additional DC (shown in a test deployment). In that case restart first
    # and promote with a startup task. The Run Command still reports success: all following steps
    # wait anyway with Wait-DomainController or the DC02 barrier until the DC is really ready.
    # The same applies to a failed promotion attempt (e.g. initial replication, RPC).
    Invoke-PromotionOrReboot
}

function Invoke-PromotePhase {
    try {
        if ((Get-CimInstance -ClassName Win32_ComputerSystem).DomainRole -ge 4) {
            Remove-Item -Path $SecretFile -Force -ErrorAction SilentlyContinue
            Unregister-ScheduledTask -TaskName $PromoteTaskName -Confirm:$false -ErrorAction SilentlyContinue
            if (-not (Test-Path -Path $MarkerFile) -and -not (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)) {
                # The last attempt reported errors, but the promotion took effect after all.
                Write-LabLog 'Server is already a domain controller, setup as in phase PostReboot.'
                Invoke-PostRebootPhase
                return
            }
            Write-LabLog 'Server is already a domain controller, nothing to do.'
            return
        }
        $secret = Get-PromotionSecret
        $script:SafeModePasswordB64 = $secret.SafeModePasswordB64
        $script:AdminPasswordB64 = $secret.AdminPasswordB64
        Remove-Item -Path $SecretFile -Force
        Unregister-ScheduledTask -TaskName $PromoteTaskName -Confirm:$false -ErrorAction SilentlyContinue

        # Startup tasks run early in the boot: first wait until the network or the first DC is reachable.
        if ($Mode -eq 'Replica') {
            $deadline = (Get-Date).AddMinutes(10)
            while (-not (Test-NetConnection -ComputerName $FirstDcIp -Port 389 -InformationLevel Quiet -WarningAction SilentlyContinue)) {
                if ((Get-Date) -gt $deadline) {
                    Request-PromotionAfterReboot -Reason "First DC $FirstDcIp not reachable by LDAP after 10 minutes."
                    return
                }
                Start-Sleep -Seconds 15
            }
        }
        else {
            Start-Sleep -Seconds 30
        }

        # A scheduled restart (Windows servicing) or a failed attempt leads to the next restart.
        Invoke-PromotionOrReboot
    }
    catch {
        # Without secret and task there is no endless loop; the error is in the log.
        Remove-Item -Path $SecretFile -Force -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $PromoteTaskName -Confirm:$false -ErrorAction SilentlyContinue
        throw
    }
}

function Invoke-Promotion {
    # Register the startup task first, then promote: this way PostReboot is sure to run after the restart.
    Register-PhaseTask -Name $TaskName -TargetPhase PostReboot

    $safeModePassword = ConvertTo-SecureString -String (ConvertFrom-Base64String $SafeModePasswordB64) -AsPlainText -Force
    Import-Module ADDSDeployment

    $commonParams = @{
        InstallDns                    = $true
        DatabasePath                  = 'F:\NTDS'
        LogPath                       = 'F:\NTDS'
        SysvolPath                    = 'F:\SYSVOL'
        SafeModeAdministratorPassword = $safeModePassword
        NoRebootOnCompletion          = $true
        Force                         = $true
        WarningAction                 = 'SilentlyContinue'
    }

    try {
        # Windows servicing can schedule the restart even after this phase has started (12-16 min after boot).
        if (Test-CbsRebootPending) {
            throw 'Windows servicing has scheduled a restart (CBS RebootPending).'
        }
        if ($Mode -eq 'Forest') {
            Write-LabLog "Creating forest $DomainName (NetBIOS $NetbiosName, functional level 2016)."
            $result = Install-ADDSForest @commonParams -DomainName $DomainName -DomainNetbiosName $NetbiosName -ForestMode 'WinThreshold' -DomainMode 'WinThreshold'
            # The first DC uses itself as DNS server.
            $dnsServers = @('127.0.0.1')
        }
        else {
            # UPN format: from a computer outside the domain NETBIOS\user fails.
            $adminPassword = ConvertTo-SecureString -String (ConvertFrom-Base64String $AdminPasswordB64) -AsPlainText -Force
            $credential = New-Object -TypeName System.Management.Automation.PSCredential -ArgumentList "$AdminUser@$DomainName", $adminPassword
            Write-LabLog "Promoting additional DC for $DomainName (source of the initial replication: $FirstDcIp)."
            $result = Install-ADDSDomainController @commonParams -DomainName $DomainName -Credential $credential
            # First DC first, own address only as second entry (Microsoft recommendation, otherwise slow start).
            $dnsServers = @($FirstDcIp, '127.0.0.1')
        }
        if ($result.Status -ne 'Success') {
            throw "Promotion ($Mode) reports status '$($result.Status)': $($result.Message)"
        }
    }
    catch {
        # Without a promotion PostReboot must not run after the next start (it would wait 30 min for AD).
        if ((Get-CimInstance -ClassName Win32_ComputerSystem).DomainRole -lt 4) {
            Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
        }
        throw
    }

    $adapter = Get-NetAdapter | Where-Object Status -EQ 'Up' | Select-Object -First 1
    Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses $dnsServers
    Write-LabLog "DNS client of adapter $($adapter.Name) points to $($dnsServers -join ', ')."

    Write-LabLog "Promotion ($Mode) finished. Restart in 120 seconds."
    & shutdown.exe /r /t 120 /c 'ExchangeLab: restart after DC promotion' /d p:4:2 | Out-Null
}

function Invoke-PostRebootPhase {
    $deadline = (Get-Date).AddMinutes(30)
    while ($true) {
        try {
            if ((Get-Service -Name NTDS).Status -eq 'Running' -and (Get-Service -Name DNS).Status -eq 'Running') {
                Import-Module ActiveDirectory
                Get-ADDomain -Identity $DomainName | Out-Null
                # A new replica DC waits for the initial AD synchronization after the first start.
                # Until then the service runs, but the DNS cmdlets report "Failed to get information for server".
                Get-DnsServerForwarder -ErrorAction Stop | Out-Null
                break
            }
        }
        catch {
            Write-LabLog "AD/DNS not ready yet: $($_.Exception.Message)"
        }
        if ((Get-Date) -gt $deadline) {
            throw 'AD DS/DNS not ready after 30 minutes.'
        }
        Start-Sleep -Seconds 20
    }
    Write-LabLog 'AD DS and DNS are running.'

    # After a restart a DC otherwise waits for the initial synchronization with a partner before DNS answers
    # (event 4013). If both DCs restart at the same time (update run), DNS then hangs for minutes.
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\NTDS\Parameters' -Name 'Repl Perform Initial Synchronizations' -Value 0 -Type DWord
    Write-LabLog 'Initial synchronization after start turned off (Repl Perform Initial Synchronizations = 0).'

    # All steps are idempotent. If they stay unsuccessful for 30 minutes, the phase ends with ERROR; the startup task
    # then stays registered and tries again at the next start.
    Invoke-WithRetry -Activity 'DNS setup' -Attempts 30 -DelaySeconds 60 -ScriptBlock { Initialize-DcDnsSetting }

    Set-Content -Path $MarkerFile -Value (Get-Date -Format o) -Encoding ASCII
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Write-LabLog 'Domain controller set up, startup task removed.'
}

function Initialize-DcDnsSetting {
    # Forwarders are stored per DNS server and not replicated, so set them on every DC.
    Set-DnsServerForwarder -IPAddress '168.63.129.16'
    Write-LabLog 'DNS forwarder 168.63.129.16 (Azure DNS) set.'

    # Only the first DC creates the AD-integrated zones, further DCs get them by replication.
    if ($Mode -eq 'Forest') {
        # Before the DNS registration and before the domain join of the Exchange VM, so that PTR records are created dynamically.
        Add-ReverseLookupZone -IpAddress $ExchangeIp
        # Before the DNS registration, so that the site-specific SRV records are created under the new name right away.
        Initialize-LabSite -IpAddress $ExchangeIp
    }

    & ipconfig.exe /registerdns | Out-Null
    & nltest.exe /dsregdns | Out-Null
    Write-LabLog 'DNS registration of the DC triggered.'

    if ($Mode -eq 'Forest') {
        if (-not (Get-DnsServerZone -Name $PublicDomainName -ErrorAction SilentlyContinue)) {
            Add-DnsServerPrimaryZone -Name $PublicDomainName -ReplicationScope Domain
            Write-LabLog "Split DNS zone $PublicDomainName created."
        }
        Add-SplitDnsRecord -Zone $PublicDomainName -Name 'mail' -Type A -Value $ExchangeIp
        Add-SplitDnsRecord -Zone $PublicDomainName -Name 'autodiscover' -Type CNAME -Value "mail.$PublicDomainName."
        Add-SplitDnsRecord -Zone $PublicDomainName -Name '.' -Type MX -Value "mail.$PublicDomainName."
    }
}

try {
    Write-LabLog "Start (Domain $DomainName)."
    switch ($Phase) {
        'Install' { Invoke-InstallPhase }
        'Promote' { Invoke-PromotePhase }
        'PostReboot' { Invoke-PostRebootPhase }
    }
    Write-LabLog 'Finished without errors.'
    exit 0
}
catch {
    Write-LabLog "ERROR: $($_.Exception.Message)"
    Write-LabLog $_.ScriptStackTrace
    exit 1
}

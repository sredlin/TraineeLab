<#
.SYNOPSIS
    Sets up the file server of the lab (shares, AGDLP permissions, home folders, legacy issues).

.DESCRIPTION
    Phase 'Prepare' (Azure Managed Run Command as LocalSystem, before the domain join, in parallel to the DC setup):
      - stores FileServer.psd1 and LabUsers.psd1 in C:\ExchangeLab\Scripts (also for the generator)
      - data disk F: (NTFS, label from FileServer.psd1)
      - regional settings of the lab language (locale, German keyboard)
      - folder structure under F:\Shares, at first only for administrators and SYSTEM
      No role installation: Windows servicing after the first start schedules a restart after 12-16 minutes
      (shown in a test deployment), which happens only after the restart of the join.

    Phase 'Complete' (Run Command after the domain join):
      - waits for the domain join
      - roles File Server and File Server Resource Manager (FSRM), RSAT for AD, DNS and FSRM
      - firewall group File and Printer Sharing (by resource ID, independent of the language)
      - waits for the lab users (created by the Exchange installation)
      - own PTR record, in case the Exchange installation finished before the join
      - global groups GG-* with members and domain local groups DL-FS-<area>-M/-R (AGDLP)
      - NTFS permissions by SID, SMB shares with access-based enumeration (ABE)
      - home folders Home\<user> with owner and the AD attributes HomeDrive/HomeDirectory
      - deliberate legacy issues from FileServer.psd1 (for trainees to find, assess and fix)
      - one-time update task (Update-LabServer.ps1) and Lab-Info.txt on the public desktop
      - optional task TraineeLab-FileServerResize: shrinks the VM after the sample documents and updates
        to FinalVmSize (Resize-FileServer.ps1, managed identity of the VM)

    The script is idempotent and deliberately contains only ASCII characters (Windows PowerShell 5.1).
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', 'AdminPasswordB64', Justification = 'Run Command passes parameters only as strings; the value is Base64 and comes from protectedParameters.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'The password comes as a protectedParameter and is used only locally for AD calls.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingUsernameAndPasswordParams', '', Justification = 'Run Command cannot pass a PSCredential.')]
[CmdletBinding()]
param(
    [ValidateSet('Prepare', 'Complete')]
    [string] $Phase = 'Prepare',

    # Language of the lab data: locale of the VM (de = de-DE, en = en-GB with German keyboard) and Lab-Info.
    [ValidateSet('de', 'en')]
    [string] $LabLanguage = 'de',

    # Phase 'Prepare' only:
    [string] $LabUsersB64,
    [string] $FileServerB64,

    # Phase 'Complete' only:
    [string] $DomainName,
    [string] $NetbiosName,
    [string] $AdminUser,
    [string] $AdminPasswordB64,
    [string] $DcComputerName,
    [string] $CompanyOu,
    [string] $UpdateScriptB64,

    # Optional: permanent size of the VM after the sample documents (empty = size stays).
    [string] $FinalVmSize = '',
    [string] $ResizeScriptB64 = '',
    [string] $WaitForSampleDocuments = 'true',

    [int] $UserWaitMinutes = 90
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$LabRoot = 'C:\ExchangeLab'
$LogDir = Join-Path $LabRoot 'Logs'
$ScriptDir = Join-Path $LabRoot 'Scripts'
$LabUsersFile = Join-Path $ScriptDir 'LabUsers.psd1'
$FileServerFile = Join-Path $ScriptDir 'FileServer.psd1'
$SampleStatusFile = Join-Path $LabRoot 'sample-documents.json'
$HomeOwnerMarker = Join-Path $LabRoot 'fs-home-owner.done'
$CompleteMarker = Join-Path $LabRoot 'fs-complete.done'
$UpdateTaskName = 'ExchangeLab-InitialUpdates'
$ResizeTaskName = 'TraineeLab-FileServerResize'

# Well-known SIDs (independent of the language).
$SidAdministrators = 'S-1-5-32-544'
$SidSystem = 'S-1-5-18'
$SidEveryone = 'S-1-1-0'
$SidAuthenticatedUsers = 'S-1-5-11'

New-Item -Path $LogDir, $ScriptDir -ItemType Directory -Force | Out-Null
$LogFile = Join-Path $LogDir "Initialize-FileServer-$Phase.log"

function Write-LabLog {
    param([Parameter(Mandatory)][string] $Message)
    $line = '{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}' -f (Get-Date), $Phase, $Message
    Add-Content -Path $LogFile -Value $line
    Write-Information -MessageData $line -InformationAction Continue
}

function ConvertFrom-Base64String {
    param([Parameter(Mandatory)][string] $Value)
    # loadFileAsBase64 returns the file including the BOM, the character U+FEFF must not end up in the content.
    [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Value)).TrimStart([char]0xFEFF)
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

function Invoke-IcaclsCommand {
    # Exit 1332 (ERROR_NONE_MAPPED): the SID of a group just created on DC01 has not yet replicated to the DC the
    # file server asks (e.g. DC02). Then wait and repeat (test deployment 2026-11-26).
    # AllowFileErrors: with /T /C (recursive ownership) errors on single files are acceptable, e.g. because the generator
    # renames files in parallel; they are logged. With /C icacls still ends with exit 0, only the
    # summary names the errors (second number, in every language). Without /C language-neutral by the exit code
    # (2/3 file/path missing, 5 access denied, 32 file in use).
    param([Parameter(Mandatory)][string[]] $Arguments, [switch] $AllowFileErrors)
    for ($attempt = 1; ; $attempt++) {
        $result = Invoke-NativeCommand -FilePath 'icacls.exe' -ArgumentList $Arguments -NoThrow
        if ($result.ExitCode -eq 0) {
            $summaryLine = "$($result.StdOut | Select-Object -Last 1)"
            $summary = [regex]::Matches($summaryLine, '\d+')
            if ($AllowFileErrors -and $summary.Count -ge 2 -and [int]$summary[1].Value -gt 0) {
                Write-LabLog "icacls $($Arguments[0]): $($summary[1].Value) file(s) not processed ($summaryLine)."
            }
            return
        }
        $text = $result.Output -join ' '
        $unmapped = $result.ExitCode -eq 1332 -or $text -match 'No mapping between account names'
        $fileErrors = @(2, 3, 5, 32) -contains $result.ExitCode -or $text -match 'Failed processing [1-9]'
        if (-not $unmapped -and $AllowFileErrors -and $fileErrors) {
            Write-LabLog "icacls $($Arguments[0]): some files not processed ($(($result.Output | Select-Object -Last 1)))."
            return
        }
        if (-not $unmapped -or $attempt -ge 20) {
            throw "icacls $($Arguments -join ' ') exited with $($result.ExitCode): $text"
        }
        Write-LabLog "SID not resolvable yet (replication), next attempt in 15 seconds ($attempt/20)."
        Start-Sleep -Seconds 15
    }
}

function Get-LocalizedAccountName {
    param([Parameter(Mandatory)][string] $Sid)
    (New-Object -TypeName System.Security.Principal.SecurityIdentifier -ArgumentList $Sid).Translate([System.Security.Principal.NTAccount]).Value
}

function Get-SharePath {
    param([Parameter(Mandatory)][hashtable] $Config, [Parameter(Mandatory)][string] $RelativePath)
    Join-Path $Config.Root $RelativePath
}

#region Phase Prepare

function Initialize-DataDisk {
    param(
        [Parameter(Mandatory)][string] $DriveLetter,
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

    Write-LabLog "Initializing disk $($disk.Number) as ${DriveLetter}: (NTFS, label $Label)."
    Initialize-Disk -Number $disk.Number -PartitionStyle GPT
    New-Partition -DiskNumber $disk.Number -UseMaximumSize -DriveLetter $DriveLetter | Out-Null
    Format-Volume -DriveLetter $DriveLetter -FileSystem NTFS -NewFileSystemLabel $Label -Confirm:$false | Out-Null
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

function Initialize-ShareFolder {
    param([Parameter(Mandatory)][hashtable] $Config)

    New-Item -Path $Config.Root -ItemType Directory -Force | Out-Null
    # Until phase Complete only administrators and SYSTEM, the permissions of the departments follow after the join.
    Invoke-IcaclsCommand -Arguments @($Config.Root, '/inheritance:r', '/grant:r', "*${SidAdministrators}:(OI)(CI)F", "*${SidSystem}:(OI)(CI)F")
    foreach ($folder in $Config.Folders) {
        New-Item -Path (Get-SharePath -Config $Config -RelativePath $folder.Path) -ItemType Directory -Force | Out-Null
    }
    Write-LabLog "Folder structure under $($Config.Root) created ($($Config.Folders.Count) folders)."
}

function Invoke-PreparePhase {
    foreach ($name in 'LabUsersB64', 'FileServerB64') {
        if (-not (Get-Variable -Name $name -ValueOnly)) {
            throw "Parameter $name missing (phase Prepare)."
        }
    }
    Write-Utf8File -Path $LabUsersFile -Content (ConvertFrom-Base64String $LabUsersB64)
    Write-Utf8File -Path $FileServerFile -Content (ConvertFrom-Base64String $FileServerB64)
    $config = Import-PowerShellDataFile -Path $FileServerFile

    Initialize-DataDisk -DriveLetter $config.DriveLetter -Label $config.VolumeLabel
    Initialize-RegionalSetting
    Initialize-ShareFolder -Config $config
}

#endregion

#region Phase Complete

function Install-FileServerRole {
    $features = 'FS-FileServer', 'FS-Resource-Manager', 'RSAT-FSRM-Mgmt', 'RSAT-AD-PowerShell', 'RSAT-DNS-Server'
    $missing = @(Get-WindowsFeature -Name $features | Where-Object { -not $_.Installed } | ForEach-Object Name)
    if ($missing) {
        $result = Invoke-WithRetry -Activity 'Install-WindowsFeature' -ScriptBlock {
            Install-WindowsFeature -Name $missing
        }
        Write-LabLog "Installed: $($missing -join ', ') (restart needed: $($result.RestartNeeded))."
    }
    else {
        Write-LabLog 'Roles File Server, FSRM and RSAT are already installed.'
    }

    # Group "File and Printer Sharing" (FirewallAPI.dll,-28502), so that SMB is reachable in the VNet.
    Enable-NetFirewallRule -Group '@FirewallAPI.dll,-28502'
    Write-LabLog 'Firewall rules File and Printer Sharing enabled.'
}

function Register-FileServerPtrRecord {
    # The Exchange installation creates PTR records from the A records at its end. If the file server joins only
    # after that because of the sample data, its entry in the reverse zone is missing. Not fatal.
    $session = $null
    try {
        Import-Module -Name DnsServer
        $ip = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } | Select-Object -First 1).IPAddress
        $octets = $ip.Split('.')
        $zone = '{0}.{1}.{2}.in-addr.arpa' -f $octets[2], $octets[1], $octets[0]
        $session = New-CimSession -ComputerName $AdParams.Server -Credential $AdParams.Credential
        if (Get-DnsServerResourceRecord -CimSession $session -ZoneName $zone -Name $octets[3] -RRType Ptr -ErrorAction SilentlyContinue) {
            Write-LabLog "PTR record for $ip already exists."
            return
        }
        $fqdn = ('{0}.{1}.' -f $env:COMPUTERNAME, $DomainName).ToLowerInvariant()
        Add-DnsServerResourceRecordPtr -CimSession $session -ZoneName $zone -Name $octets[3] -PtrDomainName $fqdn
        Write-LabLog "PTR record $ip -> $fqdn created."
    }
    catch {
        Write-LabLog "WARNING: PTR record not created: $($_.Exception.Message)"
    }
    finally {
        if ($session) { Remove-CimSession -CimSession $session }
    }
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

function Wait-LabUser {
    # The Exchange installation creates the lab users at the start of its installation phase.
    param([Parameter(Mandatory)][string[]] $SamAccountName)

    # A DC that is temporarily unreachable (restart, load) does not count as an error, but as "keep waiting".
    $deadline = (Get-Date).AddMinutes($UserWaitMinutes)
    while ($true) {
        try {
            $missing = @($SamAccountName | Where-Object { -not (Get-ADUser -Filter "SamAccountName -eq '$_'" @AdParams) })
            if (-not $missing) {
                Write-LabLog "All $($SamAccountName.Count) lab users exist in AD."
                return
            }
            $state = "$($missing.Count) missing, e.g. $($missing[0])"
        }
        catch {
            $state = "DC not reachable: $($_.Exception.Message)"
        }
        if ((Get-Date) -gt $deadline) {
            throw "Lab users not present after $UserWaitMinutes minutes ($state)."
        }
        Write-LabLog "Waiting for the lab users ($state)."
        Start-Sleep -Seconds 60
    }
}

function Add-LabGroup {
    param(
        [Parameter(Mandatory)][string] $Name,
        [Parameter(Mandatory)][ValidateSet('Global', 'DomainLocal')][string] $Scope,
        [Parameter(Mandatory)][string] $Path,
        [Parameter(Mandatory)][string] $Description
    )
    $group = Get-ADGroup -Filter "Name -eq '$Name'" @AdParams
    if (-not $group) {
        New-ADGroup -Name $Name -SamAccountName $Name -GroupScope $Scope -GroupCategory Security -Path $Path -Description $Description @AdParams
        $group = Get-ADGroup -Identity $Name @AdParams
        Write-LabLog "Group $Name ($Scope) created."
    }
    return $group
}

function Add-LabGroupMember {
    param(
        [Parameter(Mandatory)] $Group,
        [object[]] $Member = @()
    )
    if (-not $Member) { return }
    $existing = @(Get-ADGroupMember -Identity $Group @AdParams | ForEach-Object { $_.SID.Value })
    $toAdd = @($Member | Where-Object { $existing -notcontains $_.SID.Value })
    if ($toAdd) {
        Add-ADGroupMember -Identity $Group -Members $toAdd @AdParams
        Write-LabLog "Group $($Group.Name): $($toAdd.Count) member(s) added."
    }
}

function Resolve-LabPrincipal {
    # Returns the AD object of a special principal (@DomainUsers), a lab group or a user.
    param([Parameter(Mandatory)][string] $Name)
    if ($Name -eq '@DomainUsers') {
        return Get-ADGroup -Identity "$($script:DomainSid)-513" @AdParams
    }
    if ($script:Groups.ContainsKey($Name)) {
        return $script:Groups[$Name]
    }
    return Get-ADUser -Identity $Name @AdParams
}

function Resolve-LabPrincipalSid {
    param([Parameter(Mandatory)][string] $Name)
    switch ($Name) {
        '@Everyone' { return $SidEveryone }
        '@AuthenticatedUsers' { return $SidAuthenticatedUsers }
        '@DomainUsers' { return "$($script:DomainSid)-513" }
    }
    return (Resolve-LabPrincipal -Name $Name).SID.Value
}

function Initialize-LabGroup {
    param([Parameter(Mandatory)][hashtable] $Config)

    $script:Groups = @{}
    foreach ($definition in $Config.GlobalGroups) {
        $group = Add-LabGroup -Name $definition.Name -Scope Global -Path "$($definition.OrganizationalUnit),$script:CompanyDn" -Description $definition.Description
        $script:Groups[$definition.Name] = $group
        Add-LabGroupMember -Group $group -Member @($definition.Members | Where-Object { $_ } | ForEach-Object { Get-ADUser -Identity $_ @AdParams })
    }

    $dlPath = "$($Config.DomainLocalGroupOrganizationalUnit),$script:CompanyDn"
    foreach ($folder in @($Config.Folders | Where-Object { $_.Stem })) {
        foreach ($variant in @(@{ Suffix = 'M'; Members = $folder.Modify }, @{ Suffix = 'R'; Members = $folder.Read })) {
            $name = 'DL-FS-{0}-{1}' -f $folder.Stem, $variant.Suffix
            $group = Add-LabGroup -Name $name -Scope DomainLocal -Path $dlPath -Description ($Config.DomainLocalGroupDescription[$variant.Suffix] -f $env:COMPUTERNAME, $folder.Path)
            $script:Groups[$name] = $group
            Add-LabGroupMember -Group $group -Member @($variant.Members | Where-Object { $_ } | ForEach-Object { Resolve-LabPrincipal -Name $_ })
        }
    }
}

function Initialize-FolderAcl {
    # Order from FileServer.psd1: parent folders first, so that the inheritance is right.
    param([Parameter(Mandatory)][hashtable] $Config)

    foreach ($folder in $Config.Folders) {
        $path = Get-SharePath -Config $Config -RelativePath $folder.Path
        New-Item -Path $path -ItemType Directory -Force | Out-Null
        $grants = @()
        if ($folder.Protected) {
            Invoke-IcaclsCommand -Arguments @($path, '/inheritance:r', '/grant:r', "*${SidAdministrators}:(OI)(CI)F", "*${SidSystem}:(OI)(CI)F")
        }
        foreach ($principal in @($folder.List | Where-Object { $_ })) {
            # This folder only: see the content, without inheritance into the subfolders.
            $grants += '*{0}:(RX)' -f (Resolve-LabPrincipalSid -Name $principal)
        }
        if ($folder.Stem) {
            $grants += '*{0}:(OI)(CI)M' -f $script:Groups["DL-FS-$($folder.Stem)-M"].SID.Value
            $grants += '*{0}:(OI)(CI)RX' -f $script:Groups["DL-FS-$($folder.Stem)-R"].SID.Value
        }
        if ($grants) {
            Invoke-IcaclsCommand -Arguments (@($path, '/grant:r') + $grants)
        }
        Write-LabLog "NTFS permissions for $($folder.Path) set."
    }
}

function Initialize-LabShare {
    param([Parameter(Mandatory)][hashtable] $Config)

    $administrators = Get-LocalizedAccountName -Sid $SidAdministrators
    $authenticatedUsers = Get-LocalizedAccountName -Sid $SidAuthenticatedUsers
    foreach ($share in $Config.Shares) {
        $path = Get-SharePath -Config $Config -RelativePath $share.Path
        if (-not (Get-SmbShare -Name $share.Name -ErrorAction SilentlyContinue)) {
            New-SmbShare -Name $share.Name -Path $path -Description $share.Description -FullAccess $administrators -ChangeAccess $authenticatedUsers -FolderEnumerationMode AccessBased | Out-Null
            Write-LabLog "Share \\$env:COMPUTERNAME\$($share.Name) -> $path created (ABE)."
        }
        else {
            Set-SmbShare -Name $share.Name -FolderEnumerationMode AccessBased -Description $share.Description -Force
            Grant-SmbShareAccess -Name $share.Name -AccountName $administrators -AccessRight Full -Force | Out-Null
            Grant-SmbShareAccess -Name $share.Name -AccountName $authenticatedUsers -AccessRight Change -Force | Out-Null
        }
    }
}

function Initialize-HomeFolder {
    param([Parameter(Mandatory)][hashtable] $Config, [Parameter(Mandatory)][hashtable] $LabData)

    $homeRoot = Get-SharePath -Config $Config -RelativePath $Config.HomeFolders.Path
    foreach ($user in $LabData.Users) {
        $sam = $user.SamAccountName
        $path = Join-Path $homeRoot $sam
        New-Item -Path $path -ItemType Directory -Force | Out-Null
        $sid = (Get-ADUser -Identity $sam @AdParams).SID.Value
        Invoke-IcaclsCommand -Arguments @($path, '/grant:r', "*${sid}:(OI)(CI)M")
        if (-not (Test-Path -Path $HomeOwnerMarker)) {
            # Owner = user, so that quotas and reports by owner are right. /C: continue on single errors.
            Invoke-IcaclsCommand -Arguments @($path, '/setowner', "*$sid", '/T', '/C', '/Q') -AllowFileErrors
        }
        $unc = '\\{0}\{1}\{2}' -f $env:COMPUTERNAME, $Config.HomeFolders.Share, $sam
        Set-ADUser -Identity $sam -HomeDrive $Config.HomeFolders.DriveLetter -HomeDirectory $unc @AdParams
    }
    Set-Content -Path $HomeOwnerMarker -Value (Get-Date -Format o) -Encoding ASCII
    Write-LabLog "Home folders for $($LabData.Users.Count) users set up ($($Config.HomeFolders.DriveLetter) = \\$env:COMPUTERNAME\$($Config.HomeFolders.Share)\<user>)."
}

function Enable-LabRecycleBin {
    # The deleted intern should be restorable from the AD Recycle Bin. The Exchange installation
    # enables the Recycle Bin as well, whoever comes first wins.
    try {
        $feature = Get-ADOptionalFeature -Identity 'Recycle Bin Feature' @AdParams
        if ($feature.EnabledScopes.Count -gt 0) { return }
        $forest = Get-ADForest @AdParams
        Enable-ADOptionalFeature -Identity 'Recycle Bin Feature' -Scope ForestOrConfigurationSet -Target $forest.Name -Confirm:$false @AdParams
        Write-LabLog 'AD Recycle Bin enabled.'
    }
    catch {
        Write-LabLog "WARNING: AD Recycle Bin not enabled: $($_.Exception.Message)"
    }
}

function Copy-SampleFile {
    # Copies some existing documents with their timestamps, e.g. into the home folder of the intern.
    param([Parameter(Mandatory)][string] $Source, [Parameter(Mandatory)][string] $Destination, [int] $Count = 12)
    New-Item -Path $Destination -ItemType Directory -Force | Out-Null
    $files = @(Get-ChildItem -Path $Source -File -Recurse -ErrorAction SilentlyContinue | Sort-Object FullName | Select-Object -First $Count)
    foreach ($file in $files) {
        $target = Join-Path $Destination $file.Name
        if (Test-Path -LiteralPath $target) { continue }
        Copy-Item -LiteralPath $file.FullName -Destination $target
        $copy = Get-Item -LiteralPath $target
        $copy.CreationTime = $file.CreationTime
        $copy.LastWriteTime = $file.LastWriteTime
        $copy.LastAccessTime = $file.LastAccessTime
    }
}

function Add-OrphanedSid {
    param([Parameter(Mandatory)][hashtable] $Config, [Parameter(Mandatory)][hashtable] $Item)

    $marker = Join-Path $LabRoot ('fs-orphan-{0}.done' -f $Item.SamAccountName)
    if (Test-Path -Path $marker) {
        Write-LabLog "Legacy issue orphaned SID ($($Item.SamAccountName)) already exists."
        return
    }
    $user = Get-ADUser -Filter "SamAccountName -eq '$($Item.SamAccountName)'" @AdParams
    if (-not $user) {
        New-ADUser -Name "$($Item.GivenName) $($Item.Surname)" -SamAccountName $Item.SamAccountName -GivenName $Item.GivenName -Surname $Item.Surname -DisplayName "$($Item.GivenName) $($Item.Surname)" -Description $Item.Description -Path "$($Item.OrganizationalUnit),$script:CompanyDn" -Enabled $false @AdParams
        $user = Get-ADUser -Identity $Item.SamAccountName @AdParams
    }
    $sid = $user.SID.Value

    foreach ($relative in $Item.Paths) {
        $path = Get-SharePath -Config $Config -RelativePath $relative
        if ($relative -like "$($Config.HomeFolders.Path)\*") {
            if ($Item.SampleSource) {
                Copy-SampleFile -Source (Get-SharePath -Config $Config -RelativePath $Item.SampleSource) -Destination (Join-Path $path $Item.DocumentsFolder)
            }
            Invoke-IcaclsCommand -Arguments @($path, '/setowner', "*$sid", '/T', '/C', '/Q') -AllowFileErrors
        }
        New-Item -Path $path -ItemType Directory -Force | Out-Null
        Invoke-IcaclsCommand -Arguments @($path, '/grant', "*${sid}:(OI)(CI)$($Item.Rights)")
    }

    Remove-ADUser -Identity $user -Confirm:$false @AdParams
    Set-Content -Path $marker -Value $sid -Encoding ASCII
    Write-LabLog "Legacy issue orphaned SID: $($Item.SamAccountName) ($sid) granted and deleted."
}

function Add-LegacyPermission {
    param([Parameter(Mandatory)][hashtable] $Config)

    foreach ($item in $Config.Legacy) {
        try {
            switch ($item.Type) {
                'UserAce' {
                    $path = Get-SharePath -Config $Config -RelativePath $item.Path
                    New-Item -Path $path -ItemType Directory -Force | Out-Null
                    Invoke-IcaclsCommand -Arguments @($path, '/grant', ('*{0}:(OI)(CI){1}' -f (Resolve-LabPrincipalSid -Name $item.Principal), $item.Rights))
                    Write-LabLog "Legacy issue direct user: $($item.Principal) on $($item.Path)."
                }
                'BrokenInheritance' {
                    $path = Get-SharePath -Config $Config -RelativePath $item.Path
                    New-Item -Path $path -ItemType Directory -Force | Out-Null
                    Invoke-IcaclsCommand -Arguments @($path, '/inheritance:d', '/grant', ('*{0}:(OI)(CI){1}' -f (Resolve-LabPrincipalSid -Name $item.Principal), $item.Rights))
                    Write-LabLog "Legacy issue broken inheritance: $($item.Path) with $($item.Principal)."
                }
                'OrphanedSid' {
                    Add-OrphanedSid -Config $Config -Item $item
                }
                'OwnerOnly' {
                    $marker = Join-Path $LabRoot 'fs-owneronly.done'
                    if (Test-Path -Path $marker) { break }
                    $path = Get-SharePath -Config $Config -RelativePath $item.Path
                    New-Item -Path $path -ItemType Directory -Force | Out-Null
                    $sid = Resolve-LabPrincipalSid -Name $item.Principal
                    Invoke-IcaclsCommand -Arguments @($path, '/setowner', "*$sid", '/T', '/C', '/Q') -AllowFileErrors
                    # SYSTEM stays (backup, repeated run), the administrators are missing.
                    Invoke-IcaclsCommand -Arguments @($path, '/inheritance:r', '/grant:r', "*${sid}:(OI)(CI)F", "*${SidSystem}:(OI)(CI)F")
                    Set-Content -Path $marker -Value (Get-Date -Format o) -Encoding ASCII
                    Write-LabLog "Legacy issue without administrators: $($item.Path) only for $($item.Principal)."
                }
                'EveryoneFull' {
                    $share = $Config.Shares | Where-Object Name -EQ $item.Share
                    $everyone = Get-LocalizedAccountName -Sid $SidEveryone
                    Grant-SmbShareAccess -Name $share.Name -AccountName $everyone -AccessRight Full -Force | Out-Null
                    Invoke-IcaclsCommand -Arguments @((Get-SharePath -Config $Config -RelativePath $share.Path), '/grant', "*${SidEveryone}:(OI)(CI)F")
                    Write-LabLog "Legacy issue Everyone full control: share and NTFS $($share.Name)."
                }
                default { throw "Unknown legacy issue type $($item.Type)." }
            }
        }
        catch {
            # Legacy issues are exercise material, an error must not make the file server unusable.
            Write-LabLog "WARNING: legacy issue $($item.Type) not set up: $($_.Exception.Message)"
        }
    }
}

function Register-LabUpdateTask {
    param(
        [Parameter(Mandatory)][string] $ScriptContent,
        [Parameter(Mandatory)][string] $TaskName
    )
    $scriptPath = Join-Path $ScriptDir 'Update-LabServer.ps1'
    Set-Content -Path $scriptPath -Value $ScriptContent -Encoding ASCII
    if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
        Write-LabLog "Update task $TaskName already exists."
        return
    }
    if (Test-Path -Path (Join-Path $LabRoot 'update-runs.txt')) {
        Write-LabLog 'Update run has already taken place, no new task.'
        return
    }
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$scriptPath`" -TaskName $TaskName"
    $trigger = New-ScheduledTaskTrigger -AtStartup
    $trigger.Delay = 'PT5M'
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 4) -StartWhenAvailable
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName $TaskName
    Write-LabLog "Update task $TaskName registered and started."
}

function Register-ResizeTask {
    # Shrinks the VM as soon as sample documents, setup and updates are finished (Resize-FileServer.ps1).
    if (-not $FinalVmSize -or -not $ResizeScriptB64) {
        Write-LabLog 'No permanent size given, the VM size stays.'
        return
    }
    $scriptPath = Join-Path $ScriptDir 'Resize-FileServer.ps1'
    Set-Content -Path $scriptPath -Value (ConvertFrom-Base64String $ResizeScriptB64) -Encoding ASCII
    $wait = if ($WaitForSampleDocuments -eq 'false') { '$false' } else { '$true' }
    $arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "& ''{0}'' -TargetSize {1} -WaitForSampleDocuments {2}"' -f $scriptPath, $FinalVmSize, $wait
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arguments
    $atStartup = New-ScheduledTaskTrigger -AtStartup
    $atStartup.Delay = 'PT10M'
    $repeat = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(15) -RepetitionInterval (New-TimeSpan -Minutes 15)
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 10) -StartWhenAvailable -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $ResizeTaskName -Action $action -Trigger @($atStartup, $repeat) -Principal $principal -Settings $settings -Force | Out-Null
    Write-LabLog "Task $ResizeTaskName registered: shrinking to $FinalVmSize after sample documents and updates."
}

# Lab-Info texts per language. The generator writes its status in English (running, continuing, done; Resize-FileServer.ps1 evaluates it).
$LabInfoText = @{
    de = @{
        NoStatus = 'keine (Generator nicht gelaufen)'; Status = '{0}: {1:N1} von {2} GB, {3} Dateien (Stand {4})'; StatusError = 'Status nicht lesbar: {0}'
        States = @{ 'running' = 'laeuft'; 'continuing' = 'wird im Hintergrund fortgesetzt'; 'done' = 'fertig' }; DataDrive = 'Datenlaufwerk'; Samples = 'Beispieldaten'; VmSize = 'VM-Groesse:    nach Beispieldaten und Updates automatisch {0} (Resize-FileServer.log)'
        Shares = 'FREIGABEN (zugriffsbasierte Aufzaehlung aktiv)'; Agdlp = 'BERECHTIGUNGEN NACH AGDLP'
        AgdlpLine = '  Benutzer -> globale Gruppe GG-* -> domaenenlokale Gruppe DL-FS-<Bereich>-M (Aendern) / -R (Lesen) -> NTFS'; Empty = '(leer)'
        Home = 'BASISORDNER: {0} = \\{1}\{2}\<Benutzer> (AD-Attribute HomeDrive/HomeDirectory)'
        Tail = @(
            'ROLLEN: Dateiserver, Ressourcen-Manager fuer Dateiserver (FSRM).'
            'Deduplizierung, Schattenkopien, Laufwerkszuordnung per GPO und DFS sind Uebungen.'
            'Einige Berechtigungen sind absichtlich falsch gesetzt (Altlasten fuer Uebungen).'
            ''
            'LOGS: C:\ExchangeLab\Logs (Initialize-FileServer-*.log, New-SampleDocuments.log)'
        )
    }
    en = @{
        NoStatus = 'none (generator has not run)'; Status = '{0}: {1:N1} of {2} GB, {3} files (as of {4})'; StatusError = 'status not readable: {0}'
        States = @{ 'continuing' = 'continuing in the background' }
        DataDrive = 'Data drive'; Samples = 'Sample data'; VmSize = 'VM size:      after sample data and updates automatically {0} (Resize-FileServer.log)'
        Shares = 'SHARES (access-based enumeration enabled)'; Agdlp = 'PERMISSIONS (AGDLP)'
        AgdlpLine = '  user -> global group GG-* -> domain local group DL-FS-<area>-M (modify) / -R (read) -> NTFS'; Empty = '(empty)'
        Home = 'HOME FOLDERS: {0} = \\{1}\{2}\<user> (AD attributes HomeDrive/HomeDirectory)'
        Tail = @(
            'ROLES: File Server, File Server Resource Manager (FSRM).'
            'Deduplication, shadow copies, drive mapping by GPO and DFS are exercises.'
            'Some permissions are deliberately wrong (legacy issues for exercises).'
            ''
            'LOGS: C:\ExchangeLab\Logs (Initialize-FileServer-*.log, New-SampleDocuments.log)'
        )
    }
}[$LabLanguage]

function Get-SampleStatusText {
    if (-not (Test-Path -Path $SampleStatusFile)) {
        return $LabInfoText.NoStatus
    }
    try {
        $status = Get-Content -Path $SampleStatusFile -Raw | ConvertFrom-Json
        $state = if ($LabInfoText.States.ContainsKey([string]$status.State)) { $LabInfoText.States[[string]$status.State] } else { $status.State }
        return $LabInfoText.Status -f $state, $status.WrittenGB, $status.TargetGB, $status.Files, $status.Updated
    }
    catch {
        return $LabInfoText.StatusError -f $_.Exception.Message
    }
}

function Publish-FileServerDesktop {
    param([Parameter(Mandatory)][hashtable] $Config)

    try {
        $desktop = Join-Path $env:PUBLIC 'Desktop'
        $lines = @(
            "FILESERVER $env:COMPUTERNAME"
            ''
            '{0,-15}{1}' -f 'Domain:', "$DomainName (NetBIOS $NetbiosName)"
            '{0,-15}{1}' -f "$($LabInfoText.DataDrive):", $Config.Root
            '{0,-15}{1}' -f "$($LabInfoText.Samples):", (Get-SampleStatusText)
            $(if ($FinalVmSize) { $LabInfoText.VmSize -f $FinalVmSize } else { '' })
            ''
            $LabInfoText.Shares
        )
        foreach ($share in $Config.Shares) {
            $lines += '  {0,-40} {1}' -f "\\$env:COMPUTERNAME\$($share.Name)", $share.Description
        }
        $lines += ''
        $lines += $LabInfoText.Agdlp
        $lines += $LabInfoText.AgdlpLine
        foreach ($group in $Config.GlobalGroups) {
            $members = if ($group.Members) { $group.Members -join ', ' } else { $LabInfoText.Empty }
            $lines += '  {0,-24} {1}' -f $group.Name, $members
        }
        $lines += ''
        $lines += $LabInfoText.Home -f $Config.HomeFolders.DriveLetter, $env:COMPUTERNAME, $Config.HomeFolders.Share
        $lines += ''
        $lines += $LabInfoText.Tail
        Write-Utf8File -Path (Join-Path $desktop 'Lab-Info.txt') -Content ($lines -join "`r`n")
        Write-LabLog "Lab-Info stored on $desktop."
    }
    catch {
        Write-LabLog "WARNING: Lab-Info not stored: $($_.Exception.Message)"
    }
}

function Invoke-CompletePhase {
    foreach ($name in 'DomainName', 'NetbiosName', 'AdminUser', 'AdminPasswordB64', 'DcComputerName', 'CompanyOu', 'UpdateScriptB64') {
        if (-not (Get-Variable -Name $name -ValueOnly)) {
            throw "Parameter $name missing (phase Complete)."
        }
    }
    $config = Import-PowerShellDataFile -Path $FileServerFile
    $labData = Import-PowerShellDataFile -Path $LabUsersFile
    # In a repeated run (redeployment) the shrinking must not happen in the middle of the setup.
    Remove-Item -Path $CompleteMarker -Force -ErrorAction SilentlyContinue

    Wait-DomainJoinComplete
    Install-FileServerRole
    Import-Module -Name ActiveDirectory
    $password = ConvertTo-SecureString -String (ConvertFrom-Base64String $AdminPasswordB64) -AsPlainText -Force
    # All AD calls against the first DC, so that newly created objects are readable at once.
    $script:AdParams = @{
        Server     = "$DcComputerName.$DomainName"
        Credential = New-Object -TypeName System.Management.Automation.PSCredential -ArgumentList "$NetbiosName\$AdminUser", $password
    }
    $domain = Invoke-WithRetry -Activity 'Get-ADDomain' -Attempts 10 -DelaySeconds 30 -ScriptBlock { Get-ADDomain @AdParams }
    $script:DomainSid = $domain.DomainSID.Value
    $script:CompanyDn = "OU=$CompanyOu,$($domain.DistinguishedName)"

    Wait-LabUser -SamAccountName @($labData.Users | ForEach-Object SamAccountName)
    Register-FileServerPtrRecord
    # Idempotent; on transient AD errors (DC restart, load) the whole step is repeated.
    Invoke-WithRetry -Activity 'Groups (AGDLP)' -Attempts 3 -DelaySeconds 60 -ScriptBlock { Initialize-LabGroup -Config $config }
    Invoke-WithRetry -Activity 'NTFS permissions' -Attempts 3 -DelaySeconds 60 -ScriptBlock { Initialize-FolderAcl -Config $config }
    Invoke-WithRetry -Activity 'Shares' -Attempts 3 -DelaySeconds 60 -ScriptBlock { Initialize-LabShare -Config $config }
    Invoke-WithRetry -Activity 'Home folders' -Attempts 3 -DelaySeconds 60 -ScriptBlock { Initialize-HomeFolder -Config $config -LabData $labData }
    Enable-LabRecycleBin
    Add-LegacyPermission -Config $config
    Register-LabUpdateTask -ScriptContent (ConvertFrom-Base64String $UpdateScriptB64) -TaskName $UpdateTaskName
    Publish-FileServerDesktop -Config $config
    Set-Content -Path $CompleteMarker -Value (Get-Date -Format 's') -Encoding ASCII
    Register-ResizeTask
}

#endregion

try {
    Write-LabLog 'Start.'
    switch ($Phase) {
        'Prepare' { Invoke-PreparePhase }
        'Complete' { Invoke-CompletePhase }
    }
    Write-LabLog 'Finished without errors.'
    exit 0
}
catch {
    Write-LabLog "ERROR: $($_.Exception.Message)"
    Write-LabLog $_.ScriptStackTrace
    exit 1
}

<#
.SYNOPSIS
    Sets up the Windows 11 client of the Exchange lab.

.DESCRIPTION
    Phase 'Prepare' (Azure Managed Run Command as LocalSystem, before the domain join, in parallel to the DC setup):
      - active hours 06-23 by policy: Windows Update does not restart during the setup and
        during the day, restarts fall on the evening shutdown
      - BlockAADWorkplaceJoin: activating Office with the account from the Microsoft 365 demo tenant
        does not register the lab client in Entra ID
      - language by LabLanguage: de = language pack de-DE as display language, en = user interface en-US with
        formats en-GB; time zone, locale, German keyboard
      - Microsoft 365 Apps (de-de or en-gb, 64-bit, Monthly Enterprise Channel) with the Office Deployment Tool,
        without Access, Publisher, Teams, Skype/Lync, Groove and Bing
      - Devolutions Remote Desktop Manager Free with .NET Desktop Runtime 10, policies (no onboarding,
        no update or account notices), PowerShell 7 and the module Devolutions.PowerShell
      - winget packages (parameter WingetPackages, default VS Code) machine-wide in the latest version through the
        module Microsoft.WinGet.Client under PowerShell 7 (the winget CLI is not supported in the SYSTEM context).
        The task TraineeLab-WinGetUpdate keeps them up to date (at startup and daily at 12:00). By policy VS Code
        reports no updates, because lab users without admin rights cannot install them.

    Phase 'Complete' (Run Command after the domain join):
      - waits until the domain join and the secure channel are in place
      - Domain Users into the local group Remote Desktop Users (by SID, independent of the language)
      - shared RDM data source (XML) with RDP connections to all lab servers and the domain admin
        credentials; Active Setup adds it as a workspace at the first sign-in of every user.
        RDM encrypts passwords with a built-in key: every user of the client can read the
        admin password (a deliberate decision for convenience in the lab).
        Plus web entries OWA and ECP without credentials, they open in the default browser.
      - Lab-Info.txt and OWA shortcut on the public desktop

    Errors with the language pack, Office, Remote Desktop Manager and winget packages are not fatal: the lab stays
    usable, the log names the cause.
    The script is idempotent and deliberately contains only ASCII characters (Windows PowerShell 5.1).
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', 'AdminPasswordB64', Justification = 'Run Command passes parameters only as strings; the value is Base64 and comes from protectedParameters.')]
[CmdletBinding()]
param(
    [ValidateSet('Prepare', 'Complete')]
    [string] $Phase = 'Prepare',

    # Language of the lab data: de = language pack and formats de-DE, Office de-de; en = user interface en-US from the
    # image, formats en-GB, Office en-gb; German keyboard in both cases. Also determines the Lab-Info.
    [ValidateSet('de', 'en')]
    [string] $LabLanguage = 'de',

    # Phase 'Prepare' only:
    [ValidateSet('O365ProPlusRetail', 'O365BusinessRetail')]
    [string] $OfficeProductId = 'O365ProPlusRetail',

    [ValidateSet('Install', 'Skip')]
    [string] $RemoteDesktopManager = 'Install',

    # Comma-separated winget package IDs, installed machine-wide and kept up to date by a task.
    [string] $WingetPackages = '',

    # Phase 'Complete' only:
    [string] $DomainName,
    [string] $NetbiosName,
    [string] $PublicDomainName,
    [string] $AdminUser,
    [string] $AdminPasswordB64,
    [string] $DcComputerName,
    [string] $ExchangeComputerName,
    [string] $SecondDcComputerName = '',
    [string] $FileServerComputerName = ''
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$LabRoot = 'C:\ExchangeLab'
$LogDir = Join-Path $LabRoot 'Logs'
$InstallDir = Join-Path $LabRoot 'Install'
$OdtDir = Join-Path $InstallDir 'OfficeDeploymentTool'
$OutlookExe = Join-Path $env:ProgramFiles 'Microsoft Office\root\Office16\OUTLOOK.EXE'

# Office Deployment Tool, source: Microsoft Download Center (URL and SHA256 from the winget manifest
# Microsoft.OfficeDeploymentTool, file signed by Microsoft). When updating, change both together.
$OfficeDeploymentTool = @{
    Version = '16.0.20430.20146'
    Url     = 'https://download.microsoft.com/download/6c1eeb25-cf8b-41d9-8d0d-cc1dbc032140/officedeploymenttool_20430-20146.exe'
    Sha256  = 'af1594121ab610cd8abc3dd6ff0a504e0cbc6ce54372e5c3813926352d1179c6'
}

# Remote Desktop Manager and its prerequisites. When updating, change URL and hash together each time.
# .NET Desktop Runtime 10, source: Microsoft (URL and SHA512 from
# https://builds.dotnet.microsoft.com/dotnet/release-metadata/10.0/releases.json, Microsoft publishes only SHA512).
$DotNetDesktopRuntime = @{
    Version = '10.0.15'
    Url     = 'https://builds.dotnet.microsoft.com/dotnet/WindowsDesktop/10.0.15/windowsdesktop-runtime-10.0.15-win-x64.exe'
    Sha512  = 'f838960962172f1a769c49fa600e6f60f56f8d08a28e3cb878890ffc2e3a7a2e1b65697588e23efa767b8b8e8523ec01f55e875120507dde16d9a0869102dab3'
}

# Devolutions Remote Desktop Manager (Free uses the same MSI as the paid version), source: Devolutions CDN
# (URL and SHA256 from https://devolutions.net/productinfo.json, RDMWindows.Current, x64 MSI).
$RdmInstaller = @{
    Version = '2026.3.19.0'
    Url     = 'https://cdn.devolutions.net/download/Setup.RemoteDesktopManager.win-x64.2026.3.19.0.msi'
    Sha256  = 'F84774C4C66086620BC5611B9BEB82D1A1C44A43F02608D731AA0A5198F01FA0'
}

# PowerShell 7 LTS for the RDM module (Devolutions.PowerShell runs only under PowerShell 7.6), same pin as in
# Initialize-ExchangeServer.ps1. Source: GitHub release PowerShell/PowerShell (SHA256 from the release assets).
$PowerShell7 = @{
    Url       = 'https://github.com/PowerShell/PowerShell/releases/download/v7.6.9/PowerShell-7.6.9-win-x64.msi'
    Sha256    = '50d33c7494aaf82b987cfd4de3f232d04f91fdd4c0deeca8a669cced3e7cf8f9'
    Arguments = '/quiet /norestart ADD_PATH=1 DISABLE_TELEMETRY=1 USE_MU=0 ENABLE_MU=0'
}

# RDM PowerShell module from the PowerShell Gallery: creates the data source and connections without a user interface.
$RdmModule = @{
    Name    = 'Devolutions.PowerShell'
    Version = '2026.3.4'
}

# winget packages: module Microsoft.WinGet.Client in a fixed version (same pin as in Initialize-ExchangeServer.ps1),
# the packages themselves always in the latest version. Script and package list are in a
# folder that only SYSTEM and administrators may change (the task runs as SYSTEM).
$WinGetClientVersion = '1.29.380'
$WinGetDir = Join-Path $env:ProgramData 'TraineeLab\WinGet'
$WinGetToolFile = Join-Path $WinGetDir 'WinGetTool.ps1'
$WinGetIdFile = Join-Path $WinGetDir 'Packages.txt'
$WinGetUpdateTaskName = 'TraineeLab-WinGetUpdate'

# Language per lab language. English: user interface en-US stays (no language pack, faster), formats en-GB.
# Keyboard German in both cases, because the trainees sit at German keyboards.
$ClientLanguage = @{
    de = @{ LanguagePack = 'de-DE'; Culture = 'de-DE'; GeoId = 94; InputMethod = '0407:00000407'; Office = 'de-de'; SampleUser = 'mmustermann' }
    en = @{ LanguagePack = ''; Culture = 'en-GB'; GeoId = 242; InputMethod = '0809:00000407'; Office = 'en-gb'; SampleUser = 'fbloggs' }
}[$LabLanguage]

$RdmExe = Join-Path $env:ProgramFiles 'Devolutions\Remote Desktop Manager\RemoteDesktopManager.exe'
$PwshExe = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
$RdmPolicyKey = 'HKLM:\SOFTWARE\Policies\Devolutions\RemoteDesktopManager'
$RdmDataDir = Join-Path $env:ProgramData 'TraineeLab\RemoteDesktopManager'
$RdmWorkspaceFile = Join-Path $RdmDataDir 'Lab-Server.xml'
$RdmActiveSetupKey = 'HKLM:\SOFTWARE\Microsoft\Active Setup\Installed Components\TraineeLab-RemoteDesktopManager'

# Runs under PowerShell 7 as SYSTEM: creates the XML data source with the connections anew.
# Servers, web entries and password come by environment variable (not on the command line, Windows
# PowerShell 5.1 would lose the quotation marks in the JSON when calling pwsh). A faulty
# web entry reports WEBERROR, the RDP connections stay.
$RdmCreateWorkspaceScript = @'
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Import-Module -Name Devolutions.PowerShell
$path = $env:TRAINEELAB_RDM_FILE
if (Test-Path -Path $path) { Remove-Item -Path $path -Force }
$workspace = New-RDMDataSource -XML -Name 'Lab-Server' -Filename $path -Set
Set-RDMCurrentDataSource -ID $workspace.ID
$password = ConvertTo-SecureString -String $env:TRAINEELAB_RDM_PASSWORD -AsPlainText -Force
foreach ($server in ($env:TRAINEELAB_RDM_SERVERS | ConvertFrom-Json)) {
    $entry = New-RDMEntry -Name $server.Name -Host $server.Host -Type RDPConfigured
    $entry = $entry | Set-RDMEntryUsername -UserName $server.UserName -PassThru
    $entry = $entry | Set-RDMEntryDomain -Domain $server.Domain -PassThru
    $entry = $entry | Set-RDMEntryPassword -Password $password -PassThru
    Set-RDMEntry -InputObject $entry
}
foreach ($web in ($env:TRAINEELAB_RDM_WEB | ConvertFrom-Json)) {
    try {
        # Without credentials, external in the user's default browser.
        $entry = New-RDMEntry -Name $web.Name -Host $web.Url -Type WebBrowser
        $entry.WebBrowserUrl = $web.Url
        $entry.OpenEmbedded = $false
        Set-RDMEntry -InputObject $entry
    }
    catch {
        'WEBERROR|{0}: {1}' -f $web.Name, $_.Exception.Message
    }
}
'ENTRIES|' + ((Get-RDMEntry | ForEach-Object { $_.Name }) -join ',')
'@

# Runs by Active Setup once per user at sign-in (PowerShell 7, user context): adds the
# shared data source as the default workspace. Can be run again by hand.
$RdmRegisterWorkspaceScript = @'
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$logDir = Join-Path $env:LOCALAPPDATA 'TraineeLab'
New-Item -Path $logDir -ItemType Directory -Force | Out-Null
$log = Join-Path $logDir 'Register-LabWorkspace.log'
try {
    Import-Module -Name Devolutions.PowerShell
    $workspace = Get-RDMDataSource | Where-Object { $_.Name -eq 'Lab-Server' }
    if (-not $workspace) {
        $workspace = New-RDMDataSource -XML -Name 'Lab-Server' -Filename (Join-Path $PSScriptRoot 'Lab-Server.xml') -Set
    }
    Set-RDMCurrentDataSource -ID $workspace.ID
    $count = @(Get-RDMEntry).Count
    Add-Content -Path $log -Value ('{0:yyyy-MM-dd HH:mm:ss} Arbeitsbereich Lab-Server eingebunden, {1} Verbindungen.' -f (Get-Date), $count)
}
catch {
    Add-Content -Path $log -Value ('{0:yyyy-MM-dd HH:mm:ss} ERROR: {1}' -f (Get-Date), $_.Exception.Message)
    exit 1
}
'@

# Runs under PowerShell 7 as SYSTEM: installs the packages from IdFile machine-wide, with -Update it brings
# installed packages to the latest version (task TraineeLab-WinGetUpdate, output then in LogFile).
# Output for the caller: RESULT|<id>|<status>|<detail> and INFO|<text>.
$WinGetHelperScript = @'
param(
    [Parameter(Mandatory)][string] $IdFile,
    [Parameter(Mandatory)][string] $ModuleVersion,
    [switch] $Update,
    [string] $LogFile = ''
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$failed = 0

function Write-Log([string] $Message) {
    if ($LogFile) { Add-Content -Path $LogFile -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Message) }
}

function Write-Result([string] $Id, [string] $Status, [string] $Detail) {
    'RESULT|{0}|{1}|{2}' -f $Id, $Status, $Detail
    if ($Status -eq 'Ok') { Write-Log "${Id}: $Detail" }
    else {
        $script:failed++
        Write-Log "WARNING: $Id -> $Status ($Detail)"
    }
}

function Invoke-Package([string] $Id) {
    $installed = @(Get-WinGetPackage -Id $Id -MatchOption EqualsCaseInsensitive) | Select-Object -First 1
    if ($installed -and -not ($Update -and $installed.IsUpdateAvailable)) {
        Write-Result -Id $Id -Status 'Ok' -Detail "Version $($installed.InstalledVersion)"
        return
    }
    if ($installed) {
        $result = Update-WinGetPackage -Id $Id -Source winget -MatchOption EqualsCaseInsensitive -Mode Silent -Force
        $action = "updated from $($installed.InstalledVersion)"
    }
    else {
        $result = Install-WinGetPackage -Id $Id -Source winget -MatchOption EqualsCaseInsensitive -Mode Silent -Scope SystemOrUnknown -Force
        $action = 'installed'
    }
    Write-Result -Id $Id -Status $result.Status -Detail "$action, Installer-Code $($result.InstallerErrorCode)"
}

$ids = @(Get-Content -Path $IdFile | ForEach-Object { $_.Trim() } | Where-Object { $_ })
Write-Log ('Start, Pakete: {0}' -f ($ids -join ', '))
try {
    if (-not (Get-Module -ListAvailable -Name Microsoft.WinGet.Client | Where-Object { $_.Version -eq [version]$ModuleVersion })) {
        Install-PSResource -Name Microsoft.WinGet.Client -Version $ModuleVersion -Scope AllUsers -TrustRepository
    }
    Import-Module -Name Microsoft.WinGet.Client -RequiredVersion $ModuleVersion
}
catch {
    $message = "Module Microsoft.WinGet.Client $ModuleVersion not available: $($_.Exception.Message)"
    foreach ($id in $ids) { Write-Result -Id $id -Status 'Error' -Detail $message }
    exit 1
}

$repaired = $false
foreach ($id in $ids) {
    try {
        Invoke-Package -Id $id
        continue
    }
    catch { $message = $_.Exception.Message }
    if (-not $repaired) {
        # winget (App Installer) not usable for SYSTEM, e.g. on a fresh image: repair once.
        $repaired = $true
        "INFO|${id}: $message - starting Repair-WinGetPackageManager"
        Write-Log "${id}: $message - starting Repair-WinGetPackageManager"
        try {
            Repair-WinGetPackageManager -AllUsers -Force -Latest | Out-Null
            Invoke-Package -Id $id
            continue
        }
        catch { $message = $_.Exception.Message }
    }
    Write-Result -Id $id -Status 'Error' -Detail $message
}
if ($failed) { exit 1 }
'@

New-Item -Path $LogDir, $InstallDir -ItemType Directory -Force | Out-Null
$LogFile = Join-Path $LogDir "Initialize-LabClient-$Phase.log"

function Write-LabLog {
    param([Parameter(Mandatory)][string] $Message)
    $line = '{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}' -f (Get-Date), $Phase, $Message
    Add-Content -Path $LogFile -Value $line
    Write-Information -MessageData $line -InformationAction Continue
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
    # With BOM, so that editors and Windows PowerShell 5.1 read umlauts correctly.
    [IO.File]::WriteAllText($Path, $Content, (New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $true))
}

function Initialize-ReadOnlyFolderAcl {
    # Only SYSTEM and administrators change, users read: SYSTEM starts scripts from these folders. Without their own
    # ACL, folders e.g. under C:\ would inherit the modify right of authenticated users.
    param([Parameter(Mandatory)][string] $Path)
    $inherit = [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
    $acl = New-Object -TypeName System.Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    foreach ($entry in @(@('S-1-5-18', 'FullControl'), @('S-1-5-32-544', 'FullControl'), @('S-1-5-32-545', 'ReadAndExecute'))) {
        $sid = New-Object -TypeName System.Security.Principal.SecurityIdentifier -ArgumentList $entry[0]
        $acl.AddAccessRule((New-Object -TypeName System.Security.AccessControl.FileSystemAccessRule -ArgumentList $sid, $entry[1], $inherit, 'None', 'Allow'))
    }
    Set-Acl -Path $Path -AclObject $acl
}

#region Phase Prepare

function Initialize-ClientPolicy {
    # Policy "Turn off auto-restart for updates during active hours" (at most 18 hours).
    $updateKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    New-Item -Path $updateKey -Force | Out-Null
    Set-ItemProperty -Path $updateKey -Name 'SetActiveHours' -Value 1 -Type DWord
    Set-ItemProperty -Path $updateKey -Name 'ActiveHoursStart' -Value 6 -Type DWord
    Set-ItemProperty -Path $updateKey -Name 'ActiveHoursEnd' -Value 23 -Type DWord
    Write-LabLog 'Active hours 06-23 set, no update restarts during that time.'

    # Without this switch Office offers "Allow my organization to manage my device" at sign-in
    # and the lab client ends up in the company's Entra ID (and possibly Intune).
    $workplaceJoinKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WorkplaceJoin'
    New-Item -Path $workplaceJoinKey -Force | Out-Null
    Set-ItemProperty -Path $workplaceJoinKey -Name 'BlockAADWorkplaceJoin' -Value 1 -Type DWord
    Write-LabLog 'Entra registration of the client (workplace join) blocked.'
}

function Invoke-LanguageInstall {
    # Own process with a time limit: Install-Language downloads from the Store and can hang on disruptions.
    param([Parameter(Mandatory)][string] $Language, [int] $TimeoutMinutes = 35)
    $job = Start-Job -ScriptBlock {
        Install-Language -Language $using:Language -CopyToSettings -ErrorAction Stop | Out-Null
    }
    try {
        if (-not (Wait-Job -Job $job -Timeout ($TimeoutMinutes * 60))) {
            Stop-Job -Job $job
            throw "Install-Language $Language aborted after $TimeoutMinutes minutes."
        }
        Receive-Job -Job $job -ErrorAction Stop | Out-Null
        if ($job.State -ne 'Completed') {
            throw "Install-Language $Language ended with state $($job.State)."
        }
    }
    finally {
        Remove-Job -Job $job -Force
    }
}

function Initialize-ClientLanguage {
    Set-TimeZone -Id 'W. Europe Standard Time'
    if ($ClientLanguage.LanguagePack) {
        $pack = $ClientLanguage.LanguagePack
        try {
            if ((Get-InstalledLanguage -Language $pack -ErrorAction SilentlyContinue)) {
                Write-LabLog "Language pack $pack already installed."
            }
            else {
                Write-LabLog "Installing language pack $pack (takes a few minutes)."
                Invoke-WithRetry -Activity "Install-Language $pack" -Attempts 2 -DelaySeconds 60 -ScriptBlock {
                    Invoke-LanguageInstall -Language $pack
                }
            }
            Set-SystemPreferredUILanguage -Language $pack
            Write-LabLog "Display language $pack set, active after the restart at the domain join."
        }
        catch {
            Write-LabLog "WARNING: language pack $pack not installed, the user interface stays English: $($_.Exception.Message)"
        }
    }
    else {
        Write-LabLog 'No language pack needed, the user interface stays English (image).'
    }

    Set-WinSystemLocale -SystemLocale $ClientLanguage.Culture
    Set-WinHomeLocation -GeoId $ClientLanguage.GeoId
    Set-Culture -CultureInfo $ClientLanguage.Culture
    $languageList = New-WinUserLanguageList -Language $ClientLanguage.Culture
    $languageList[0].InputMethodTips.Clear()
    $languageList[0].InputMethodTips.Add($ClientLanguage.InputMethod)
    Set-WinUserLanguageList -LanguageList $languageList -Force
    if (Get-Command -Name Copy-UserInternationalSettingsToSystem -ErrorAction SilentlyContinue) {
        Copy-UserInternationalSettingsToSystem -WelcomeScreen $true -NewUser $true
    }
    Write-LabLog "Regional settings $($ClientLanguage.Culture) set (keyboard $($ClientLanguage.InputMethod))."
}

function Install-OfficeApp {
    if (Test-Path -Path $OutlookExe) {
        Write-LabLog "Microsoft 365 Apps already installed ($OutlookExe)."
        return
    }

    try {
        $odtExe = Join-Path $InstallDir ('officedeploymenttool_{0}.exe' -f $OfficeDeploymentTool.Version)
        Invoke-WithRetry -Activity 'Download Office Deployment Tool' -ScriptBlock {
            Invoke-WebRequest -Uri $OfficeDeploymentTool.Url -OutFile $odtExe -UseBasicParsing
        }
        $hash = (Get-FileHash -Path $odtExe -Algorithm SHA256).Hash
        if ($hash -ne $OfficeDeploymentTool.Sha256) {
            Remove-Item -Path $odtExe -Force
            throw "SHA256 of the Office Deployment Tool does not match (expected $($OfficeDeploymentTool.Sha256), got $hash)."
        }

        New-Item -Path $OdtDir -ItemType Directory -Force | Out-Null
        $extract = Start-Process -FilePath $odtExe -ArgumentList '/quiet', "/extract:`"$OdtDir`"" -Wait -PassThru
        if ($extract.ExitCode -ne 0) {
            throw "Extracting the Office Deployment Tool ended with exit code $($extract.ExitCode)."
        }

        $configuration = @(
            '<Configuration>'
            '  <Add OfficeClientEdition="64" Channel="MonthlyEnterprise">'
            ('    <Product ID="{0}">' -f $OfficeProductId)
            ('      <Language ID="{0}" />' -f $ClientLanguage.Office)
            '      <ExcludeApp ID="Access" />'
            '      <ExcludeApp ID="Bing" />'
            '      <ExcludeApp ID="Groove" />'
            '      <ExcludeApp ID="Lync" />'
            '      <ExcludeApp ID="Publisher" />'
            '      <ExcludeApp ID="Teams" />'
            '    </Product>'
            '  </Add>'
            '  <Property Name="SharedComputerLicensing" Value="0" />'
            '  <Property Name="FORCEAPPSHUTDOWN" Value="TRUE" />'
            '  <Updates Enabled="TRUE" />'
            '  <RemoveMSI />'
            '  <Display Level="None" AcceptEULA="TRUE" />'
            '</Configuration>'
        ) -join "`r`n"
        $configFile = Join-Path $OdtDir 'LabConfiguration.xml'
        Set-Content -Path $configFile -Value $configuration -Encoding UTF8

        Write-LabLog "Installing Microsoft 365 Apps ($OfficeProductId, $($ClientLanguage.Office), Monthly Enterprise Channel)."
        # At most 60 minutes; a setup that fails quickly (e.g. download from the CDN) is repeated once.
        $deadline = (Get-Date).AddMinutes(60)
        for ($attempt = 1; ; $attempt++) {
            $setup = Start-Process -FilePath (Join-Path $OdtDir 'setup.exe') -ArgumentList '/configure', "`"$configFile`"" -PassThru
            $null = $setup.Handle
            $remaining = [int][Math]::Max(0, ($deadline - (Get-Date)).TotalMilliseconds)
            if (-not $setup.WaitForExit($remaining)) {
                throw 'Office setup not finished after 60 minutes. Details: C:\Windows\Temp\*.log'
            }
            if ($setup.ExitCode -eq 0 -and (Test-Path -Path $OutlookExe)) { break }
            if ($attempt -ge 2 -or (Get-Date) -gt $deadline.AddMinutes(-20)) {
                throw "Office setup ended with exit code $($setup.ExitCode), Outlook not found. Details: C:\Windows\Temp\*.log"
            }
            Write-LabLog "Office setup ended with exit code $($setup.ExitCode), second attempt in 2 minutes."
            Start-Sleep -Seconds 120
        }
        Remove-Item -Path (Join-Path $LabRoot 'office-failed.txt') -Force -ErrorAction SilentlyContinue
        Write-LabLog 'Microsoft 365 Apps installed.'
    }
    catch {
        Write-LabLog "WARNING: Microsoft 365 Apps not installed: $($_.Exception.Message)"
        Set-Content -Path (Join-Path $LabRoot 'office-failed.txt') -Value $_.Exception.Message -Encoding ASCII
    }
}

function Save-VerifiedDownload {
    # Downloads a file and checks the hash. On mismatch the file is deleted and the run stops.
    param(
        [Parameter(Mandatory)][string] $Url,
        [Parameter(Mandatory)][string] $Hash,
        [ValidateSet('SHA256', 'SHA512')][string] $Algorithm = 'SHA256'
    )
    $target = Join-Path $InstallDir (Split-Path -Path $Url -Leaf)
    if ((Test-Path -Path $target) -and (Get-FileHash -Path $target -Algorithm $Algorithm).Hash -eq $Hash) {
        return $target
    }
    Invoke-WithRetry -Activity "Download $(Split-Path -Path $Url -Leaf)" -ScriptBlock {
        Invoke-WebRequest -Uri $Url -OutFile $target -UseBasicParsing
    }
    $actual = (Get-FileHash -Path $target -Algorithm $Algorithm).Hash
    if ($actual -ne $Hash) {
        Remove-Item -Path $target -Force -ErrorAction SilentlyContinue
        throw "$Algorithm of $(Split-Path -Path $Url -Leaf) does not match (expected $Hash, got $actual)."
    }
    return $target
}

function Install-Msi {
    param([Parameter(Mandatory)][string] $Path, [string] $Arguments = '/qn /norestart', [Parameter(Mandatory)][string] $Name)
    $msiLog = Join-Path $LogDir ('{0}-msi.log' -f $Name)
    $process = Start-Process -FilePath 'msiexec.exe' -ArgumentList "/i `"$Path`" $Arguments /l*v `"$msiLog`"" -Wait -PassThru
    if ($process.ExitCode -notin 0, 1638, 3010) {
        throw "Installation of $Name ended with exit code $($process.ExitCode), details: $msiLog"
    }
    Write-LabLog "$Name installed (exit code $($process.ExitCode))."
}

function Install-DotNetDesktopRuntime {
    $runtimeDir = Join-Path $env:ProgramFiles ('dotnet\shared\Microsoft.WindowsDesktop.App\{0}' -f $DotNetDesktopRuntime.Version)
    if (Test-Path -Path $runtimeDir) {
        Write-LabLog ".NET Desktop Runtime $($DotNetDesktopRuntime.Version) already installed."
        return
    }
    $installer = Save-VerifiedDownload -Url $DotNetDesktopRuntime.Url -Hash $DotNetDesktopRuntime.Sha512 -Algorithm SHA512
    $runtimeLog = Join-Path $LogDir 'dotnet-desktop-runtime.log'
    $process = Start-Process -FilePath $installer -ArgumentList '/install', '/quiet', '/norestart', '/log', "`"$runtimeLog`"" -Wait -PassThru
    if ($process.ExitCode -notin 0, 1638, 3010) {
        throw ".NET Desktop Runtime ended with exit code $($process.ExitCode), details: $runtimeLog"
    }
    Write-LabLog ".NET Desktop Runtime $($DotNetDesktopRuntime.Version) installed (exit code $($process.ExitCode))."
}

function Initialize-RdmPolicy {
    # No onboarding assistant, no update, feedback and account notices: lab users have no admin rights,
    # the repository maintains the RDM version ($RdmInstaller).
    New-Item -Path $RdmPolicyKey -Force | Out-Null
    foreach ($name in 'DisableOnboarding', 'HideWhatsNewPage', 'DisableQuickStart', 'DisableFeedbackPrompts', 'DisableAnalytics', 'DisableOnlineAccount', 'DisableUpdate') {
        Set-ItemProperty -Path $RdmPolicyKey -Name $name -Value 1 -Type DWord
    }
    # 4 = check for updates manually only
    Set-ItemProperty -Path $RdmPolicyKey -Name 'EnforceAutoUpdateFrequency' -Value 4 -Type DWord
    Write-LabLog "RDM policies set under $RdmPolicyKey."
}

function Install-PowerShell7 {
    if (Test-Path -Path $PwshExe) {
        Write-LabLog "PowerShell 7 already present: $PwshExe"
        return
    }
    $msi = Save-VerifiedDownload -Url $PowerShell7.Url -Hash $PowerShell7.Sha256
    Install-Msi -Path $msi -Arguments $PowerShell7.Arguments -Name 'PowerShell7'
    if (-not (Test-Path -Path $PwshExe)) {
        throw "PowerShell 7 not found after the installation ($PwshExe)."
    }
}

function Install-RdmModule {
    $command = "`$ProgressPreference = 'SilentlyContinue'; " +
    "if (-not (Get-Module -ListAvailable -Name '$($RdmModule.Name)' | Where-Object { `$_.Version -eq [version]'$($RdmModule.Version)' })) { " +
    "Install-PSResource -Name '$($RdmModule.Name)' -Version '$($RdmModule.Version)' -Scope AllUsers -TrustRepository -ErrorAction Stop }"
    Invoke-WithRetry -Activity "Install-PSResource $($RdmModule.Name)" -ScriptBlock {
        Invoke-NativeCommand -FilePath $PwshExe -ArgumentList @('-NoProfile', '-NonInteractive', '-Command', $command) | Out-Null
    }
    Write-LabLog "Module $($RdmModule.Name) $($RdmModule.Version) installed for all users."
}

function Install-RemoteDesktopManager {
    if ($RemoteDesktopManager -eq 'Skip') {
        Write-LabLog 'Remote Desktop Manager deselected by parameter.'
        return
    }
    $marker = Join-Path $LabRoot 'rdm-failed.txt'
    try {
        Install-DotNetDesktopRuntime
        $installed = (Test-Path -Path $RdmExe) -and (Get-Item -Path $RdmExe).VersionInfo.ProductVersion -like "$($RdmInstaller.Version)*"
        if ($installed) {
            Write-LabLog "Remote Desktop Manager $($RdmInstaller.Version) already installed."
        }
        else {
            Write-LabLog "Installing Remote Desktop Manager $($RdmInstaller.Version)."
            $msi = Save-VerifiedDownload -Url $RdmInstaller.Url -Hash $RdmInstaller.Sha256
            Install-Msi -Path $msi -Arguments '/qn /norestart INSTALLMODE=Complete' -Name 'RemoteDesktopManager'
        }
        # The MSI creates only a shortcut in the Start menu.
        $startMenuLink = Get-ChildItem -Path (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs') -Recurse -Filter 'Remote Desktop Manager*.lnk' | Select-Object -First 1
        if ($startMenuLink) {
            Copy-Item -Path $startMenuLink.FullName -Destination (Join-Path $env:PUBLIC 'Desktop\Remote Desktop Manager.lnk') -Force
        }
        Initialize-RdmPolicy
        Install-PowerShell7
        Install-RdmModule
        Remove-Item -Path $marker -Force -ErrorAction SilentlyContinue
    }
    catch {
        Write-LabLog "WARNING: Remote Desktop Manager not completely installed: $($_.Exception.Message)"
        Set-Content -Path $marker -Value $_.Exception.Message -Encoding ASCII
    }
}

function Initialize-VSCodePolicy {
    # The system-wide VS Code cannot update itself without admin rights, the update task does that.
    $key = 'HKLM:\SOFTWARE\Policies\Microsoft\VSCode'
    New-Item -Path $key -Force | Out-Null
    Set-ItemProperty -Path $key -Name 'UpdateMode' -Value 'none' -Type String
    Write-LabLog "VS Code policy UpdateMode = none set, updates by task $WinGetUpdateTaskName."
}

function Invoke-WinGetTool {
    # Result: hashtable package ID -> status (Ok, Error, InstallError, ...).
    $arguments = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $WinGetToolFile, '-IdFile', $WinGetIdFile, '-ModuleVersion', $WinGetClientVersion)
    $output = (Invoke-NativeCommand -FilePath $PwshExe -ArgumentList $arguments -NoThrow).Output
    $status = @{}
    foreach ($text in $output) {
        if ($text -like 'RESULT|*') {
            $parts = $text.Split('|', 4)
            $status[$parts[1]] = $parts[2]
            Write-LabLog "winget: $($parts[1]) -> $($parts[2]) ($($parts[3]))"
        }
        elseif ($text) {
            Write-LabLog "winget-Hilfsskript: $($text -replace '^INFO\|', '')"
        }
    }
    return $status
}

function Register-WinGetUpdateTask {
    $logFile = Join-Path $LogDir 'Update-WinGetTool.log'
    $action = New-ScheduledTaskAction -Execute $PwshExe -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$WinGetToolFile`" -IdFile `"$WinGetIdFile`" -ModuleVersion $WinGetClientVersion -Update -LogFile `"$logFile`""
    # At startup before the first sign-ins and at noon; StartWhenAvailable catches up runs that the
    # auto-shutdown missed.
    $startup = New-ScheduledTaskTrigger -AtStartup
    $startup.Delay = 'PT5M'
    $daily = New-ScheduledTaskTrigger -Daily -At '12:00'
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 1) -StartWhenAvailable
    Register-ScheduledTask -TaskName $WinGetUpdateTaskName -Action $action -Trigger $startup, $daily -Principal $principal -Settings $settings -Force | Out-Null
    Write-LabLog "Task $WinGetUpdateTaskName registered (at startup and daily at 12:00, log $logFile)."
}

function Install-WinGetTool {
    $ids = @($WingetPackages.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if (-not $ids) {
        Write-LabLog 'No winget packages given.'
        return
    }
    $marker = Join-Path $LabRoot 'winget-failed.txt'
    try {
        Install-PowerShell7
        New-Item -Path $WinGetDir -ItemType Directory -Force | Out-Null
        Initialize-ReadOnlyFolderAcl -Path $WinGetDir
        Set-Content -Path $WinGetToolFile -Value $WinGetHelperScript -Encoding ASCII
        Set-Content -Path $WinGetIdFile -Value $ids -Encoding ASCII
        if ($ids -contains 'Microsoft.VisualStudioCode') { Initialize-VSCodePolicy }
        Write-LabLog "Installing with winget: $($ids -join ', ')."
        $status = Invoke-WinGetTool
        Set-Content -Path (Join-Path $LabRoot 'winget-result.txt') -Value @($ids | ForEach-Object { '{0}|{1}' -f $_, $status[$_] }) -Encoding ASCII
        # Also on errors: the task installs missing packages in the next run.
        Register-WinGetUpdateTask
        $failed = @($ids | Where-Object { $status[$_] -ne 'Ok' })
        if ($failed) { throw "not installed: $($failed -join ', ')" }
        Remove-Item -Path $marker -Force -ErrorAction SilentlyContinue
    }
    catch {
        Write-LabLog "WARNING: winget packages not completely installed: $($_.Exception.Message)"
        Set-Content -Path $marker -Value $_.Exception.Message -Encoding ASCII
    }
}

function Invoke-PreparePhase {
    Initialize-ClientPolicy
    Initialize-ClientLanguage
    Install-OfficeApp
    Install-RemoteDesktopManager
    Install-WinGetTool
}

#endregion

#region Phase Complete

function Wait-DomainJoin {
    $deadline = (Get-Date).AddMinutes(30)
    while ($true) {
        $computerSystem = Get-CimInstance -ClassName Win32_ComputerSystem
        # The join is complete only after the restart of the extension.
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

function Add-DomainUsersToRemoteDesktop {
    # Group names depend on the language (Remotedesktopbenutzer, Domain Users), SIDs do not.
    # Both steps ask a DC; repeat shortly after the join or during a DC restart.
    $domainSid = Invoke-WithRetry -Activity 'Determine domain SID' -Attempts 10 -DelaySeconds 30 -ScriptBlock {
        $computerAccount = New-Object -TypeName System.Security.Principal.NTAccount -ArgumentList "$NetbiosName\$env:COMPUTERNAME`$"
        $computerAccount.Translate([System.Security.Principal.SecurityIdentifier]).AccountDomainSid
    }
    $domainUsersSid = '{0}-513' -f $domainSid.Value
    $group = Get-LocalGroup -SID 'S-1-5-32-555'

    Invoke-WithRetry -Activity "Domain Users in $($group.Name)" -Attempts 5 -DelaySeconds 30 -ScriptBlock {
        $members = @(Get-LocalGroupMember -Group $group -ErrorAction SilentlyContinue | ForEach-Object { $_.SID.Value })
        if ($members -contains $domainUsersSid) {
            Write-LabLog "Domain Users are a member of $($group.Name)."
            return
        }
        Add-LocalGroupMember -Group $group -Member $domainUsersSid
        Write-LabLog "Domain Users ($domainUsersSid) added to $($group.Name)."
    }
}

function ConvertFrom-Base64String {
    param([Parameter(Mandatory)][string] $Value)
    [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Value)).TrimStart([char]0xFEFF)
}

function Get-LabServerList {
    # Order as in the Lab-Info: DCs, Exchange, file server.
    @($DcComputerName, $SecondDcComputerName, $ExchangeComputerName, $FileServerComputerName) | Where-Object { $_ }
}

function Get-ExchangeWebEntry {
    # OWA and ECP by the public name (matches the certificate), for RDM, Lab-Info and desktop.
    foreach ($app in 'owa', 'ecp') {
        [pscustomobject]@{ Name = $app.ToUpperInvariant(); Url = 'https://mail.{0}/{1}' -f $PublicDomainName, $app }
    }
}

function Initialize-RdmDataAcl {
    # Folder: users only read (the registration script is here). The XML file needs modify: RDM writes
    # it anew when loading each user (ChangeMasterKey), even if the content does not change.
    Initialize-ReadOnlyFolderAcl -Path $RdmDataDir

    $fileAcl = Get-Acl -Path $RdmWorkspaceFile
    $fileAcl.SetAccessRuleProtection($false, $false)
    $users = New-Object -TypeName System.Security.Principal.SecurityIdentifier -ArgumentList 'S-1-5-32-545'
    $fileAcl.AddAccessRule((New-Object -TypeName System.Security.AccessControl.FileSystemAccessRule -ArgumentList $users, 'Modify', 'Allow'))
    Set-Acl -Path $RdmWorkspaceFile -AclObject $fileAcl
}

function Publish-RemoteConnection {
    # Result: names of the entries in RDM (servers, then OWA/ECP), empty = not set up. Errors are not
    # fatal (convenience feature).
    $moduleDir = Join-Path $env:ProgramFiles ('PowerShell\Modules\{0}\{1}' -f $RdmModule.Name, $RdmModule.Version)
    if (-not ((Test-Path -Path $RdmExe) -and (Test-Path -Path $PwshExe) -and (Test-Path -Path $moduleDir))) {
        Write-LabLog 'Remote Desktop Manager not installed (deselected or error in phase Prepare), no connections.'
        return @()
    }
    try {
        New-Item -Path $RdmDataDir -ItemType Directory -Force | Out-Null
        # SYSTEM is not a real RDM user: own configuration anew on every run, no duplicate workspaces.
        $systemConfig = Join-Path $env:SystemRoot 'System32\config\systemprofile\AppData\Local\Devolutions\RemoteDesktopManager'
        Remove-Item -Path $systemConfig -Recurse -Force -ErrorAction SilentlyContinue

        $servers = @(Get-LabServerList | ForEach-Object {
                [pscustomobject]@{ Name = $_; Host = '{0}.{1}' -f $_, $DomainName; UserName = $AdminUser; Domain = $NetbiosName }
            })
        $helper = Join-Path $InstallDir 'New-LabRdmWorkspace.ps1'
        Set-Content -Path $helper -Value $RdmCreateWorkspaceScript -Encoding ASCII
        $env:TRAINEELAB_RDM_FILE = $RdmWorkspaceFile
        $web = @(Get-ExchangeWebEntry)
        $env:TRAINEELAB_RDM_SERVERS = ConvertTo-Json -InputObject $servers -Compress
        $env:TRAINEELAB_RDM_WEB = ConvertTo-Json -InputObject $web -Compress
        $env:TRAINEELAB_RDM_PASSWORD = ConvertFrom-Base64String $AdminPasswordB64
        try {
            $result = Invoke-NativeCommand -FilePath $PwshExe -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $helper) -NoThrow
            $output = @($result.Output | ForEach-Object { "$_" })
            $exitCode = $result.ExitCode
        }
        finally {
            Remove-Item -Path Env:TRAINEELAB_RDM_PASSWORD, Env:TRAINEELAB_RDM_SERVERS, Env:TRAINEELAB_RDM_WEB, Env:TRAINEELAB_RDM_FILE -ErrorAction SilentlyContinue
        }
        $created = @($output | Where-Object { $_ -like 'ENTRIES|*' })
        if ($exitCode -ne 0 -or -not $created) {
            throw "Creating the connections failed (exit code $exitCode): $($output -join ' ')"
        }
        $entryNames = $created[0].Substring(8).Split(',')
        Write-LabLog "RDM data source $RdmWorkspaceFile created: $($entryNames -join ', ')"
        foreach ($line in $output | Where-Object { $_ -like 'WEBERROR|*' }) {
            Write-LabLog "WARNING: RDM web entry not created: $($line.Substring(9))"
        }

        $registerScript = Join-Path $RdmDataDir 'Register-LabWorkspace.ps1'
        Set-Content -Path $registerScript -Value $RdmRegisterWorkspaceScript -Encoding ASCII
        Initialize-RdmDataAcl

        # Active Setup: Explorer starts StubPath once at the next sign-in of every user.
        New-Item -Path $RdmActiveSetupKey -Force | Out-Null
        Set-ItemProperty -Path $RdmActiveSetupKey -Name '(default)' -Value 'TraineeLab Remote Desktop Manager'
        Set-ItemProperty -Path $RdmActiveSetupKey -Name 'StubPath' -Value ('"{0}" -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{1}"' -f $PwshExe, $registerScript)
        Set-ItemProperty -Path $RdmActiveSetupKey -Name 'Version' -Value '1,0,0,0'
        Set-ItemProperty -Path $RdmActiveSetupKey -Name 'IsInstalled' -Value 1 -Type DWord
        Write-LabLog 'Active Setup adds the workspace Lab-Server at the first sign-in of every user.'
        return @($servers.Name) + @($web.Name | Where-Object { $entryNames -contains $_ })
    }
    catch {
        Write-LabLog "WARNING: connections in Remote Desktop Manager not set up: $($_.Exception.Message)"
        return @()
    }
}

function Publish-ClientDesktop {
    param([string[]] $RdmServers = @())
    $desktop = Join-Path $env:PUBLIC 'Desktop'
    $web = @(Get-ExchangeWebEntry)
    $owaUrl = ($web | Where-Object { $_.Name -eq 'OWA' }).Url
    $text = @{
        de = @{
            Installed = 'installiert'; Missing = 'FEHLT, siehe C:\ExchangeLab\office-failed.txt'; None = 'keiner'
            Logon = 'Anmeldung:    {0}\{1} (oder ein anderer Lab-Benutzer), Kennwort = Deployment-Parameter labUserPassword'
            FileServer = '\\{0}, Basisordner H: = \\{0}\Home$\<Benutzer>'
            Body = @(
                'OFFICE AKTIVIEREN'
                '  Beim ersten Start von Word oder Outlook mit dem Konto aus dem Microsoft-365-Demo-Tenant anmelden.'
                '  Eine Registrierung des Lab-Clients in Entra ID ist per Richtlinie blockiert.'
                '  Meldet Office eine fehlende Lizenz, das Lab mit officeProductId = O365BusinessRetail neu bereitstellen.'
                ''
                'OUTLOOK'
                '  Outlook (klassisch) starten. Das Profil fuer das Lab-Postfach legt Autodiscover automatisch an.'
                '  Das neue Outlook unterstuetzt kein Exchange on Premises, der Umschalter ist per GPO ausgeblendet.'
                '  Autodiscover testen: Strg + Rechtsklick auf das Outlook-Symbol im Infobereich,'
                '  "E-Mail-AutoKonfiguration testen".'
                ''
                'REMOTE DESKTOP MANAGER'
            )
            Rdm = @(
                '  Desktop oder Startmenue: Remote Desktop Manager, Arbeitsbereich "Lab-Server".'
                '  Verbindungen: {0}'
                '  Anmeldung automatisch als {0} (Domain-Admin).'
                '  ACHTUNG: Jeder Benutzer dieses Clients kann das hinterlegte Admin-Passwort auslesen (Lab-Komfort).'
                '  RDM Free ist laut Devolutions fuer eine Einzelperson lizenziert.'
            )
            RdmWeb = '  OWA und ECP oeffnen im Standardbrowser, Anmeldung dort von Hand (OWA mit dem eigenen Lab-Benutzer).'
            NoRdm = '  nicht eingerichtet (Parameter clientRemoteDesktopManager oder Fehler, siehe Logs)'
        }
        en = @{
            Installed = 'installed'; Missing = 'MISSING, see C:\ExchangeLab\office-failed.txt'; None = 'none'
            Logon = 'Sign-in:      {0}\{1} (or another lab user), password = deployment parameter labUserPassword'
            FileServer = '\\{0}, home folder H: = \\{0}\Home$\<user>'
            Body = @(
                'ACTIVATE OFFICE'
                '  On the first start of Word or Outlook, sign in with your account from the Microsoft 365 demo tenant.'
                '  Registering the lab client in Entra ID is blocked by policy.'
                '  If Office reports a missing licence, redeploy the lab with officeProductId = O365BusinessRetail.'
                ''
                'OUTLOOK'
                '  Start Outlook (classic). Autodiscover creates the profile for the lab mailbox automatically.'
                '  The new Outlook does not support Exchange on-premises, its toggle is hidden by GPO.'
                '  Test Autodiscover: Ctrl + right-click the Outlook icon in the notification area,'
                '  "Test E-mail AutoConfiguration".'
                ''
                'REMOTE DESKTOP MANAGER'
            )
            Rdm = @(
                '  Desktop or Start menu: Remote Desktop Manager, workspace "Lab-Server".'
                '  Connections: {0}'
                '  Signs in automatically as {0} (domain admin).'
                '  WARNING: every user of this client can read the stored admin password (lab convenience).'
                '  According to Devolutions, RDM Free is licensed for a single person.'
            )
            RdmWeb = '  OWA and ECP open in the default browser, sign in there by hand (OWA with your own lab user).'
            NoRdm = '  not set up (parameter clientRemoteDesktopManager or an error, see logs)'
        }
    }[$LabLanguage]
    $officeStatus = if (Test-Path -Path $OutlookExe) { $text.Installed } else { $text.Missing }
    $lines = @(
        "LAB-CLIENT $env:COMPUTERNAME"
        ''
        "Domain:       $DomainName (NetBIOS $NetbiosName)"
        ($text.Logon -f $NetbiosName, $ClientLanguage.SampleUser)
    ) + @($web | ForEach-Object { '{0,-14}{1}' -f "$($_.Name):", $_.Url }) + @(
        "Office:       Microsoft 365 Apps $officeStatus"
        "Fileserver:   $(if ($FileServerComputerName) { $text.FileServer -f $FileServerComputerName } else { $text.None })"
        ''
    ) + $text.Body
    if ($RdmServers) {
        $lines += @($text.Rdm[0], ($text.Rdm[1] -f ($RdmServers -join ', ')), ($text.Rdm[2] -f "$NetbiosName\$AdminUser"))
        if ($RdmServers | Where-Object { $web.Name -contains $_ }) { $lines += $text.RdmWeb }
        $lines += @($text.Rdm[3], $text.Rdm[4])
    }
    else {
        $lines += $text.NoRdm
    }
    $lines += @(
        ''
        'LOGS: C:\ExchangeLab\Logs'
    )
    Write-Utf8File -Path (Join-Path $desktop 'Lab-Info.txt') -Content ($lines -join "`r`n")
    Set-Content -Path (Join-Path $desktop 'OWA.url') -Value "[InternetShortcut]`r`nURL=$owaUrl" -Encoding ASCII
    Write-LabLog "Lab-Info and OWA shortcut stored on $desktop."
}

function Invoke-CompletePhase {
    foreach ($name in 'DomainName', 'NetbiosName', 'PublicDomainName', 'AdminUser', 'AdminPasswordB64', 'DcComputerName', 'ExchangeComputerName') {
        if (-not (Get-Variable -Name $name -ValueOnly)) {
            throw "Parameter $name missing (phase Complete)."
        }
    }
    Wait-DomainJoin
    Add-DomainUsersToRemoteDesktop
    $rdmServers = @(Publish-RemoteConnection)
    Publish-ClientDesktop -RdmServers $rdmServers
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

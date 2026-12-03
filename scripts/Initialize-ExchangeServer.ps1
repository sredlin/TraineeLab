<#
.SYNOPSIS
    Prepares the Exchange VM before the domain join.

.DESCRIPTION
    Runs as Azure Managed Run Command (LocalSystem) in parallel to the setup of the domain controller.
    Does not restart: pending restarts are handled by the following domain join.

      - page file fixed at 25 % of RAM (Exchange Server SE requirement)
      - data disk F: as ReFS (64K, integrity streams off) for databases and logs
      - regional settings of the lab language (locale, German keyboard)
      - Windows features as required by Exchange SE (Mailbox role, without ADLDS),
        plus DNS console and GPMC for administration from the jump host
      - Remote Registry set to Automatic (Exchange requirement)
      - PowerShell 7 (LTS) as runtime for winget: the winget CLI is not supported in the SYSTEM
        context, the module Microsoft.WinGet.Client runs only under PowerShell 7.
        Exchange still uses only Windows PowerShell 5.1 (side by side is supported).
      - winget: VC++ 2012/2013 and IIS URL Rewrite,
        fallback for the Exchange prerequisites: Microsoft download with SHA256 check
      - CSS-Exchange diagnostics (HealthChecker, SetupAssist, SetupLogReviewer) to C:\ExchangeLab\Tools
      - download the Exchange SE ISO (SHA256 check, new download on mismatch) and extract it,
        install UCMA 4.0 from \UCMARedist
      - optional Let's Encrypt wildcard certificate through the managed identity of the VM

    The script is idempotent and deliberately contains only ASCII characters (Windows PowerShell 5.1).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $PublicDomainName,

    [Parameter(Mandatory)]
    [string] $IsoUri,

    # SHA256 of the ISO; empty = no check (own ISO without a known hash).
    [string] $IsoSha256 = '',

    [Parameter(Mandatory)]
    [string] $SubscriptionId,

    [ValidateSet('true', 'false')]
    [string] $EnableLetsEncrypt = 'true',

    [ValidateSet('true', 'false')]
    [string] $LetsEncryptStaging = 'false',

    # Language of the lab data: locale of the VM (de = de-DE, en = en-GB with German keyboard).
    [ValidateSet('de', 'en')]
    [string] $LabLanguage = 'de'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$LabRoot = 'C:\ExchangeLab'
$LogDir = Join-Path $LabRoot 'Logs'
$InstallDir = Join-Path $LabRoot 'Install'
$MediaDir = Join-Path $LabRoot 'Media\ExchangeSE'
$CertDir = 'C:\Certificates'
$ToolsDir = Join-Path $LabRoot 'Tools'
$PoshAcmeHome = 'C:\ProgramData\Posh-ACME'
$PwshExe = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
# Fixed module versions from the PowerShell Gallery (tested), so that a new version does not break a deployment.
$PoshAcmeVersion = '4.35.0'
$WinGetClientVersion = '1.29.380'

# Diagnostic scripts from microsoft/CSS-Exchange, fixed release (SHA256 from the release assets,
# files signed by Microsoft). When updating, change the tag and the hashes together.
$CssExchangeRelease = 'v26.11.03.2200'
$LabTools = @(
    @{ Name = 'HealthChecker.ps1'; Sha256 = '512532445dc02b2b0a37d5ab6b7520f9cf5697df11797de3677c47136ebaaa18' }
    @{ Name = 'SetupAssist.ps1'; Sha256 = '5a94860b765e233ecee6080e55ee6a9e8e31d184f1956385ab372cb8ae1c9d5e' }
    @{ Name = 'SetupLogReviewer.ps1'; Sha256 = '9df2e070c6899278d49c4142e05b24641a53bba5daec7848ea19d3f13fa340c8' }
) | ForEach-Object {
    $_.Url = 'https://github.com/microsoft/CSS-Exchange/releases/download/{0}/{1}' -f $CssExchangeRelease, $_.Name
    $_
}

# PowerShell 7 LTS, source: GitHub release PowerShell/PowerShell (SHA256 from the release assets).
$PowerShell7 = @{
    Id        = 'Microsoft.PowerShell'
    Url       = 'https://github.com/PowerShell/PowerShell/releases/download/v7.6.9/PowerShell-7.6.9-win-x64.msi'
    Sha256    = '50d33c7494aaf82b987cfd4de3f232d04f91fdd4c0deeca8a669cced3e7cf8f9'
    Arguments = '/quiet /norestart ADD_PATH=1 DISABLE_TELEMETRY=1 USE_MU=0 ENABLE_MU=0'
}

# Runs under PowerShell 7 as SYSTEM and installs the given winget packages machine-wide.
$WinGetHelperScript = @'
param([Parameter(Mandatory)][string] $Ids, [Parameter(Mandatory)][string] $ModuleVersion)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
if (-not (Get-Module -ListAvailable -Name Microsoft.WinGet.Client | Where-Object { $_.Version -eq [version]$ModuleVersion })) {
    Install-Module -Name Microsoft.WinGet.Client -RequiredVersion $ModuleVersion -Scope AllUsers -Force
}
Import-Module -Name Microsoft.WinGet.Client -RequiredVersion $ModuleVersion
foreach ($id in $Ids.Split(',')) {
    try {
        $result = Install-WinGetPackage -Id $id -Source winget -MatchOption Equals -Mode Silent -Scope SystemOrUnknown -Force
        'RESULT|{0}|{1}|{2}' -f $id, $result.Status, $result.InstallerErrorCode
    }
    catch {
        'RESULT|{0}|Error|{1}' -f $id, $_.Exception.Message
    }
}
'@

New-Item -Path $LogDir, $InstallDir -ItemType Directory -Force | Out-Null
$LogFile = Join-Path $LogDir 'Initialize-ExchangeServer.log'

# Prerequisites for Exchange Server SE (Mailbox, Desktop Experience), source:
# https://learn.microsoft.com/exchange/plan-and-deploy/prerequisites
$ExchangeWindowsFeatures = @(
    'Server-Media-Foundation', 'NET-Framework-45-Core', 'NET-Framework-45-ASPNET', 'NET-WCF-HTTP-Activation45',
    'NET-WCF-Pipe-Activation45', 'NET-WCF-TCP-Activation45', 'NET-WCF-TCP-PortSharing45', 'RPC-over-HTTP-proxy',
    'RSAT-Clustering', 'RSAT-Clustering-CmdInterface', 'RSAT-Clustering-Mgmt', 'RSAT-Clustering-PowerShell',
    'WAS-Process-Model', 'Web-Asp-Net45', 'Web-Basic-Auth', 'Web-Client-Auth', 'Web-Digest-Auth', 'Web-Dir-Browsing',
    'Web-Dyn-Compression', 'Web-Http-Errors', 'Web-Http-Logging', 'Web-Http-Redirect', 'Web-Http-Tracing',
    'Web-ISAPI-Ext', 'Web-ISAPI-Filter', 'Web-Metabase', 'Web-Mgmt-Console', 'Web-Mgmt-Service', 'Web-Net-Ext45',
    'Web-Request-Monitor', 'Web-Server', 'Web-Stat-Compression', 'Web-Static-Content', 'Web-Windows-Auth', 'Web-WMI',
    'Windows-Identity-Foundation', 'RSAT-ADDS', 'RSAT-AD-PowerShell'
)

# Not an Exchange prerequisite: DNS console and GPMC, so that the Exchange server is enough as jump host
# for DNS and Group Policy and nobody has to go to the DC for that.
$AdminToolFeatures = @('RSAT-DNS-Server', 'GPMC')

# Required packages. Fallback data (URL, SHA256) come from the winget manifests.
$RequiredPackages = @(
    @{
        Id        = 'Microsoft.VCRedist.2012.x64'
        Url       = 'https://download.microsoft.com/download/1/6/B/16B06F60-3B20-4FF2-B699-5E9B7962F9AE/VSU_4/vcredist_x64.exe'
        Sha256    = '681be3e5ba9fd3da02c09d7e565adfa078640ed66a0d58583efad2c1e3cc4064'
        Arguments = '/install /quiet /norestart'
    }
    @{
        Id        = 'Microsoft.VCRedist.2013.x64'
        Url       = 'https://download.visualstudio.microsoft.com/download/pr/10912041/cee5d6bca2ddbcd039da727bf4acb48a/vcredist_x64.exe'
        Sha256    = 'a4bba7701e355ae29c403431f871a537897c363e215cafe706615e270984f17c'
        Arguments = '/install /quiet /norestart'
    }
    @{
        Id        = 'Microsoft.IIS.URLRewrite'
        Url       = 'https://download.microsoft.com/download/1/2/8/128E2E22-C1B9-44A4-BE2A-5859ED1D4592/rewrite_amd64_en-US.msi'
        Sha256    = '37342ff2f585f263f34f48e9de59eb1051d61015a8e967dbde4075716230a32a'
        Arguments = '/quiet /norestart'
    }
)

function Write-LabLog {
    param([Parameter(Mandatory)][string] $Message)
    $line = '{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Message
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

function Initialize-PageFile {
    $computerSystem = Get-CimInstance -ClassName Win32_ComputerSystem
    $sizeMb = [uint32][math]::Floor($computerSystem.TotalPhysicalMemory / 1MB * 0.25)

    if ($computerSystem.AutomaticManagedPagefile) {
        Set-CimInstance -InputObject $computerSystem -Property @{ AutomaticManagedPagefile = $false }
    }
    # Directly in the registry instead of Win32_PageFileSetting: New-CimInstance fails there with
    # "Generic failure". Takes effect after the next restart (domain join).
    $memoryKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
    Set-ItemProperty -Path $memoryKey -Name 'PagingFiles' -Value @("C:\pagefile.sys $sizeMb $sizeMb") -Type MultiString
    Write-LabLog "Page file C:\pagefile.sys fixed at $sizeMb MB (25 % of RAM), active after restart."
}

function Initialize-DataDisk {
    if (Get-Volume -DriveLetter 'F' -ErrorAction SilentlyContinue) {
        Write-LabLog 'Drive F: already exists.'
        return
    }

    $cdrom = Get-CimInstance -ClassName Win32_Volume -Filter "DriveType = 5 AND DriveLetter = 'F:'"
    if ($cdrom) {
        Set-CimInstance -InputObject $cdrom -Property @{ DriveLetter = 'Z:' }
    }

    $disk = Get-Disk | Where-Object PartitionStyle -EQ 'RAW' | Sort-Object Number | Select-Object -First 1
    if (-not $disk) {
        throw 'No uninitialized data disk found.'
    }

    Initialize-Disk -Number $disk.Number -PartitionStyle GPT
    New-Partition -DiskNumber $disk.Number -UseMaximumSize -DriveLetter 'F' | Out-Null
    Format-Volume -DriveLetter 'F' -FileSystem ReFS -AllocationUnitSize 65536 -SetIntegrityStreams $false -NewFileSystemLabel 'ExchangeData' -Confirm:$false | Out-Null
    Write-LabLog "Data disk $($disk.Number) formatted as F: (ReFS, 64K, integrity streams off)."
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

function Install-ExchangeWindowsFeature {
    # Repeated, because the servicing stack can still be busy shortly after the start.
    $result = Invoke-WithRetry -Activity 'Windows features' -Attempts 3 -DelaySeconds 120 -ScriptBlock {
        $featureResult = Install-WindowsFeature -Name ($ExchangeWindowsFeatures + $AdminToolFeatures)
        if (-not $featureResult.Success) {
            throw "Installation of the Windows features for Exchange and administration failed (exit code $($featureResult.ExitCode))."
        }
        $featureResult
    }
    Write-LabLog "Windows features installed (restart required: $($result.RestartNeeded))."

    Set-Service -Name RemoteRegistry -StartupType Automatic
    Start-Service -Name RemoteRegistry
    Write-LabLog 'Remote Registry set to Automatic and started.'
}

function Initialize-PowerShellGallery {
    if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue | Where-Object Version -GE '2.8.5.201')) {
        Install-PackageProvider -Name NuGet -MinimumVersion '2.8.5.201' -Force -Scope AllUsers | Out-Null
    }
    Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
}

function Save-VerifiedDownload {
    # Downloads a file and checks the SHA256. On mismatch the file is deleted and the run stops.
    param(
        [Parameter(Mandatory)][string] $Url,
        [Parameter(Mandatory)][string] $Destination,
        [Parameter(Mandatory)][string] $Sha256,
        [Parameter(Mandatory)][string] $Name
    )
    Invoke-WithRetry -Activity "Download $Name" -ScriptBlock {
        Invoke-WebRequest -Uri $Url -OutFile $Destination -UseBasicParsing
    }

    $hash = (Get-FileHash -Path $Destination -Algorithm SHA256).Hash
    if ($hash -ne $Sha256) {
        Remove-Item -Path $Destination -Force -ErrorAction SilentlyContinue
        throw "SHA256 of $Name does not match (expected $Sha256, got $hash)."
    }
}

function Invoke-Installer {
    # Exit 1618: another installation is running (e.g. Windows Update in the background). Then wait and repeat.
    param(
        [Parameter(Mandatory)][string] $FilePath,
        [Parameter(Mandatory)][string] $ArgumentList,
        [Parameter(Mandatory)][string] $Name
    )
    $attempts = 15
    for ($attempt = 1; ; $attempt++) {
        $process = Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -Wait -PassThru
        if ($process.ExitCode -ne 1618 -or $attempt -ge $attempts) { return $process.ExitCode }
        Write-LabLog "${Name}: another installation is running (exit code 1618), next attempt in 60 seconds ($attempt/$attempts)."
        Start-Sleep -Seconds 60
    }
}

function Install-PackageFromDownload {
    param([Parameter(Mandatory)][hashtable] $Package)

    $fileName = Split-Path -Path $Package.Url -Leaf
    $target = Join-Path $InstallDir ("{0}-{1}" -f $Package.Id, $fileName)
    Save-VerifiedDownload -Url $Package.Url -Destination $target -Sha256 $Package.Sha256 -Name $Package.Id

    if ($target -like '*.msi') {
        $exitCode = Invoke-Installer -FilePath 'msiexec.exe' -ArgumentList "/i `"$target`" $($Package.Arguments)" -Name $Package.Id
    }
    else {
        $exitCode = Invoke-Installer -FilePath $target -ArgumentList $Package.Arguments -Name $Package.Id
    }
    if ($exitCode -notin 0, 1638, 3010) {
        throw "Installation of $($Package.Id) by download failed (exit code $exitCode)."
    }
    Write-LabLog "$($Package.Id) installed from the Microsoft download (exit code $exitCode)."
}

function Save-LabTool {
    # Not fatal: the diagnostic scripts are a convenience for the trainees and must not block the lab.
    New-Item -Path $ToolsDir -ItemType Directory -Force | Out-Null
    foreach ($tool in $LabTools) {
        $target = Join-Path $ToolsDir $tool.Name
        if ((Test-Path -Path $target) -and (Get-FileHash -Path $target -Algorithm SHA256).Hash -eq $tool.Sha256) {
            Write-LabLog "$($tool.Name) already present."
            continue
        }
        try {
            Save-VerifiedDownload -Url $tool.Url -Destination $target -Sha256 $tool.Sha256 -Name $tool.Name
            Write-LabLog "$($tool.Name) downloaded to $ToolsDir."
        }
        catch {
            Write-LabLog "WARNING: $($tool.Name) not downloaded: $($_.Exception.Message)"
        }
    }
}

function Install-PowerShell7 {
    if (Test-Path -Path $PwshExe) {
        Write-LabLog "PowerShell 7 already present: $PwshExe"
        return
    }
    Install-PackageFromDownload -Package $PowerShell7
    if (-not (Test-Path -Path $PwshExe)) {
        throw "PowerShell 7 not found after the installation ($PwshExe)."
    }
}

function Invoke-WinGetInstall {
    param([Parameter(Mandatory)][string[]] $Ids)

    $helper = Join-Path $InstallDir 'Install-WinGetPackage.ps1'
    Set-Content -Path $helper -Value $WinGetHelperScript -Encoding ASCII
    $output = (Invoke-NativeCommand -FilePath $PwshExe -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $helper, '-Ids', ($Ids -join ','), '-ModuleVersion', $WinGetClientVersion) -NoThrow).Output

    $status = @{}
    foreach ($line in $output) {
        $text = "$line"
        if ($text -like 'RESULT|*') {
            $parts = $text.Split('|', 4)
            $status[$parts[1]] = $parts[2]
            Write-LabLog "winget: $($parts[1]) -> $($parts[2]) ($($parts[3]))"
        }
        elseif ($text) {
            Write-LabLog "winget-Hilfsskript: $text"
        }
    }
    return $status
}

function Install-LabSoftware {
    $status = @{}
    try {
        Install-PowerShell7
        $status = Invoke-WinGetInstall -Ids @($RequiredPackages | ForEach-Object { $_.Id })
    }
    catch {
        Write-LabLog "WARNING: winget not usable: $($_.Exception.Message)"
    }

    foreach ($package in $RequiredPackages) {
        if ($status[$package.Id] -ne 'Ok') {
            Write-LabLog "$($package.Id) not installed by winget, using the Microsoft download."
            Install-PackageFromDownload -Package $package
        }
    }
}

function Test-IsoHash {
    param([Parameter(Mandatory)][string] $Path)
    if (-not $IsoSha256) { return $true }
    $hash = (Get-FileHash -Path $Path -Algorithm SHA256).Hash
    if ($hash -eq $IsoSha256) { return $true }
    Write-LabLog "SHA256 of the Exchange ISO does not match (expected $IsoSha256, got $hash)."
    return $false
}

function Get-ExchangeMedium {
    # Done marker instead of "Setup.exe present": an aborted copy is completed in the next run.
    $setupExe = Join-Path $MediaDir 'Setup.exe'
    $completeMarker = Join-Path $MediaDir 'lab-media-complete.txt'
    if (Test-Path -Path $completeMarker) {
        Write-LabLog "Exchange media already present: $setupExe"
        return
    }

    $isoPath = Join-Path $InstallDir (Split-Path -Path $IsoUri -Leaf)
    if ((Test-Path -Path $isoPath) -and -not (Test-IsoHash -Path $isoPath)) {
        Remove-Item -Path $isoPath -Force
    }
    if (-not (Test-Path -Path $isoPath)) {
        Write-LabLog "Downloading the Exchange ISO from $IsoUri."
        Invoke-WithRetry -Activity 'Download Exchange ISO' -Attempts 3 -DelaySeconds 60 -ScriptBlock {
            Remove-Item -Path $isoPath -Force -ErrorAction SilentlyContinue
            try {
                Start-BitsTransfer -Source $IsoUri -Destination $isoPath -Priority Foreground
            }
            catch {
                # BITS is not always available in the SYSTEM context.
                Write-LabLog "BITS not usable ($($_.Exception.Message)), downloading with WebClient."
                $client = New-Object -TypeName System.Net.WebClient
                try { $client.DownloadFile($IsoUri, $isoPath) } finally { $client.Dispose() }
            }
            if (-not (Test-IsoHash -Path $isoPath)) {
                Remove-Item -Path $isoPath -Force
                throw 'Exchange ISO incomplete or modified.'
            }
        }
        Write-LabLog 'Exchange ISO downloaded.'
    }

    Write-LabLog 'Extracting the Exchange ISO.'
    # The ISO can still be mounted from an aborted run.
    $image = Get-DiskImage -ImagePath $isoPath
    if (-not $image.Attached) {
        $image = Mount-DiskImage -ImagePath $isoPath -PassThru
    }
    try {
        $driveLetter = ($image | Get-Volume).DriveLetter
        New-Item -Path $MediaDir -ItemType Directory -Force | Out-Null
        # robocopy: exit 0-7 = success (bits for copied/extra/mismatched), 8 and above = error.
        Invoke-NativeCommand -FilePath 'robocopy.exe' -ArgumentList @("${driveLetter}:\", $MediaDir, '/E', '/NFL', '/NDL', '/NJH', '/NJS', '/NP') -SuccessExitCodes (0..7) | Out-Null
    }
    finally {
        Dismount-DiskImage -ImagePath $isoPath | Out-Null
    }
    if (-not (Test-Path -Path $setupExe)) {
        throw "Setup.exe missing after extraction ($MediaDir)."
    }
    Set-Content -Path $completeMarker -Value (Get-Date -Format o) -Encoding ASCII
    Remove-Item -Path $isoPath -Force

    $version = (Get-Item -Path $setupExe).VersionInfo.ProductVersion
    Write-LabLog "Exchange media ready, setup version $version."
}

function Install-Ucma {
    $installed = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -like '*Unified Communications Managed API 4.0*' }
    if ($installed) {
        Write-LabLog 'UCMA 4.0 already installed.'
        return
    }

    $ucmaSetup = Join-Path $MediaDir 'UCMARedist\Setup.exe'
    $exitCode = Invoke-Installer -FilePath $ucmaSetup -ArgumentList '/quiet /norestart' -Name 'UCMA 4.0'
    if ($exitCode -notin 0, 3010) {
        throw "UCMA installation failed (exit code $exitCode)."
    }
    Write-LabLog "UCMA 4.0 installed (exit code $exitCode)."
}

function Request-LabCertificate {
    if ($EnableLetsEncrypt -ne 'true') {
        Write-LabLog "Let's Encrypt turned off, no certificate requested."
        return
    }

    try {
        [Environment]::SetEnvironmentVariable('POSHACME_HOME', $PoshAcmeHome, 'Machine')
        $env:POSHACME_HOME = $PoshAcmeHome
        New-Item -Path $PoshAcmeHome, $CertDir -ItemType Directory -Force | Out-Null

        Initialize-PowerShellGallery
        if (-not (Get-Module -ListAvailable -Name Posh-ACME | Where-Object { $_.Version -eq [version]$PoshAcmeVersion })) {
            Invoke-WithRetry -Activity "Install-Module Posh-ACME $PoshAcmeVersion" -ScriptBlock {
                Install-Module -Name Posh-ACME -RequiredVersion $PoshAcmeVersion -Scope AllUsers -Force
            }
        }
        Import-Module -Name Posh-ACME -RequiredVersion $PoshAcmeVersion

        if ($LetsEncryptStaging -eq 'true') { Set-PAServer -DirectoryUrl LE_STAGE } else { Set-PAServer -DirectoryUrl LE_PROD }
        # Without an account Get-PACertificate throws a terminating error.
        if (-not (Get-PAAccount)) {
            New-PAAccount -AcceptTOS | Out-Null
            Write-LabLog 'ACME account created.'
        }

        $domain = "*.$PublicDomainName"
        $certificate = Get-PACertificate -MainDomain $domain -ErrorAction SilentlyContinue
        if (-not $certificate -or $certificate.NotAfter -lt (Get-Date).AddDays(30)) {
            $pluginArgs = @{ AZSubscriptionId = $SubscriptionId; AZUseIMDS = $true }
            # Several attempts: the role assignment of the managed identity can take a few minutes.
            $certificate = Invoke-WithRetry -Activity "Let's Encrypt certificate $domain" -Attempts 5 -DelaySeconds 120 -ScriptBlock {
                New-PACertificate -Domain $domain -AcceptTOS -Plugin Azure -PluginArgs $pluginArgs -Force
            }
        }

        foreach ($file in @($certificate.CertFile, $certificate.KeyFile, $certificate.ChainFile, $certificate.FullChainFile, $certificate.PfxFile, $certificate.PfxFullChain)) {
            if ($file -and (Test-Path -Path $file)) {
                Copy-Item -Path $file -Destination $CertDir -Force
            }
        }
        # Private key: only administrators and SYSTEM.
        Invoke-NativeCommand -FilePath 'icacls.exe' -ArgumentList @($CertDir, '/inheritance:r', '/grant:r', '*S-1-5-32-544:(OI)(CI)F', '*S-1-5-18:(OI)(CI)F') | Out-Null
        Write-LabLog "Certificate $domain (valid until $($certificate.NotAfter)) copied to $CertDir."
    }
    catch {
        # Not fatal: Exchange keeps running with the self-signed certificate.
        Write-LabLog "WARNING: Let's Encrypt certificate could not be created: $($_.Exception.Message)"
        Set-Content -Path (Join-Path $LabRoot 'letsencrypt-failed.txt') -Value $_.Exception.Message -Encoding ASCII
    }
}

try {
    Write-LabLog "Start (public domain $PublicDomainName)."
    Initialize-PageFile
    Initialize-DataDisk
    Initialize-RegionalSetting
    Install-ExchangeWindowsFeature
    Install-LabSoftware
    Save-LabTool
    Get-ExchangeMedium
    Install-Ucma
    Request-LabCertificate
    Write-LabLog 'Finished without errors.'
    exit 0
}
catch {
    Write-LabLog "ERROR: $($_.Exception.Message)"
    Write-LabLog $_.ScriptStackTrace
    exit 1
}

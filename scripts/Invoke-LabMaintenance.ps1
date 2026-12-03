<#
.SYNOPSIS
    Daily maintenance of the Exchange server in the lab: log cleanup and certificate renewal.

.DESCRIPTION
    Registered as a scheduled task (SYSTEM) after the Exchange installation. Runs daily at 12:00;
    if the VM is off then (auto-shutdown), StartWhenAvailable catches up after the next start.

      - Log cleanup: deletes *.log, *.blg and *.etl older than RetentionDays in the IIS logs,
        in the Exchange folder Logging and in the diagnostic traces of search. Message tracking logs are
        under TransportRoles and stay untouched (own retention, an exercise topic).
      - Certificate: renews the Let's Encrypt certificate with Posh-ACME as soon as it is due, copies
        the files to C:\Certificates and binds it to IIS and SMTP. The Exchange cmdlets come from
        the local snap-in, because SYSTEM gets no remote PowerShell session with RBAC rights.

    The script deliberately contains only ASCII characters (Windows PowerShell 5.1).
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'Fixed PFX password of Posh-ACME; the file is readable only by administrators in C:\Certificates.')]
[CmdletBinding()]
param(
    [int] $RetentionDays = 14
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$LabRoot = 'C:\ExchangeLab'
$LogDir = Join-Path $LabRoot 'Logs'
$CertDir = 'C:\Certificates'
$PoshAcmeHome = 'C:\ProgramData\Posh-ACME'
$PfxPassword = 'poshacme'

New-Item -Path $LogDir -ItemType Directory -Force | Out-Null
$LogFile = Join-Path $LogDir 'Invoke-LabMaintenance.log'

function Write-LabLog {
    param([Parameter(Mandatory)][string] $Message)
    $line = '{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Message
    Add-Content -Path $LogFile -Value $line
    Write-Information -MessageData $line -InformationAction Continue
}

function Clear-OldLogFile {
    $paths = @('C:\inetpub\logs\LogFiles')
    $exchangePath = [Environment]::GetEnvironmentVariable('ExchangeInstallPath', 'Machine')
    if ($exchangePath) {
        $paths += Join-Path $exchangePath 'Logging'
        $paths += Join-Path $exchangePath 'Bin\Search\Ceres\Diagnostics\ETLTraces'
        $paths += Join-Path $exchangePath 'Bin\Search\Ceres\Diagnostics\Logs'
    }

    $cutoff = (Get-Date).AddDays(-$RetentionDays)
    foreach ($path in $paths | Where-Object { Test-Path -Path $_ }) {
        $files = @(Get-ChildItem -Path $path -Recurse -File -Include '*.log', '*.blg', '*.etl' -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -lt $cutoff })
        $bytes = ($files | Measure-Object -Property Length -Sum).Sum
        # Files that are being written simply stay.
        $files | Remove-Item -Force -ErrorAction SilentlyContinue
        Write-LabLog ('{0}: {1} files older than {2} days deleted ({3:N0} MB).' -f $path, $files.Count, $RetentionDays, ($bytes / 1MB))
    }
}

function Invoke-CertificateRenewal {
    if (-not (Test-Path -Path $PoshAcmeHome) -or -not (Get-Module -ListAvailable -Name Posh-ACME)) {
        Write-LabLog "Posh-ACME not set up, Let's Encrypt is not used."
        return
    }

    $env:POSHACME_HOME = $PoshAcmeHome
    Import-Module -Name Posh-ACME
    $order = Get-PAOrder
    if (-not $order) {
        Write-LabLog 'No ACME order, nothing to renew.'
        return
    }

    # When nothing is due, Submit-Renewal returns nothing and only warns.
    $certificate = Submit-Renewal -WarningAction SilentlyContinue
    if (-not $certificate) {
        Write-LabLog "Certificate $($order.MainDomain) not due yet (renewal from $($order.RenewAfter))."
        return
    }

    foreach ($file in @($certificate.CertFile, $certificate.KeyFile, $certificate.ChainFile, $certificate.FullChainFile, $certificate.PfxFile, $certificate.PfxFullChain)) {
        if ($file -and (Test-Path -Path $file)) {
            Copy-Item -Path $file -Destination $CertDir -Force
        }
    }
    Write-LabLog "Certificate $($order.MainDomain) renewed (valid until $($certificate.NotAfter)), files copied to $CertDir."

    Add-PSSnapin -Name Microsoft.Exchange.Management.PowerShell.SnapIn
    $pfxFile = Join-Path $CertDir 'fullchain.pfx'
    $x509 = New-Object -TypeName System.Security.Cryptography.X509Certificates.X509Certificate2 -ArgumentList $pfxFile, $PfxPassword
    if (-not (Get-ExchangeCertificate | Where-Object { $_.Thumbprint -eq $x509.Thumbprint })) {
        Import-ExchangeCertificate -FileData ([IO.File]::ReadAllBytes($pfxFile)) -Password (ConvertTo-SecureString -String $PfxPassword -AsPlainText -Force) -PrivateKeyExportable $true | Out-Null
    }
    Enable-ExchangeCertificate -Thumbprint $x509.Thumbprint -Services 'IIS,SMTP' -Force -Confirm:$false
    Write-LabLog "New certificate $($x509.Thumbprint) enabled for IIS and SMTP."
}

$failed = $false
foreach ($step in 'Clear-OldLogFile', 'Invoke-CertificateRenewal') {
    try {
        & $step
    }
    catch {
        $failed = $true
        Write-LabLog "ERROR: ${step} failed: $($_.Exception.Message)"
    }
}

if ($failed) {
    exit 1
}
Write-LabLog 'Maintenance finished without errors.'
exit 0

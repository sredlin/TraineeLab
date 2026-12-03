<#
.SYNOPSIS
    Waits after the domain join until the restart of the JsonADDomainExtension has happened.

.DESCRIPTION
    Runs as Azure Managed Run Command (LocalSystem) directly after the JoinDomain extension.
    The extension reports success and restarts the VM only afterwards. If Windows shuts down slowly
    (on the file server after 60 GB of sample data more than a minute), the next Run Command starts
    before the restart and is aborted by it.

    This Run Command catches that: it ends at once if the restart has already happened, and otherwise
    waits until the restart ends it. The template sets treatFailureAsDeploymentFailure = false,
    so the abort does not fail the deployment. In both cases the following Run Command starts only
    after the restart.

    The script deliberately contains only ASCII characters (Windows PowerShell 5.1).
#>
[CmdletBinding()]
param(
    [int] $TimeoutMinutes = 15
)

$ErrorActionPreference = 'Stop'
$LogDir = 'C:\ExchangeLab\Logs'
$LogFile = Join-Path $LogDir 'Wait-DomainJoinReboot.log'

function Write-LabLog {
    param([Parameter(Mandatory)][string] $Message)
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Add-Content -Path $LogFile -Value $line -Encoding UTF8
    Write-Output $line
}

try {
    New-Item -Path $LogDir -ItemType Directory -Force | Out-Null
    # The domain join creates the key, only the restart removes it.
    $joinKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\Netlogon\JoinDomain'
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    if (Test-Path -Path $joinKey) {
        Write-LabLog 'Restart after domain join is pending, waiting for it.'
    }
    while (Test-Path -Path $joinKey) {
        if ((Get-Date) -gt $deadline) {
            throw "Restart after domain join did not happen within $TimeoutMinutes minutes."
        }
        Start-Sleep -Seconds 10
    }

    $computerSystem = Get-CimInstance -ClassName Win32_ComputerSystem
    Write-LabLog "Restart after domain join done (domain: $($computerSystem.Domain))."
    exit 0
}
catch {
    Write-LabLog "ERROR: $($_.Exception.Message)"
    exit 1
}

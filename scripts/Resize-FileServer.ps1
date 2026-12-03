<#
.SYNOPSIS
    Shrinks the file server to its permanent size after the sample documents have been generated.

.DESCRIPTION
    Runs as a scheduled task (SYSTEM, at startup and every 15 minutes), registered by
    Initialize-FileServer.ps1 in phase Complete. The VM is deployed with more vCPUs so that
    the sample documents are created quickly, and is shrunk automatically afterwards.

    The size changes only when
      - the sample documents are finished (C:\ExchangeLab\sample-documents.json, State 'done'),
      - the setup is finished (marker fs-complete.done),
      - the update task is finished and no restart is pending,
      - the VM has been running for at least MinUptimeMinutes and no Run Command is running on it
        (no conflict with a running deployment).

    The managed identity of the VM sets the size (role 'Virtual Machine Contributor' only on
    this VM) through the ARM API. Azure restarts the VM once for this. Resizing without
    deallocation works only for sizes the current hardware cluster offers. If the target size is missing
    there (shown for Standard_B2s_v2 in the acceptance test of 2026-11-26), the script uses the 2-vCPU size
    of the same family (e.g. Standard_D4s_v5 -> Standard_D2s_v5), which the cluster almost always offers.
    Only if that is missing too, the VM stays unchanged and the log names the commands to run by hand.

    ASCII only (Windows PowerShell 5.1).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $TargetSize,

    # $true: shrink only after the sample documents are finished.
    [bool] $WaitForSampleDocuments = $true,

    [int] $MinUptimeMinutes = 30,

    [string] $UpdateTaskName = 'ExchangeLab-InitialUpdates'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$LabRoot = 'C:\ExchangeLab'
$LogDir = Join-Path $LabRoot 'Logs'
$LogFile = Join-Path $LogDir 'Resize-FileServer.log'
$StatusFile = Join-Path $LabRoot 'sample-documents.json'
$CompleteMarker = Join-Path $LabRoot 'fs-complete.done'
$ArmApiVersion = '2024-07-01'

New-Item -Path $LogDir -ItemType Directory -Force | Out-Null

function Write-LabLog {
    param([Parameter(Mandatory)][string] $Message)
    $line = '{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Message
    Add-Content -Path $LogFile -Value $line
    Write-Information -MessageData $line -InformationAction Continue
}

function Get-ComputeInfo {
    Invoke-RestMethod -Uri 'http://169.254.169.254/metadata/instance/compute?api-version=2021-02-01' -Headers @{ Metadata = 'true' } -TimeoutSec 15
}

function Get-ArmToken {
    $uri = 'http://169.254.169.254/metadata/identity/oauth2/token?api-version=2018-02-01&resource=https://management.azure.com/'
    (Invoke-RestMethod -Uri $uri -Headers @{ Metadata = 'true' } -TimeoutSec 15).access_token
}

function Get-WaitReason {
    # Returns the reason why the VM is not shrunk yet, or $null.
    if ($WaitForSampleDocuments) {
        if (-not (Test-Path -Path $StatusFile)) { return 'Sample documents not started yet' }
        $status = Get-Content -Path $StatusFile -Raw | ConvertFrom-Json
        if ($status.State -ne 'done') { return ('Sample documents: {0}, {1} of {2} GB' -f $status.State, $status.WrittenGB, $status.TargetGB) }
    }
    if (-not (Test-Path -Path $CompleteMarker)) { return 'Setup (Complete-FileServer) not finished yet' }
    if (Get-ScheduledTask -TaskName $UpdateTaskName -ErrorAction SilentlyContinue) { return "Update task $UpdateTaskName still running" }
    foreach ($key in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') {
        if (Test-Path -Path $key) { return 'Restart pending' }
    }
    $uptime = (Get-Date) - (Get-CimInstance -ClassName Win32_OperatingSystem).LastBootUpTime
    if ($uptime.TotalMinutes -lt $MinUptimeMinutes) { return ('VM running for only {0:N0} minutes' -f $uptime.TotalMinutes) }
    $null
}

try {
    $compute = Get-ComputeInfo
    # Fallback size: 2 vCPUs of the same family as the current size.
    $fallbackSize = $compute.vmSize -replace '^(Standard_[A-Za-z]+)\d+', '${1}2'
    if ($compute.vmSize -eq $TargetSize -or $compute.vmSize -eq $fallbackSize) {
        Write-Verbose -Message "Size $($compute.vmSize) already set."
        exit 0
    }
    $reason = Get-WaitReason
    if ($reason) {
        Write-LabLog "Waiting ($($compute.vmSize) -> $TargetSize): $reason."
        exit 0
    }

    $vmUri = 'https://management.azure.com/subscriptions/{0}/resourceGroups/{1}/providers/Microsoft.Compute/virtualMachines/{2}' -f $compute.subscriptionId, $compute.resourceGroupName, $compute.name
    $headers = @{ Authorization = "Bearer $(Get-ArmToken)" }

    # The restart of the resize would abort a running Run Command (e.g. from a repeated deployment).
    $runCommands = @((Invoke-RestMethod -Uri "$vmUri/runCommands?`$expand=instanceView&api-version=$ArmApiVersion" -Headers $headers -TimeoutSec 60).value)
    $busy = @($runCommands | Where-Object {
            $_.properties.provisioningState -notin 'Succeeded', 'Failed', 'Canceled' -or
            "$($_.properties.instanceView.executionState)" -in 'Pending', 'Running'
        } | ForEach-Object { $_.name })
    if ($busy) {
        Write-LabLog "Waiting ($($compute.vmSize) -> $TargetSize): Run Command $($busy -join ', ') running."
        exit 0
    }

    $available = @((Invoke-RestMethod -Uri "$vmUri/vmSizes?api-version=$ArmApiVersion" -Headers $headers -TimeoutSec 60).value.name)
    if ($available -contains $TargetSize) {
        $newSize = $TargetSize
    }
    elseif ($available -contains $fallbackSize) {
        $newSize = $fallbackSize
        Write-LabLog "Note: the current cluster does not offer $TargetSize, using $fallbackSize (same family as $($compute.vmSize))."
    }
    else {
        Write-LabLog ('WARNING: Neither {0} nor {4} is available in the current cluster, the VM stays {1}. By hand: az vm deallocate, az vm resize --size {0}, az vm start (-g {2} -n {3}).' -f $TargetSize, $compute.vmSize, $compute.resourceGroupName, $compute.name, $fallbackSize)
        exit 0
    }

    $body = @{ properties = @{ hardwareProfile = @{ vmSize = $newSize } } } | ConvertTo-Json -Depth 5
    Write-LabLog "Changing the size from $($compute.vmSize) to $newSize. Azure restarts the VM for this."
    Invoke-RestMethod -Method Patch -Uri "${vmUri}?api-version=$ArmApiVersion" -Headers $headers -Body $body -ContentType 'application/json' -TimeoutSec 120 | Out-Null
    exit 0
}
catch {
    Write-LabLog "ERROR: $($_.Exception.Message)"
    exit 0
}

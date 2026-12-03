<#
.SYNOPSIS
    Registers and starts the one-time update run (Update-LabServer.ps1) on a domain controller.

.DESCRIPTION
    Runs as Azure Managed Run Command (LocalSystem) at the end of the deployment (module lab-finalize), when Exchange,
    client and file server are finished. This way the restarts of the DCs no longer hit a VM that is joining or
    setting itself up. The task starts again after every restart until no updates are pending.

    Idempotent: if the update run has already begun (update-runs.txt) or is running, nothing changes.
    The script deliberately contains only ASCII characters (Windows PowerShell 5.1).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $UpdateScriptB64,

    [string] $TaskName = 'ExchangeLab-InitialUpdates'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$LabRoot = 'C:\ExchangeLab'
$LogDir = Join-Path $LabRoot 'Logs'
$ScriptDir = Join-Path $LabRoot 'Scripts'
New-Item -Path $LogDir, $ScriptDir -ItemType Directory -Force | Out-Null
$LogFile = Join-Path $LogDir 'Start-LabUpdate.log'

function Write-LabLog {
    param([Parameter(Mandatory)][string] $Message)
    $line = '{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Message
    Add-Content -Path $LogFile -Value $line
    Write-Information -MessageData $line -InformationAction Continue
}

try {
    $scriptPath = Join-Path $ScriptDir 'Update-LabServer.ps1'
    Set-Content -Path $scriptPath -Value ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($UpdateScriptB64))) -Encoding ASCII

    if (Test-Path -Path (Join-Path $LabRoot 'update-runs.txt')) {
        Write-LabLog 'Update run has already begun, nothing to do.'
        exit 0
    }
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($task -and $task.State -eq 'Running') {
        Write-LabLog "Update task $TaskName is already running."
        exit 0
    }

    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$scriptPath`" -TaskName $TaskName"
    $trigger = New-ScheduledTaskTrigger -AtStartup
    $trigger.Delay = 'PT5M'
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 4) -StartWhenAvailable
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName $TaskName
    Write-LabLog "Update task $TaskName registered and started."
    exit 0
}
catch {
    Write-LabLog "ERROR: $($_.Exception.Message)"
    exit 1
}

<#
.SYNOPSIS
    Installs all available updates once (Windows and Microsoft Update including the Exchange SU).

.DESCRIPTION
    Registered as a startup task (SYSTEM) on the DC and the Exchange server after the Exchange installation.
    Uses the Windows Update COM API and registers the Microsoft Update service first (for Exchange SUs).
    Restarts when needed and then runs again, at most MaxRuns times. Afterwards the task removes itself.
    Further updates are then the administrators' job (patch mode of the VMs is 'Manual').

    The script deliberately contains only ASCII characters (Windows PowerShell 5.1).
#>
[CmdletBinding()]
param(
    [string] $TaskName = 'ExchangeLab-InitialUpdates',

    [int] $MaxRuns = 4
)

$ErrorActionPreference = 'Stop'

$LabRoot = 'C:\ExchangeLab'
$LogDir = Join-Path $LabRoot 'Logs'
$CounterFile = Join-Path $LabRoot 'update-runs.txt'
$MicrosoftUpdateServiceId = '7971f918-a847-4430-9279-4a52d1efe18d'

New-Item -Path $LogDir -ItemType Directory -Force | Out-Null
$LogFile = Join-Path $LogDir 'Update-LabServer.log'

function Write-LabLog {
    param([Parameter(Mandatory)][string] $Message)
    $line = '{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Message
    Add-Content -Path $LogFile -Value $line
    Write-Information -MessageData $line -InformationAction Continue
}

function Unregister-UpdateTask {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Write-LabLog "Task $TaskName removed."
}

try {
    $run = 1
    if (Test-Path -Path $CounterFile) {
        $run = [int](Get-Content -Path $CounterFile -Raw) + 1
    }
    Set-Content -Path $CounterFile -Value $run -Encoding ASCII
    if ($run -gt $MaxRuns) {
        Write-LabLog "Maximum number of runs ($MaxRuns) reached."
        Unregister-UpdateTask
        exit 0
    }
    Write-LabLog "Update run $run of at most $MaxRuns."

    $serviceManager = New-Object -ComObject Microsoft.Update.ServiceManager
    $registered = @($serviceManager.Services | Where-Object { $_.ServiceID -eq $MicrosoftUpdateServiceId })
    if (-not $registered) {
        $serviceManager.AddService2($MicrosoftUpdateServiceId, 7, '') | Out-Null
        Write-LabLog 'Microsoft Update service registered.'
    }

    $session = New-Object -ComObject Microsoft.Update.Session
    $searcher = $session.CreateUpdateSearcher()
    $searcher.ServerSelection = 3
    $searcher.ServiceID = $MicrosoftUpdateServiceId

    # Without a pending restart search again at once: some updates appear only after others.
    for ($round = 1; $round -le 3; $round++) {
        $searchResult = $searcher.Search("IsInstalled=0 and IsHidden=0 and Type='Software'")
        if ($searchResult.Updates.Count -eq 0) {
            Write-LabLog 'No pending updates.'
            Unregister-UpdateTask
            exit 0
        }

        $updates = New-Object -ComObject Microsoft.Update.UpdateColl
        foreach ($update in $searchResult.Updates) {
            if (-not $update.EulaAccepted) {
                $update.AcceptEula()
            }
            Write-LabLog "Found: $($update.Title)"
            $updates.Add($update) | Out-Null
        }

        $downloader = $session.CreateUpdateDownloader()
        $downloader.Updates = $updates
        $downloader.Download() | Out-Null

        $installer = $session.CreateUpdateInstaller()
        $installer.Updates = $updates
        $installResult = $installer.Install()
        Write-LabLog "Installation finished, ResultCode $($installResult.ResultCode), restart required: $($installResult.RebootRequired)."

        if ($installResult.RebootRequired) {
            Write-LabLog 'Restart in 60 seconds, then the next run.'
            & shutdown.exe /r /t 60 /c 'ExchangeLab: restart after updates' /d p:2:17 | Out-Null
            exit 0
        }
    }
    Write-LabLog 'More updates are pending, next run at the next start.'
    exit 0
}
catch {
    Write-LabLog "ERROR: $($_.Exception.Message)"
    exit 1
}

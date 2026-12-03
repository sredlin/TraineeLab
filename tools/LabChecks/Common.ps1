# Shared functions of the lab check scripts (tools/LabChecks). Test-LabDeployment.ps1 puts $Lab in front
# (language, domains, options) and appends the role script; the whole runs by Run Command as SYSTEM
# under Windows PowerShell 5.1. Output one line per check: CHECK|<id>|OK|FAIL|PENDING|<detail>
#   OK      = met
#   FAIL    = error, the acceptance has not passed
#   PENDING = background work still running (update run, sample data, shrinking)
# ASCII characters only (Run Command reads UTF-8 without BOM as ANSI).

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$LabRoot = 'C:\ExchangeLab'
$Cultures = @{ de = 'de-DE'; en = 'en-GB' }

function Write-Check {
    param([Parameter(Mandatory)][string] $Id, [Parameter(Mandatory)][string] $State, [string] $Detail = '')
    $text = ($Detail -replace '[\r\n|]+', ' ').Trim()
    if ($text.Length -gt 220) { $text = $text.Substring(0, 217) + '...' }
    'CHECK|{0}|{1}|{2}' -f $Id, $State, $text
}

function Invoke-Check {
    # The check returns @(state, detail). An error in it gives FAIL, the other checks continue.
    # PendingReason: background work is running (e.g. update run with stopped services), a FAIL then counts as PENDING.
    param([Parameter(Mandatory)][string] $Id, [Parameter(Mandatory)][scriptblock] $ScriptBlock, [string] $PendingReason = '')
    try {
        $result = @(& $ScriptBlock)
        $state = $result[0]
        $detail = "$($result[1])"
    }
    catch {
        $state = 'FAIL'
        $detail = $_.Exception.Message
    }
    if ($state -eq 'FAIL' -and $PendingReason) {
        $state = 'PENDING'
        $detail = "${PendingReason}: $detail"
    }
    Write-Check -Id $Id -State $state -Detail $detail
}

function Test-RebootPending {
    (Test-Path -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
    (Test-Path -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
}

function Invoke-CommonCheck {
    # Checks for every lab VM: logs without WARNING/ERROR, locale, optionally update run and Lab-Info.
    param([switch] $UpdateRun, [switch] $LabInfo)

    Invoke-Check 'logs' {
        # Only lines written by the lab scripts: timestamp, optional [phase], then the marker. Logs of MSI, Burn
        # or Exchange setup in the same folder contain WARNING:/ERROR: of their own.
        $hits = @(Get-ChildItem -Path (Join-Path $LabRoot 'Logs') -Filter '*.log' -ErrorAction SilentlyContinue |
                Select-String -Pattern '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} (\[[^\]]*\] )?(WARNING|ERROR): ' -CaseSensitive)
        if (-not $hits) { return 'OK', 'no WARNING/ERROR' }
        $first = @($hits | Select-Object -First 2 | ForEach-Object { '{0}:{1} {2}' -f $_.Filename, $_.LineNumber, $_.Line.Trim() })
        'FAIL', ('{0} hits: {1}' -f $hits.Count, ($first -join ' || '))
    }

    Invoke-Check 'culture' {
        $culture = (Get-Culture).Name
        if ($culture -eq $Cultures[$Lab.Language]) { 'OK', $culture } else { 'FAIL', "locale $culture instead of $($Cultures[$Lab.Language])" }
    }

    if ($UpdateRun) {
        Invoke-Check 'updates' {
            $runs = Join-Path $LabRoot 'update-runs.txt'
            $task = Get-ScheduledTask -TaskName 'ExchangeLab-InitialUpdates' -ErrorAction SilentlyContinue
            if ($task) {
                $count = if (Test-Path -Path $runs) { (Get-Content -Path $runs -Raw).Trim() } else { 0 }
                return 'PENDING', "update run not finished yet (run $count, task $($task.State))"
            }
            if (-not (Test-Path -Path $runs)) { return 'FAIL', 'no update run (update-runs.txt and task missing)' }
            if (Test-RebootPending) { return 'PENDING', 'update run finished, restart pending' }
            $last = Get-Content -Path (Join-Path $LabRoot 'Logs\Update-LabServer.log') -Tail 1 -ErrorAction SilentlyContinue
            'OK', "done: $last"
        }
    }

    if ($LabInfo) {
        Invoke-Check 'labinfo' {
            $path = Join-Path $env:PUBLIC 'Desktop\Lab-Info.txt'
            if (-not (Test-Path -Path $path)) { return 'FAIL', 'Lab-Info.txt missing' }
            $text = Get-Content -Path $path -Raw
            if ($text -match '\{\d+[^}]*\}') { return 'FAIL', "open placeholder: $($Matches[0])" }
            'OK', ('{0} lines' -f @(Get-Content -Path $path).Count)
        }
    }
}

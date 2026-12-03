# Checks on the file server (runs after Common.ps1, see there).

Invoke-Check 'fs.complete' {
    if (Test-Path -Path (Join-Path $LabRoot 'fs-complete.done')) { 'OK', 'fs-complete.done' } else { 'FAIL', 'fs-complete.done missing (phase Complete not finished)' }
}

Invoke-Check 'fs.shares' {
    # Without administrative shares like F$.
    $shares = @(Get-SmbShare | Where-Object { $_.Path -like 'F:\*' -and -not $_.Name.EndsWith('$') })
    $withoutAbe = @($shares | Where-Object { "$($_.FolderEnumerationMode)" -ne 'AccessBased' })
    if ($shares.Count -lt 3) { return 'FAIL', "only $($shares.Count) shares on F:" }
    if ($withoutAbe) { return 'FAIL', "without access-based enumeration: $(@($withoutAbe | ForEach-Object Name) -join ', ')" }
    'OK', (@($shares | ForEach-Object Name) -join ', ')
}

Invoke-Check 'fs.legacy' {
    $markers = @(Get-ChildItem -Path $LabRoot -Filter 'fs-*.done' | ForEach-Object Name)
    if (-not ($markers | Where-Object { $_ -like 'fs-orphan-*' }) -or $markers -notcontains 'fs-owneronly.done') {
        return 'FAIL', "legacy issues incomplete (markers: $($markers -join ', '))"
    }
    'OK', ($markers -join ', ')
}

Invoke-Check 'fs.samples' {
    if ($Lab.FileServerPercent -le 0) { return 'OK', 'no sample data requested' }
    $statusFile = Join-Path $LabRoot 'sample-documents.json'
    if (-not (Test-Path -Path $statusFile)) { return 'PENDING', 'generator not started yet' }
    $status = Get-Content -Path $statusFile -Raw | ConvertFrom-Json
    $detail = '{0}: {1} of {2} GB, {3} files (as of {4})' -f $status.State, $status.WrittenGB, $status.TargetGB, $status.Files, $status.Updated
    if ($status.State -ne 'done') { return 'PENDING', $detail }
    $volume = Get-Volume -DriveLetter F
    $used = ($volume.Size - $volume.SizeRemaining) / $volume.Size * 100
    if ($used -lt $Lab.FileServerPercent - 10) { return 'FAIL', ('{0}; F: only {1:N0} % used' -f $detail, $used) }
    'OK', ('{0}; F: {1:N0} % used' -f $detail, $used)
}

Invoke-CommonCheck -UpdateRun -LabInfo

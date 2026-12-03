# Checks on the Windows 11 client (runs after Common.ps1, see there).

Invoke-Check 'cl.domain' {
    $system = Get-CimInstance -ClassName Win32_ComputerSystem
    if (-not $system.PartOfDomain) { return 'FAIL', 'not in the domain' }
    if (-not (Test-ComputerSecureChannel)) { return 'FAIL', "secure channel to $($system.Domain) broken" }
    'OK', $system.Domain
}

Invoke-Check 'cl.language' {
    # German with a language pack, English keeps the user interface of the image (en-US) with formats en-GB.
    $expected = @{ de = 'de-DE'; en = 'en-US' }[$Lab.Language]
    $ui = @(Get-SystemPreferredUILanguage)[0]
    if ($ui -ne $expected) { return 'FAIL', "display language $ui instead of $expected" }
    'OK', "display language $ui"
}

Invoke-Check 'cl.office' {
    $failed = Join-Path $LabRoot 'office-failed.txt'
    if (Test-Path -Path $failed) { return 'FAIL', "Office-Installation: $(Get-Content -Path $failed -Raw)" }
    if (-not (Test-Path -Path (Join-Path $env:ProgramFiles 'Microsoft Office\root\Office16\OUTLOOK.EXE'))) { return 'FAIL', 'Outlook missing' }
    $culture = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -ErrorAction SilentlyContinue).ClientCulture
    'OK', "Outlook installed ($culture)"
}

if ($Lab.RemoteDesktopManager) {
    Invoke-Check 'cl.rdm' {
        $failed = Join-Path $LabRoot 'rdm-failed.txt'
        if (Test-Path -Path $failed) { return 'FAIL', "Remote Desktop Manager: $(Get-Content -Path $failed -Raw)" }
        $exe = Get-ChildItem -Path (Join-Path $env:ProgramFiles 'Devolutions') -Filter 'RemoteDesktopManager.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $exe) { return 'FAIL', 'RemoteDesktopManager.exe missing' }
        $workspace = Join-Path $env:ProgramData 'TraineeLab\RemoteDesktopManager\Lab-Server.xml'
        if (-not (Test-Path -Path $workspace)) { return 'FAIL', 'Lab-Server.xml missing' }
        $xml = Get-Content -Path $workspace -Raw
        $missing = @('OWA', 'ECP' | Where-Object { $xml -notmatch "<Name>$_</Name>" })
        if ($missing) { return 'FAIL', "web entries missing in Lab-Server.xml: $($missing -join ', ')" }
        'OK', "version $($exe.VersionInfo.ProductVersion), Lab-Server with OWA and ECP"
    }
}

if ($Lab.WingetPackages) {
    Invoke-Check 'cl.winget' {
        $failed = Join-Path $LabRoot 'winget-failed.txt'
        if (Test-Path -Path $failed) { return 'FAIL', "winget: $(Get-Content -Path $failed -Raw)" }
        $resultFile = Join-Path $LabRoot 'winget-result.txt'
        if (-not (Test-Path -Path $resultFile)) { return 'FAIL', 'winget-result.txt missing' }
        $ok = @(Get-Content -Path $resultFile | Where-Object { $_ -like '*|Ok' } | ForEach-Object { $_.Split('|')[0] })
        $missing = @($Lab.WingetPackages.Split(',') | Where-Object { $ok -notcontains $_ })
        if ($missing) { return 'FAIL', "not installed: $($missing -join ', ')" }
        if (-not (Get-ScheduledTask -TaskName 'TraineeLab-WinGetUpdate' -ErrorAction SilentlyContinue)) { return 'FAIL', 'task TraineeLab-WinGetUpdate missing' }
        'OK', "$($ok -join ', '), Task TraineeLab-WinGetUpdate"
    }
}

Invoke-Check 'cl.rdp' {
    $members = @(Get-LocalGroupMember -SID 'S-1-5-32-555' | ForEach-Object { $_.SID.Value })
    if (-not ($members | Where-Object { $_ -like 'S-1-5-21-*-513' })) { return 'FAIL', 'Domain Users missing in Remote Desktop Users' }
    'OK', 'Domain Users in Remote Desktop Users'
}

Invoke-CommonCheck -LabInfo

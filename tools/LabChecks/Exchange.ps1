# Checks on the Exchange server (runs after Common.ps1, see there).

$updateRunning = [bool](Get-ScheduledTask -TaskName 'ExchangeLab-InitialUpdates' -ErrorAction SilentlyContinue)
# During the update run (the Exchange SU disables the services for a while) errors count as PENDING.
$pendingReason = if ($updateRunning) { 'update run' } else { '' }

Invoke-Check 'ex.installed' {
    if (Test-Path -Path (Join-Path $LabRoot 'exchange-install.done')) { 'OK', 'exchange-install.done' } else { 'FAIL', 'exchange-install.done missing' }
}

Invoke-Check 'ex.services' {
    $names = 'MSExchangeADTopology', 'MSExchangeIS', 'MSExchangeTransport', 'MSExchangeFrontEndTransport', 'MSExchangeServiceHost', 'MSExchangeRPC', 'W3SVC'
    $down = @($names | Where-Object { (Get-Service -Name $_ -ErrorAction SilentlyContinue).Status -ne 'Running' })
    if (-not $down) { return 'OK', "$($names.Count) services running" }
    # During the update run (Exchange SU) services are stopped for a while.
    if ($updateRunning) { return 'PENDING', "update run, services stopped: $($down -join ', ')" }
    'FAIL', "services not started: $($down -join ', ')"
}

$snapin = $false
try {
    Add-PSSnapin -Name Microsoft.Exchange.Management.PowerShell.SnapIn
    $snapin = $true
}
catch {
    $state = if ($updateRunning) { 'PENDING' } else { 'FAIL' }
    Write-Check -Id 'ex.powershell' -State $state -Detail "Exchange snap-in cannot be loaded: $($_.Exception.Message)"
}

if ($snapin) {
    Invoke-Check 'ex.mailboxes' -PendingReason $pendingReason -ScriptBlock {
        $users = @(Get-Mailbox -RecipientTypeDetails UserMailbox -ResultSize Unlimited | Where-Object { "$($_.OrganizationalUnit)" -like "*LEARN-$($Lab.Trainee)*" })
        $shared = @(Get-Mailbox -RecipientTypeDetails SharedMailbox -ResultSize Unlimited)
        $rooms = @(Get-Mailbox -RecipientTypeDetails RoomMailbox -ResultSize Unlimited)
        $groups = @(Get-DistributionGroup -ResultSize Unlimited)
        $contacts = @(Get-MailContact -ResultSize Unlimited)
        $detail = '{0} users, {1} shared, {2} rooms, {3} distribution groups, {4} contacts' -f $users.Count, $shared.Count, $rooms.Count, $groups.Count, $contacts.Count
        if ($users.Count -lt 28 -or -not $shared -or -not $rooms -or -not $groups -or -not $contacts) { return 'FAIL', $detail }
        'OK', $detail
    }

    Invoke-Check 'ex.language' -PendingReason $pendingReason -ScriptBlock {
        $expected = @{ de = 'de-DE'; en = 'en-GB' }[$Lab.Language]
        # Only the lab mailboxes in the company OU, not the admin account.
        $boxes = @(Get-Mailbox -RecipientTypeDetails UserMailbox, SharedMailbox, RoomMailbox -ResultSize Unlimited | Where-Object { "$($_.OrganizationalUnit)" -like "*LEARN-$($Lab.Trainee)*" })
        $wrong = @($boxes | Where-Object { "$((Get-MailboxRegionalConfiguration -Identity $_.Identity).Language)" -ne $expected })
        if ($wrong) { return 'FAIL', ('{0} of {1} mailboxes not {2}, e.g. {3}' -f $wrong.Count, $boxes.Count, $expected, $wrong[0].Alias) }
        'OK', "$($boxes.Count) mailboxes $expected"
    }

    Invoke-Check 'ex.certificate' -PendingReason $pendingReason -ScriptBlock {
        # What counts is the actual binding on 443 (Default Web Site), not the Services list.
        $binding = (& netsh.exe http show sslcert ipport=0.0.0.0:443) -join ' '
        $bound = [regex]::Match($binding, '\b[0-9a-fA-F]{40}\b').Value
        if (-not $bound) { return 'FAIL', 'no certificate bound to 0.0.0.0:443' }
        $certificate = Get-ExchangeCertificate -Server $env:COMPUTERNAME -Thumbprint $bound
        $detail = '{0}, {1}, valid until {2:yyyy-MM-dd}' -f $certificate.Subject, $certificate.Issuer, $certificate.NotAfter
        if (-not $Lab.LetsEncrypt) { return 'OK', $detail }
        $domains = @($certificate.CertificateDomains | ForEach-Object { "$_" })
        if ($certificate.IsSelfSigned -or ($domains -notcontains "*.$($Lab.Public)" -and $domains -notcontains "mail.$($Lab.Public)")) {
            return 'FAIL', "no Let's Encrypt certificate on 443: $detail"
        }
        if ("$($certificate.Services)" -notmatch 'SMTP') { return 'FAIL', "certificate not enabled for SMTP: $detail" }
        'OK', $detail
    }

    Invoke-Check 'ex.urls' -PendingReason $pendingReason -ScriptBlock {
        $owa = Get-OwaVirtualDirectory -Server $env:COMPUTERNAME
        $expected = "https://mail.$($Lab.Public)/owa"
        if ("$($owa.ExternalUrl)" -ne $expected) { return 'FAIL', "OWA ExternalUrl $($owa.ExternalUrl)" }
        'OK', $expected
    }
}

Invoke-Check 'ex.owa' {
    # Through split DNS to the internal IP. A staging certificate is not trusted, therefore curl -k
    # (a PowerShell callback for the certificate check is not reliable in the Run Command).
    $url = "https://mail.$($Lab.Public)/owa/healthcheck.htm"
    $code = "$(& curl.exe -k -s -o NUL -w '%{http_code}' --max-time 60 $url)"
    if ($code -eq '200') { return 'OK', "healthcheck.htm 200" }
    if ($updateRunning) { return 'PENDING', "update run: HTTP $code" }
    'FAIL', "$url returns HTTP $code"
}

Invoke-Check 'ex.maintenance' {
    if (Get-ScheduledTask -TaskName 'ExchangeLab-Maintenance' -ErrorAction SilentlyContinue) { 'OK', 'maintenance task registered' } else { 'FAIL', 'maintenance task missing' }
}

Invoke-CommonCheck -UpdateRun -LabInfo

<#
.SYNOPSIS
    Waits on the first DC until the second DC is completely ready (barrier in the deployment).

.DESCRIPTION
    Runs as Azure Managed Run Command (LocalSystem) on DC01 after DC02 has been promoted. Only then is
    DC02 added to the VNet as DNS server and the Exchange installation begins. It checks:
      - DC02 is a domain controller and has finished its setup (dc-ready.txt, SYSVOL ready)
      - shares NETLOGON and SYSVOL on DC02
      - DC02 knows the admin account (initial replication)
      - DNS on DC02 resolves the DC SRV record and the split DNS record mail.<public domain>
      - replication in both directions without errors

    After TimeoutMinutes the Run Command ends with an error and writes the last log lines of DC02.
    The script deliberately contains only ASCII characters (Windows PowerShell 5.1).
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', 'AdminPasswordB64', Justification = 'Run Command passes parameters only as strings; the value is Base64 and comes from protectedParameters.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'The password comes as a protectedParameter and is used only locally.')]
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $DomainName,

    [Parameter(Mandatory)]
    [string] $NetbiosName,

    [Parameter(Mandatory)]
    [string] $AdminUser,

    [Parameter(Mandatory)]
    [string] $SecondDcComputerName,

    [Parameter(Mandatory)]
    [string] $SecondDcIp,

    [Parameter(Mandatory)]
    [string] $PublicDomainName,

    [Parameter(Mandatory)]
    [string] $ExchangeIp,

    [Parameter(Mandatory)]
    [string] $AdminPasswordB64,

    [int] $TimeoutMinutes = 75
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$LogDir = 'C:\ExchangeLab\Logs'
New-Item -Path $LogDir -ItemType Directory -Force | Out-Null
$LogFile = Join-Path $LogDir 'Wait-SecondDomainController.log'
$FirstDc = "$env:COMPUTERNAME.$DomainName"
$SecondDc = "$SecondDcComputerName.$DomainName"

function Write-LabLog {
    param([Parameter(Mandatory)][string] $Message)
    $line = '{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Message
    Add-Content -Path $LogFile -Value $line
    Write-Information -MessageData $line -InformationAction Continue
}

function Get-ReplicationProblem {
    # Returns $null if the target DC has replicated inbound from the partner without errors, otherwise the reason.
    param([Parameter(Mandatory)][string] $Target, [Parameter(Mandatory)][string] $PartnerName, [Parameter(Mandatory)][pscredential] $Credential)
    $partners = @(Get-ADReplicationPartnerMetadata -Target $Target -Scope Server -Credential $Credential |
        Where-Object { $_.Partner -like "*,CN=$PartnerName,*" })
    if (-not $partners) { return "$Target has no inbound connection from $PartnerName yet" }
    foreach ($partner in $partners) {
        if ($partner.LastReplicationResult -ne 0) {
            return "$Target replicates from $PartnerName with error $($partner.LastReplicationResult) ($($partner.Partition))"
        }
        if (-not $partner.LastReplicationSuccess) {
            return "$Target has not yet replicated successfully from $PartnerName ($($partner.Partition))"
        }
    }
    $null
}

function Get-SecondDcProblem {
    param([Parameter(Mandatory)][pscredential] $Credential)

    $state = Invoke-Command -ComputerName $SecondDc -Credential $Credential -ScriptBlock {
        $netlogon = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Netlogon\Parameters' -ErrorAction SilentlyContinue
        [pscustomobject]@{
            DomainRole  = (Get-CimInstance -ClassName Win32_ComputerSystem).DomainRole
            Ready       = Test-Path -Path 'C:\ExchangeLab\dc-ready.txt'
            SysvolReady = [int]$netlogon.SysvolReady
            Shares      = @(Get-SmbShare -Name NETLOGON, SYSVOL -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
        }
    }
    if ($state.DomainRole -lt 4) { return "$SecondDc is not a domain controller yet (DomainRole $($state.DomainRole))" }
    if (-not $state.Ready) { return "$SecondDc has not finished its setup yet (dc-ready.txt missing)" }
    if ($state.SysvolReady -ne 1) { return "SYSVOL on $SecondDc is not ready yet" }
    if (@($state.Shares).Count -lt 2) { return "Shares NETLOGON/SYSVOL on $SecondDc missing (present: $(@($state.Shares) -join ', '))" }

    Get-ADUser -Identity $AdminUser -Server $SecondDc -Credential $Credential | Out-Null

    $srv = Resolve-DnsName -Name "_ldap._tcp.dc._msdcs.$DomainName" -Type SRV -Server $SecondDcIp -DnsOnly -ErrorAction SilentlyContinue
    if (-not ($srv | Where-Object Type -EQ 'SRV')) { return "DNS on $SecondDcIp does not resolve the SRV record of $DomainName yet" }
    $mail = Resolve-DnsName -Name "mail.$PublicDomainName" -Type A -Server $SecondDcIp -DnsOnly -ErrorAction SilentlyContinue
    if (($mail | Where-Object Type -EQ 'A').IPAddress -notcontains $ExchangeIp) { return "DNS on $SecondDcIp does not know mail.$PublicDomainName yet" }

    foreach ($pair in @(@($FirstDc, $SecondDcComputerName), @($SecondDc, $env:COMPUTERNAME))) {
        $problem = Get-ReplicationProblem -Target $pair[0] -PartnerName $pair[1] -Credential $Credential
        if ($problem) {
            # Otherwise the KCC creates new connections only after up to 15 minutes.
            & repadmin.exe /kcc $pair[0] | Out-Null
            return $problem
        }
    }
    $null
}

function Write-SecondDcLogTail {
    param([Parameter(Mandatory)][pscredential] $Credential)
    try {
        $tail = Invoke-Command -ComputerName $SecondDc -Credential $Credential -ScriptBlock {
            Get-ChildItem -Path 'C:\ExchangeLab\Logs' -Filter 'Install-DomainController-*.log' -ErrorAction SilentlyContinue |
                ForEach-Object { "--- $($_.Name)"; Get-Content -Path $_.FullName -Tail 15 }
        }
        foreach ($line in $tail) { Write-LabLog "  $line" }
    }
    catch {
        Write-LabLog "Logs of $SecondDc not readable: $($_.Exception.Message)"
    }
}

try {
    $password = ConvertTo-SecureString -String ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($AdminPasswordB64))) -AsPlainText -Force
    $credential = New-Object -TypeName System.Management.Automation.PSCredential -ArgumentList "$NetbiosName\$AdminUser", $password
    Import-Module -Name ActiveDirectory

    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    while ($true) {
        try {
            $reason = Get-SecondDcProblem -Credential $credential
        }
        catch {
            $reason = $_.Exception.Message
        }
        if (-not $reason) { break }
        if ((Get-Date) -gt $deadline) {
            Write-LabLog "ERROR: $SecondDc not ready after $TimeoutMinutes minutes: $reason"
            Write-SecondDcLogTail -Credential $credential
            exit 1
        }
        Write-LabLog "Waiting: $reason"
        Start-Sleep -Seconds 30
    }

    Write-LabLog "$SecondDc is ready: DC, SYSVOL, DNS and replication in both directions ok."
    exit 0
}
catch {
    Write-LabLog "ERROR: $($_.Exception.Message)"
    exit 1
}

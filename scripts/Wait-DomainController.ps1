<#
.SYNOPSIS
    Waits on the Exchange VM until the domain controller is completely ready.

.DESCRIPTION
    Runs as Azure Managed Run Command (LocalSystem) before the domain join.
    Renews the DHCP lease (new DNS server from the VNet) and checks in a loop:
      - the DNS server of the VM is the DC
      - SRV record _ldap._tcp.dc._msdcs.<Domain> resolves
      - split DNS record mail.<PublicDomainName> points to the Exchange IP (PostReboot phase of the DC finished)
      - LDAP bind with the domain admin works

    The script deliberately contains only ASCII characters (Windows PowerShell 5.1).
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', 'AdminPasswordB64', Justification = 'Run Command passes parameters only as strings; the value is Base64 and comes from protectedParameters.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingUsernameAndPasswordParams', '', Justification = 'Run Command cannot pass a PSCredential.')]
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $DomainName,

    [Parameter(Mandatory)]
    [string] $NetbiosName,

    [Parameter(Mandatory)]
    [string] $AdminUser,

    [Parameter(Mandatory)]
    [string] $AdminPasswordB64,

    [Parameter(Mandatory)]
    [string] $DcIp,

    [Parameter(Mandatory)]
    [string] $PublicDomainName,

    [Parameter(Mandatory)]
    [string] $ExchangeIp,

    [int] $TimeoutMinutes = 45
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$LogDir = 'C:\ExchangeLab\Logs'
New-Item -Path $LogDir -ItemType Directory -Force | Out-Null
$LogFile = Join-Path $LogDir 'Wait-DomainController.log'

function Write-LabLog {
    param([Parameter(Mandatory)][string] $Message)
    $line = '{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Message
    Add-Content -Path $LogFile -Value $line
    Write-Information -MessageData $line -InformationAction Continue
}

function Test-DomainControllerReady {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingPlainTextForPassword', 'Password', Justification = 'DirectoryEntry expects the password as a string.')]
    [CmdletBinding()]
    param([Parameter(Mandatory)][string] $Password)

    $dnsServers = (Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object ServerAddresses).ServerAddresses
    if ($dnsServers -notcontains $DcIp) {
        return "DNS server of the VM ($($dnsServers -join ', ')) does not contain the DC $DcIp yet."
    }

    $srv = Resolve-DnsName -Name "_ldap._tcp.dc._msdcs.$DomainName" -Type SRV -DnsOnly -ErrorAction SilentlyContinue
    if (-not ($srv | Where-Object Type -EQ 'SRV')) {
        return "SRV record for $DomainName does not resolve yet."
    }

    $mail = Resolve-DnsName -Name "mail.$PublicDomainName" -Type A -Server $DcIp -DnsOnly -ErrorAction SilentlyContinue
    if (($mail | Where-Object Type -EQ 'A').IPAddress -notcontains $ExchangeIp) {
        return "Split DNS record mail.$PublicDomainName does not point to $ExchangeIp yet."
    }

    # UPN instead of NETBIOS\user: from a computer outside the domain the bind with a NetBIOS prefix
    # against the domain FQDN fails (shown in a test deployment).
    $entry = New-Object -TypeName System.DirectoryServices.DirectoryEntry -ArgumentList "LDAP://$DomainName/RootDSE", "$AdminUser@$DomainName", $Password
    try {
        $entry.RefreshCache()
        $namingContext = $entry.Properties['defaultNamingContext'].Value
        if (-not $namingContext) {
            return 'LDAP bind returns no naming context.'
        }
    }
    catch {
        return "LDAP bind as $AdminUser@$DomainName failed: $($_.Exception.Message)"
    }
    finally {
        # psbase bypasses the DirectoryEntry adapter: otherwise PowerShell looks up "Dispose" as an AD attribute,
        # binds again for it and hides the actual message on an error.
        try { $entry.psbase.Dispose() } catch { Write-Verbose -Message "Dispose: $($_.Exception.Message)" }
    }

    return $null
}

try {
    $password = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($AdminPasswordB64))

    Write-LabLog 'Renewing the DHCP lease (DNS server from the VNet).'
    & ipconfig.exe /renew | Out-Null

    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    $lastRenew = Get-Date
    while ($true) {
        Clear-DnsClientCache
        try {
            $reason = Test-DomainControllerReady -Password $password
        }
        catch {
            $reason = $_.Exception.Message
        }

        if (-not $reason) {
            break
        }
        # The VNet DNS change reaches the VM only with a new DHCP lease.
        if ($reason -like 'DNS server of the VM*' -and (Get-Date) -gt $lastRenew.AddMinutes(2)) {
            Write-LabLog 'Renewing the DHCP lease again.'
            & ipconfig.exe /renew | Out-Null
            $lastRenew = Get-Date
        }
        if ((Get-Date) -gt $deadline) {
            throw "Domain controller not ready after $TimeoutMinutes minutes: $reason"
        }
        Write-LabLog "Waiting: $reason"
        Start-Sleep -Seconds 20
    }

    Write-LabLog "Domain controller for $DomainName is ready."
    exit 0
}
catch {
    Write-LabLog "ERROR: $($_.Exception.Message)"
    exit 1
}

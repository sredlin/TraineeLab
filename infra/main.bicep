metadata name = 'TraineeLab'
metadata description = 'Trainee lab of a fictional company in Azure: domain controller, Exchange Server SE and file server on Windows Server 2025 plus a Windows 11 client, fully configured (split DNS, certificate, URLs, mailboxes, sample data).'

targetScope = 'resourceGroup'

// ---------------------------------------------------------------------------------------------
// Parameter
// ---------------------------------------------------------------------------------------------

@description('Initials of the trainee (3 letters a-z, e.g. abc). Used for names such as vm-abc-dc01 and ABC-DC01, the AD domain abc.internal and the subdomain abc.lab.example.com when parentDnsZoneName is lab.example.com.')
@minLength(3)
@maxLength(3)
param trainee string

@description('Language of the lab data: de = Mustermann Medien GmbH (Berlin, Hamburg), en = Contoso Ltd (London, Manchester). Determines users, groups, shares, sample documents, VM locale and mailbox language.')
@allowed([
  'de'
  'en'
])
param labLanguage string = 'de'

@description('Azure region. Default: region of the resource group.')
param location string = resourceGroup().location

@description('Administrator of all VMs; after the promotion also the domain administrator.')
param adminUsername string = 'azadmin'

@description('Password of the administrator (also the DSRM password).')
@secure()
param adminPassword string

@description('Password of the lab users. Deliberately separate from the administrator password so that test accounts do not reveal the domain admin password. Exception: with clientRemoteDesktopManager, every user on the client can read the admin password.')
@secure()
param labUserPassword string

@description('Source for RDP to the Exchange server and the client, e.g. your own public IP as 203.0.113.10/32. The template rejects "*", "Any", "Internet" and every prefix ending in /0 (such as 0.0.0.0/0), because they open RDP to the whole internet.')
param allowedRdpSourcePrefix string

@description('Source for HTTP/HTTPS (OWA, ECP, Outlook, Autodiscover) to the Exchange server. Empty = same as RDP. "Internet" also makes ECP with the admin sign-in public, and also opens SMTP if smtpSourcePrefix is empty.')
param exchangePublishedSourcePrefix string = ''

@description('Source for SMTP (port 25) to the Exchange server. Empty = same as HTTP/HTTPS, including "Internet". For inbound mail from the internet, set it to "Internet" only after the update run.')
param smtpSourcePrefix string = ''

@description('Daily automatic shutdown and deallocation of the Exchange VM, second DC, client and file server, format HHmm, e.g. 1900 (time zone autoShutdownTimeZone). Required, cannot be turned off. The first DC is deliberately never deallocated automatically.')
@minLength(4)
@maxLength(4)
param autoShutdownTime string = '1900'

@description('Time zone of the shutdown time as a Windows time zone ID; Azure handles daylight saving time. Cities per ID: https://learn.microsoft.com/windows-hardware/manufacture/desktop/default-time-zones')
@allowed([
  'Hawaiian Standard Time' // UTC-10 Hawaii
  'Alaskan Standard Time' // UTC-09 Alaska
  'Pacific Standard Time' // UTC-08 Pacific Time (US & Canada)
  'US Mountain Standard Time' // UTC-07 Arizona
  'Mountain Standard Time' // UTC-07 Mountain Time (US & Canada)
  'Central Standard Time' // UTC-06 Central Time (US & Canada)
  'Central Standard Time (Mexico)' // UTC-06 Guadalajara, Mexico City, Monterrey
  'Eastern Standard Time' // UTC-05 Eastern Time (US & Canada)
  'SA Pacific Standard Time' // UTC-05 Bogota, Lima, Quito
  'Atlantic Standard Time' // UTC-04 Atlantic Time (Canada)
  'E. South America Standard Time' // UTC-03 Brasilia
  'Argentina Standard Time' // UTC-03 Buenos Aires
  'UTC' // UTC
  'GMT Standard Time' // UTC+00 Dublin, Edinburgh, Lisbon, London
  'Greenwich Standard Time' // UTC+00 Monrovia, Reykjavik
  'W. Europe Standard Time' // UTC+01 Amsterdam, Berlin, Bern, Rome, Stockholm, Vienna
  'Central Europe Standard Time' // UTC+01 Belgrade, Bratislava, Budapest, Ljubljana, Prague
  'Romance Standard Time' // UTC+01 Brussels, Copenhagen, Madrid, Paris
  'Central European Standard Time' // UTC+01 Sarajevo, Skopje, Warsaw, Zagreb
  'W. Central Africa Standard Time' // UTC+01 West Central Africa
  'GTB Standard Time' // UTC+02 Athens, Bucharest
  'FLE Standard Time' // UTC+02 Helsinki, Kyiv, Riga, Sofia, Tallinn, Vilnius
  'E. Europe Standard Time' // UTC+02 Chisinau
  'Israel Standard Time' // UTC+02 Jerusalem
  'Egypt Standard Time' // UTC+02 Cairo
  'South Africa Standard Time' // UTC+02 Harare, Pretoria
  'Turkey Standard Time' // UTC+03 Istanbul
  'Russian Standard Time' // UTC+03 Moscow, St. Petersburg
  'Arab Standard Time' // UTC+03 Kuwait, Riyadh
  'E. Africa Standard Time' // UTC+03 Nairobi
  'Arabian Standard Time' // UTC+04 Abu Dhabi, Muscat
  'Pakistan Standard Time' // UTC+05 Islamabad, Karachi
  'India Standard Time' // UTC+05:30 Chennai, Kolkata, Mumbai, New Delhi
  'SE Asia Standard Time' // UTC+07 Bangkok, Hanoi, Jakarta
  'China Standard Time' // UTC+08 Beijing, Hong Kong
  'Singapore Standard Time' // UTC+08 Kuala Lumpur, Singapore
  'Tokyo Standard Time' // UTC+09 Osaka, Sapporo, Tokyo
  'Korea Standard Time' // UTC+09 Seoul
  'AUS Eastern Standard Time' // UTC+10 Canberra, Melbourne, Sydney
  'New Zealand Standard Time' // UTC+12 Auckland, Wellington
])
param autoShutdownTimeZone string = 'W. Europe Standard Time'

@description('Parent public DNS zone for the subdomain delegation (name provided by the trainer). Created if it is missing; an existing zone stays unchanged.')
param parentDnsZoneName string

@description('Resource group of the parent DNS zone (same subscription, name provided by the trainer). Must exist.')
param parentDnsZoneResourceGroup string

@description('Download URL of the Exchange Server SE ISO (Microsoft Download Center, ID 108244).')
param exchangeIsoUri string = 'https://download.microsoft.com/download/ad9b1e53-f28e-4a82-987d-6c88803795b2/ExchangeServerSE-x64.iso'

@description('SHA256 of the Exchange ISO: checked before extracting, downloaded again on mismatch. With your own exchangeIsoUri, change it or leave it empty (no check).')
param exchangeIsoSha256 string = 'CD2B13F2C297187776AF4CFF3541B4BE3C677CF907CCA69D85AB0E2B70377BD1'

@description('Request a Let\'s Encrypt wildcard certificate through the managed identity (the deployer needs Owner on the resource group, or Contributor plus User Access Administrator).')
param enableLetsEncrypt bool = true

@description('Use Let\'s Encrypt staging (test CA), e.g. for test deployments.')
param letsEncryptStaging bool = false

@description('VM size of the domain controllers.')
@allowed([
  'Standard_B2ms'
  'Standard_D2s_v5'
])
param dcVmSize string = 'Standard_B2ms'

@description('Deploy a second domain controller (ABC-DC02 for initials abc) to practise replication, FSMO and DC failure. The first DC keeps running, DC02 shuts down with the Exchange VM.')
param deploySecondDc bool = false

@description('Deploy the Windows 11 client (ABC-CL01 for initials abc) with Microsoft 365 Apps, a domain member with its own public IP for RDP. Requires Windows licences with Multitenant Hosting Rights.')
param deployClient bool = true

@description('VM size of the Windows 11 client.')
@allowed([
  'Standard_B2ms'
  'Standard_D2s_v5'
])
param clientVmSize string = 'Standard_B2ms'

@description('SKU of the Windows 11 image (publisher MicrosoftWindowsDesktop, offer windows-11).')
param clientImageSku string = 'win11-25h2-ent'

@description('Microsoft 365 Apps on the client: O365ProPlusRetail = Apps for enterprise (M365 E3/E5), O365BusinessRetail = Apps for business (Business Standard/Premium). Activated with an account from the Microsoft 365 demo tenant.')
@allowed([
  'O365ProPlusRetail'
  'O365BusinessRetail'
])
param officeProductId string = 'O365ProPlusRetail'

@description('Devolutions Remote Desktop Manager Free on the client with ready-made RDP connections to all lab servers (domain admin, for every user on the client). Every user can read the admin password there; according to Devolutions, RDM Free is licensed for a single individual.')
param clientRemoteDesktopManager bool = true

@description('Tools installed with winget on the client, machine-wide in the latest version. A daily task (TraineeLab-WinGetUpdate) keeps them up to date. Empty = none.')
param clientWingetPackages array = [
  'Microsoft.VisualStudioCode'
]

@description('Deploy the file server (ABC-FS01 for initials abc): shares with AGDLP permissions, home folders, FSRM and deliberate legacy issues for exercises. No public IP.')
param deployFileServer bool = true

@description('VM size of the file server. More vCPUs generate the sample documents faster (see https://github.com/sredlin/TraineeLab/blob/main/docs/deployment.md). If it starts with a B size, it keeps that size.')
@allowed([
  'Standard_B2s_v2'
  'Standard_B2ms'
  'Standard_D2s_v5'
  'Standard_D4s_v5'
  'Standard_D8s_v5'
])
param fileServerVmSize string = 'Standard_D4s_v5'

// B2s_v2 statt B2ms: Die VM verkleinert sich im laufenden Betrieb, also nur auf Groessen ihres Hardware-Clusters.
// Die Dsv5-Cluster fuehren Bsv2, aber nicht die alte B-Serie (Testdeployment: B2ms nicht verfuegbar).
@description('Permanent size of the file server: after the sample documents and updates, the VM resizes itself to it. Empty = keeps fileServerVmSize. Needs Owner on the resource group (or Contributor plus User Access Administrator); without it, leave this empty.')
@allowed([
  ''
  'Standard_B2s_v2'
  'Standard_D2s_v5'
  'Standard_D4s_v5'
])
param fileServerFinalVmSize string = 'Standard_B2s_v2'

@description('Amount of sample documents (Word, Excel, PowerPoint, PDF) as a percentage of the file server data disk (256 GB), 0 = none. What is not finished during the deployment is created afterwards in the background.')
@minValue(0)
@maxValue(90)
param fileServerDataPercent int = 90

@description('VM size of the Exchange server (Microsoft recommends 128 GB RAM for production; 32 GB are enough for the lab).')
@allowed([
  'Standard_E4s_v5'
  'Standard_E8s_v5'
])
param exchangeVmSize string = 'Standard_E4s_v5'

@description('Additional tags.')
param tags object = {}

// ---------------------------------------------------------------------------------------------
// Variablen
// ---------------------------------------------------------------------------------------------

// Eingaben pruefen, die das Portal nicht pruefen kann (Bicep kennt kein Muster fuer Parameter). Die
// geprueften Werte ersetzen die Parameter ueberall; fail() bricht damit schon die Vorabpruefung des
// Deployments ab, bevor eine Ressource entsteht.
var letters = 'abcdefghijklmnopqrstuvwxyz'
var digits = '0123456789'
// Geprueft wird der kleingeschriebene Wert, aus dem auch traineeUpper entsteht (sonst kaemen Zeichen wie das
// Kelvin-Zeichen, das klein zu k wird, gross in Rechner- und NetBIOS-Namen).
var traineeInput = toLower(trainee)
var traineeIsLetters = empty(filter(range(0, length(traineeInput)), i => !contains(letters, substring(traineeInput, i, 1))))
var traineeLower = traineeIsLetters ? traineeInput : fail('trainee: use three letters a-z, e.g. abc. Digits, umlauts and other characters break computer, domain and DNS names')
// Offen ist jede Quelle ohne Einschraenkung: Dienstkennungen fuer alles und jedes Praefix mit Laenge 0.
var rdpSourceInput = trim(allowedRdpSourcePrefix)
var openSources = ['*', 'any', 'internet']
var rdpSourceIsOpen = contains(openSources, toLower(rdpSourceInput)) || contains(['0', '00'], last(split(rdpSourceInput, '/')))
var rdpSourcePrefix = rdpSourceIsOpen ? fail('allowedRdpSourcePrefix: "${rdpSourceInput}" opens RDP to the whole internet. Use your own public IP, e.g. 203.0.113.10/32') : rdpSourceInput
var shutdownIsDigits = empty(filter(range(0, length(autoShutdownTime)), i => !contains(digits, substring(autoShutdownTime, i, 1))))
// Ternaer statt &&: int() darf nur bei Ziffern laufen.
var shutdownIsTime = shutdownIsDigits ? int(substring(autoShutdownTime, 0, 2)) < 24 && int(substring(autoShutdownTime, 2, 2)) < 60 : false
var shutdownTime = shutdownIsTime ? autoShutdownTime : fail('autoShutdownTime: "${autoShutdownTime}" is not a time in HHmm format, e.g. 1900 for 7 pm')

var traineeUpper = toUpper(traineeLower)
// .internal ist von der ICANN fuer private Netze reserviert (2024) und wird nie oeffentlich vergeben.
var adDomainName = '${traineeLower}.internal'
var publicDomainName = '${traineeLower}.${parentDnsZoneName}'
var companyOu = 'LEARN-${traineeLower}'

var addressPrefix = '10.0.0.0/16'
var dcPrivateIp = '10.0.1.4'
var exchangePrivateIp = '10.0.1.5'
var dc2PrivateIp = '10.0.1.6'
var fileServerPrivateIp = '10.0.1.7'
var fileServerResizeTo = fileServerFinalVmSize == fileServerVmSize || startsWith(fileServerVmSize, 'Standard_B') ? '' : fileServerFinalVmSize
var clientPrivateIp = '10.0.1.10'

var names = {
  vnet: 'vnet-exlab-${traineeLower}'
  subnet: 'snet-servers'
  nsg: 'nsg-exlab-${traineeLower}'
  dcVm: 'vm-${traineeLower}-dc01'
  dcComputer: '${traineeUpper}-DC01'
  dc2Vm: 'vm-${traineeLower}-dc02'
  dc2Computer: '${traineeUpper}-DC02'
  exchangeVm: 'vm-${traineeLower}-ex01'
  exchangeComputer: '${traineeUpper}-EX01'
  exchangePublicIp: 'pip-${traineeLower}-ex01'
  clientVm: 'vm-${traineeLower}-cl01'
  clientComputer: '${traineeUpper}-CL01'
  clientPublicIp: 'pip-${traineeLower}-cl01'
  fsVm: 'vm-${traineeLower}-fs01'
  fsComputer: '${traineeUpper}-FS01'
}

// Einzige Quelle der Subnet-Definition: wird bei Erstanlage und DNS-Umstellung identisch verwendet.
// defaultOutboundAccess explizit true: der DC hat keine Public IP, braucht aber Aktivierung und Updates.
var subnets = [
  {
    name: names.subnet
    properties: {
      addressPrefix: '10.0.1.0/24'
      defaultOutboundAccess: true
      networkSecurityGroup: {
        id: resourceId('Microsoft.Network/networkSecurityGroups', names.nsg)
      }
    }
  }
]

var webSourcePrefix = empty(exchangePublishedSourcePrefix) ? rdpSourcePrefix : exchangePublishedSourcePrefix

var allTags = union(tags, {
  workload: 'exchange-lab'
  trainee: traineeLower
  managedBy: 'bicep'
})

// ---------------------------------------------------------------------------------------------
// Module
// ---------------------------------------------------------------------------------------------

module network 'modules/network.bicep' = {
  name: 'network'
  params: {
    location: location
    tags: allTags
    vnetName: names.vnet
    addressPrefix: addressPrefix
    subnets: subnets
    nsgName: names.nsg
    exchangePrivateIp: exchangePrivateIp
    allowedRdpSourcePrefix: rdpSourcePrefix
    exchangePublishedSourcePrefix: webSourcePrefix
    smtpSourcePrefix: empty(smtpSourcePrefix) ? webSourcePrefix : smtpSourcePrefix
    publicIpName: names.exchangePublicIp
    publicIpDnsLabel: 'mail-${traineeLower}-${take(uniqueString(resourceGroup().id), 6)}'
    deployClient: deployClient
    clientPrivateIp: clientPrivateIp
    clientPublicIpName: names.clientPublicIp
    clientPublicIpDnsLabel: 'cl-${traineeLower}-${take(uniqueString(resourceGroup().id), 6)}'
  }
}

module dnsZone 'modules/dns-zone.bicep' = {
  name: 'dns-zone'
  params: {
    tags: allTags
    zoneName: publicDomainName
    exchangePublicIp: network.outputs.publicIpAddress
  }
}

module dnsDelegation 'modules/dns-delegation.bicep' = {
  name: 'ns-delegation-${traineeLower}'
  scope: resourceGroup(parentDnsZoneResourceGroup)
  params: {
    parentZoneName: parentDnsZoneName
    childLabel: traineeLower
    nameServers: dnsZone.outputs.nameServers
  }
}

module domainController 'modules/domain-controller.bicep' = {
  name: 'domain-controller'
  params: {
    location: location
    tags: allTags
    vmName: names.dcVm
    computerName: names.dcComputer
    vmSize: dcVmSize
    subnetId: network.outputs.subnetId
    privateIp: dcPrivateIp
    adminUsername: adminUsername
    adminPassword: adminPassword
    domainName: adDomainName
    netbiosName: traineeUpper
    publicDomainName: publicDomainName
    exchangeIp: exchangePrivateIp
    labLanguage: labLanguage
  }
}

module exchangeServer 'modules/exchange-server.bicep' = {
  name: 'exchange-server'
  params: {
    location: location
    tags: allTags
    vmName: names.exchangeVm
    computerName: names.exchangeComputer
    vmSize: exchangeVmSize
    subnetId: network.outputs.subnetId
    privateIp: exchangePrivateIp
    publicIpId: network.outputs.publicIpId
    adminUsername: adminUsername
    adminPassword: adminPassword
    publicDomainName: publicDomainName
    exchangeIsoUri: exchangeIsoUri
    exchangeIsoSha256: exchangeIsoSha256
    enableLetsEncrypt: enableLetsEncrypt
    letsEncryptStaging: letsEncryptStaging
    labLanguage: labLanguage
  }
  // Zertifikat braucht Zone (Rollenzuweisung) und funktionierende Delegation.
  dependsOn: [
    dnsZone
    dnsDelegation
  ]
}

// Laeuft parallel zum ersten DC und wartet selbst (Run Command Wait-DomainController), bis dieser fertig ist.
module secondDomainController 'modules/domain-controller.bicep' = if (deploySecondDc) {
  name: 'domain-controller-2'
  params: {
    location: location
    tags: allTags
    vmName: names.dc2Vm
    computerName: names.dc2Computer
    vmSize: dcVmSize
    subnetId: network.outputs.subnetId
    privateIp: dc2PrivateIp
    adminUsername: adminUsername
    adminPassword: adminPassword
    domainName: adDomainName
    netbiosName: traineeUpper
    publicDomainName: publicDomainName
    exchangeIp: exchangePrivateIp
    mode: 'Replica'
    firstDcIp: dcPrivateIp
    labLanguage: labLanguage
  }
}

// Schranke: DC02 ist vollstaendig bereit (SYSVOL, DNS, Replikation), bevor er DNS-Server des VNets wird
// und die Exchange-Installation beginnt.
module dcReady 'modules/dc-ready.bicep' = if (deploySecondDc) {
  name: 'dc-ready'
  params: {
    location: location
    tags: allTags
    vmName: names.dcVm
    domainName: adDomainName
    netbiosName: traineeUpper
    adminUsername: adminUsername
    adminPassword: adminPassword
    secondDcComputerName: names.dc2Computer
    secondDcIp: dc2PrivateIp
    publicDomainName: publicDomainName
    exchangeIp: exchangePrivateIp
  }
  dependsOn: [
    domainController
    secondDomainController
  ]
}

module vnetDns 'modules/vnet-dns.bicep' = {
  name: 'vnet-dns'
  params: {
    location: location
    tags: allTags
    vnetName: names.vnet
    addressPrefix: addressPrefix
    subnets: subnets
    dnsServers: deploySecondDc ? [
      dcPrivateIp
      dc2PrivateIp
    ] : [
      dcPrivateIp
    ]
  }
  dependsOn: [
    domainController
    secondDomainController
    dcReady
  ]
}

module exchangeInstall 'modules/exchange-install.bicep' = {
  name: 'exchange-install'
  params: {
    location: location
    tags: allTags
    vmName: exchangeServer.outputs.vmName
    adminUsername: adminUsername
    adminPassword: adminPassword
    labUserPassword: labUserPassword
    domainName: adDomainName
    netbiosName: traineeUpper
    publicDomainName: publicDomainName
    companyOu: companyOu
    dcComputerName: names.dcComputer
    secondDcComputerName: deploySecondDc ? names.dc2Computer : ''
    clientComputerName: deployClient ? names.clientComputer : ''
    fileServerComputerName: deployFileServer ? names.fsComputer : ''
    dcIp: dcPrivateIp
    exchangeIp: exchangePrivateIp
    labLanguage: labLanguage
  }
  // Exchange-Setup erst, wenn alle DCs stehen, damit es keinen halb replizierten DC erwischt.
  dependsOn: [
    vnetDns
  ]
}

// Vorbereitung (Sprachpaket, Office) parallel zum DC-Aufbau, Beitritt erst nach der DNS-Umstellung.
module client 'modules/client.bicep' = if (deployClient) {
  name: 'client'
  params: {
    location: location
    tags: allTags
    vmName: names.clientVm
    computerName: names.clientComputer
    vmSize: clientVmSize
    subnetId: network.outputs.subnetId
    privateIp: clientPrivateIp
    publicIpId: network.outputs.clientPublicIpId
    adminUsername: adminUsername
    adminPassword: adminPassword
    imageSku: clientImageSku
    officeProductId: officeProductId
    installRemoteDesktopManager: clientRemoteDesktopManager
    wingetPackages: clientWingetPackages
    labLanguage: labLanguage
  }
}

module clientJoin 'modules/client-join.bicep' = if (deployClient) {
  name: 'client-join'
  params: {
    location: location
    tags: allTags
    vmName: names.clientVm
    adminUsername: adminUsername
    adminPassword: adminPassword
    domainName: adDomainName
    netbiosName: traineeUpper
    publicDomainName: publicDomainName
    dcIp: dcPrivateIp
    exchangeIp: exchangePrivateIp
    dcComputerName: names.dcComputer
    secondDcComputerName: deploySecondDc ? names.dc2Computer : ''
    exchangeComputerName: names.exchangeComputer
    fileServerComputerName: deployFileServer ? names.fsComputer : ''
    labLanguage: labLanguage
  }
  dependsOn: [
    client
    vnetDns
  ]
}

// Vorbereitung (Disk, Ordnergeruest) und Beispieldokumente parallel zum DC-Aufbau und zur Exchange-Installation,
// Beitritt erst danach und nach der DNS-Umstellung.
module fileServer 'modules/file-server.bicep' = if (deployFileServer) {
  name: 'file-server'
  params: {
    location: location
    tags: allTags
    vmName: names.fsVm
    computerName: names.fsComputer
    vmSize: fileServerVmSize
    subnetId: network.outputs.subnetId
    privateIp: fileServerPrivateIp
    adminUsername: adminUsername
    adminPassword: adminPassword
    sampleDataPercent: fileServerDataPercent
    finalVmSize: fileServerResizeTo
    labLanguage: labLanguage
  }
}

// Gruppen und Basisordner brauchen die Lab-Benutzer, die Phase Complete wartet selbst auf die Exchange-Installation.
module fileServerJoin 'modules/file-server-join.bicep' = if (deployFileServer) {
  name: 'file-server-join'
  params: {
    location: location
    tags: allTags
    vmName: names.fsVm
    adminUsername: adminUsername
    adminPassword: adminPassword
    domainName: adDomainName
    netbiosName: traineeUpper
    publicDomainName: publicDomainName
    companyOu: companyOu
    dcComputerName: names.dcComputer
    dcIp: dcPrivateIp
    exchangeIp: exchangePrivateIp
    finalVmSize: fileServerResizeTo
    waitForSampleDocuments: fileServerDataPercent > 0
    labLanguage: labLanguage
  }
  dependsOn: [
    fileServer
    vnetDns
  ]
}

// Update-Lauf der DCs erst ganz am Ende: Ihre Neustarts treffen keine VM mehr, die beitritt oder sich einrichtet.
module labFinalize 'modules/lab-finalize.bicep' = {
  name: 'lab-finalize'
  params: {
    location: location
    tags: allTags
    vmNames: deploySecondDc ? [
      names.dcVm
      names.dc2Vm
    ] : [
      names.dcVm
    ]
  }
  dependsOn: [
    exchangeInstall
    clientJoin
    fileServerJoin
    dcReady
  ]
}

// Auto-Shutdown erst als letzter Schritt nach lab-finalize: Ein spaet gestartetes Deployment wird nicht mitten in
// der Einrichtung abgeschaltet, die erste Abschaltung ist dann am Folgetag. Nacharbeiten im Gast (Update-Laeufe,
// Beispieldokumente) setzen nach einer Abschaltung beim naechsten Start fort.
module exchangeShutdown 'modules/auto-shutdown.bicep' = {
  name: 'auto-shutdown-${names.exchangeVm}'
  params: {
    location: location
    tags: allTags
    vmName: names.exchangeVm
    shutdownTime: shutdownTime
    timeZoneId: autoShutdownTimeZone
  }
  dependsOn: [
    labFinalize
  ]
}

// DC02 darf deallokiert werden: Beim Start holt er sich SYSVOL vom durchlaufenden ersten DC.
module secondDcShutdown 'modules/auto-shutdown.bicep' = if (deploySecondDc) {
  name: 'auto-shutdown-${names.dc2Vm}'
  params: {
    location: location
    tags: allTags
    vmName: names.dc2Vm
    shutdownTime: shutdownTime
    timeZoneId: autoShutdownTimeZone
  }
  dependsOn: [
    labFinalize
  ]
}

module clientShutdown 'modules/auto-shutdown.bicep' = if (deployClient) {
  name: 'auto-shutdown-${names.clientVm}'
  params: {
    location: location
    tags: allTags
    vmName: names.clientVm
    shutdownTime: shutdownTime
    timeZoneId: autoShutdownTimeZone
  }
  dependsOn: [
    labFinalize
  ]
}

module fileServerShutdown 'modules/auto-shutdown.bicep' = if (deployFileServer) {
  name: 'auto-shutdown-${names.fsVm}'
  params: {
    location: location
    tags: allTags
    vmName: names.fsVm
    shutdownTime: shutdownTime
    timeZoneId: autoShutdownTimeZone
  }
  dependsOn: [
    labFinalize
  ]
}

// ---------------------------------------------------------------------------------------------
// Ausgaben
// ---------------------------------------------------------------------------------------------

output owaUrl string = 'https://mail.${publicDomainName}/owa'
output rdpHost string = network.outputs.publicIpFqdn
output adDomain string = adDomainName
output publicDomain string = publicDomainName
output clientRdpHost string = deployClient ? network.outputs.clientPublicIpFqdn : ''
output fileServerUnc string = deployFileServer ? '\\\\${names.fsComputer}' : ''

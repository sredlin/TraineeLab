// Public DNS zone of the trainee (<trainee>.<parent>) with the Exchange records.

@description('Tags for all resources.')
param tags object

@description('Name of the zone, e.g. abc.lab.example.com.')
param zoneName string

@description('Public IP of the Exchange server.')
param exchangePublicIp string

resource zone 'Microsoft.Network/dnsZones@2018-05-01' = {
  name: zoneName
  location: 'global'
  tags: tags
  properties: {
    zoneType: 'Public'
  }
}

resource mailRecord 'Microsoft.Network/dnsZones/A@2018-05-01' = {
  parent: zone
  name: 'mail'
  properties: {
    TTL: 300
    ARecords: [
      {
        ipv4Address: exchangePublicIp
      }
    ]
  }
}

resource autodiscoverRecord 'Microsoft.Network/dnsZones/CNAME@2018-05-01' = {
  parent: zone
  name: 'autodiscover'
  properties: {
    TTL: 300
    CNAMERecord: {
      cname: 'mail.${zoneName}'
    }
  }
}

resource mxRecord 'Microsoft.Network/dnsZones/MX@2018-05-01' = {
  parent: zone
  name: '@'
  properties: {
    TTL: 300
    MXRecords: [
      {
        preference: 10
        exchange: 'mail.${zoneName}'
      }
    ]
  }
}

// SPF: only the MX host may send for the domain. Outbound mail from Azure goes only through a smart host anyway.
resource spfRecord 'Microsoft.Network/dnsZones/TXT@2018-05-01' = {
  parent: zone
  name: '@'
  properties: {
    TTL: 300
    TXTRecords: [
      {
        value: [
          'v=spf1 mx -all'
        ]
      }
    ]
  }
}

// DMARC only in monitoring mode, so that exercises on mail hygiene can build on it.
resource dmarcRecord 'Microsoft.Network/dnsZones/TXT@2018-05-01' = {
  parent: zone
  name: '_dmarc'
  properties: {
    TTL: 300
    TXTRecords: [
      {
        value: [
          'v=DMARC1; p=none'
        ]
      }
    ]
  }
}

output zoneId string = zone.id
output nameServers array = zone.properties.nameServers

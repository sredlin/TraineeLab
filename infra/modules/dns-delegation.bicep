// Delegates the subdomain of the trainee in the parent zone (scope: resource group of the parent zone).
// The parent zone is only created if it is missing. An existing zone stays unchanged,
// each deployment only adds the NS record of the subdomain.

@description('Name of the parent zone, e.g. lab.example.com.')
param parentZoneName string

@description('Label of the subdomain, e.g. abc.')
param childLabel string

@description('Name servers of the delegated zone.')
param nameServers array

// No tags: the zone is shared by all trainees.
@onlyIfNotExists()
resource parentZone 'Microsoft.Network/dnsZones@2018-05-01' = {
  name: parentZoneName
  location: 'global'
  properties: {
    zoneType: 'Public'
  }
}

resource delegation 'Microsoft.Network/dnsZones/NS@2018-05-01' = {
  parent: parentZone
  name: childLabel
  properties: {
    TTL: 300
    NSRecords: [
      for server in nameServers: {
        nsdname: server
      }
    ]
  }
}

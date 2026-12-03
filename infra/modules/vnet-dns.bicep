// Switches the DNS server of the VNet to the domain controller as soon as it is promoted.
// Replaces the former VirtualNetwork.json. The subnets come from the same variable as for the
// first creation, so that NSG association and outbound setting are not lost.

@description('Azure region.')
param location string

@description('Tags for all resources.')
param tags object

@description('Name of the virtual network.')
param vnetName string

@description('Address space of the VNet.')
param addressPrefix string

@description('Subnet definitions (identical to modules/network.bicep).')
param subnets array

@description('DNS servers for the VNet.')
param dnsServers array

resource vnet 'Microsoft.Network/virtualNetworks@2025-05-01' = {
  name: vnetName
  location: location
  tags: tags
  properties: {
    addressSpace: {
      addressPrefixes: [
        addressPrefix
      ]
    }
    dhcpOptions: {
      dnsServers: dnsServers
    }
    subnets: subnets
  }
}

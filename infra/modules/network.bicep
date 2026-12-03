// Network of the lab: NSG, VNet with one subnet, public IP for the Exchange server and optionally for the client.

@description('Azure region.')
param location string

@description('Tags for all resources.')
param tags object

@description('Name of the virtual network.')
param vnetName string

@description('Address space of the VNet.')
param addressPrefix string

@description('Subnet definitions. Identical to the later DNS switch (modules/vnet-dns.bicep), so that NSG and outbound setting are kept.')
param subnets array

@description('Name of the network security group.')
param nsgName string

@description('Private IP of the Exchange server (target of the inbound rules).')
param exchangePrivateIp string

@description('Source for RDP (e.g. your own public IP/32).')
param allowedRdpSourcePrefix string

@description('Source for HTTP and HTTPS to the Exchange server.')
param exchangePublishedSourcePrefix string

@description('Source for SMTP to the Exchange server. Separate from HTTP/HTTPS, so that inbound mail from the internet does not also make ECP public.')
param smtpSourcePrefix string

@description('Name of the public IP of the Exchange server.')
param publicIpName string

@description('DNS label of the public IP (<label>.<region>.cloudapp.azure.com).')
param publicIpDnsLabel string

@description('Deploy the Windows 11 client (own public IP and RDP rule).')
param deployClient bool

@description('Private IP of the client (target of the RDP rule).')
param clientPrivateIp string

@description('Name of the public IP of the client.')
param clientPublicIpName string

@description('DNS label of the public IP of the client.')
param clientPublicIpDnsLabel string

var clientRules = deployClient ? [
  {
    name: 'Allow-RDP-Client'
    properties: {
      description: 'RDP to the Windows 11 client (e.g. as a lab user for Outlook tests), only from the allowed source.'
      priority: 105
      direction: 'Inbound'
      access: 'Allow'
      protocol: 'Tcp'
      sourceAddressPrefix: allowedRdpSourcePrefix
      sourcePortRange: '*'
      destinationAddressPrefix: clientPrivateIp
      destinationPortRange: '3389'
    }
  }
] : []

resource nsg 'Microsoft.Network/networkSecurityGroups@2025-05-01' = {
  name: nsgName
  location: location
  tags: tags
  properties: {
    securityRules: concat([
      {
        name: 'Allow-RDP-Exchange'
        properties: {
          description: 'RDP to the Exchange server (jump host for the DC), only from the allowed source.'
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: allowedRdpSourcePrefix
          sourcePortRange: '*'
          destinationAddressPrefix: exchangePrivateIp
          destinationPortRange: '3389'
        }
      }
      {
        name: 'Allow-Exchange-Web'
        properties: {
          description: 'HTTP (redirect) and HTTPS to the Exchange server (OWA, ECP, Outlook, Autodiscover).'
          priority: 110
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: exchangePublishedSourcePrefix
          sourcePortRange: '*'
          destinationAddressPrefix: exchangePrivateIp
          destinationPortRanges: [
            '80'
            '443'
          ]
        }
      }
      {
        name: 'Allow-Exchange-SMTP'
        properties: {
          description: 'SMTP to the Exchange server (inbound mail).'
          priority: 120
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: smtpSourcePrefix
          sourcePortRange: '*'
          destinationAddressPrefix: exchangePrivateIp
          destinationPortRange: '25'
        }
      }
    ], clientRules)
  }
}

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
    subnets: subnets
  }
  dependsOn: [
    nsg
  ]
}

resource publicIp 'Microsoft.Network/publicIPAddresses@2025-05-01' = {
  name: publicIpName
  location: location
  tags: tags
  sku: {
    name: 'Standard'
    tier: 'Regional'
  }
  properties: {
    publicIPAllocationMethod: 'Static'
    publicIPAddressVersion: 'IPv4'
    dnsSettings: {
      domainNameLabel: publicIpDnsLabel
    }
  }
}

resource clientPublicIp 'Microsoft.Network/publicIPAddresses@2025-05-01' = if (deployClient) {
  name: clientPublicIpName
  location: location
  tags: tags
  sku: {
    name: 'Standard'
    tier: 'Regional'
  }
  properties: {
    publicIPAllocationMethod: 'Static'
    publicIPAddressVersion: 'IPv4'
    dnsSettings: {
      domainNameLabel: clientPublicIpDnsLabel
    }
  }
}

output subnetId string = vnet.properties.subnets[0].id
output publicIpId string = publicIp.id
output publicIpAddress string = publicIp.properties.ipAddress
output publicIpFqdn string = publicIp.properties.dnsSettings.fqdn
output clientPublicIpId string = deployClient ? clientPublicIp.id : ''
output clientPublicIpFqdn string = deployClient ? clientPublicIp!.properties.dnsSettings.fqdn : ''

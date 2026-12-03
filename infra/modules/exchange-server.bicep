// Exchange server (base system): Windows Server 2025, Premium Storage for OS (binaries, transport DB)
// and data (databases, logs) as required for Exchange in Azure, system-assigned managed identity
// for Let's Encrypt, preparation by Run Command (runs in parallel to the DC build).

@description('Azure region.')
param location string

@description('Tags for all resources.')
param tags object

@description('Name of the VM resource.')
param vmName string

@description('Windows computer name (max. 15 characters).')
@maxLength(15)
param computerName string

@description('VM size.')
param vmSize string

@description('Subnet ID.')
param subnetId string

@description('Static private IP of the Exchange server.')
param privateIp string

@description('ID of the public IP.')
param publicIpId string

@description('Local administrator.')
param adminUsername string

@description('Password of the local administrator.')
@secure()
param adminPassword string

@description('Public domain of the trainee, e.g. abc.lab.example.com (also the name of the DNS zone).')
param publicDomainName string

@description('Download URL of the Exchange Server SE ISO.')
param exchangeIsoUri string

@description('SHA256 of the Exchange ISO, empty = no check.')
param exchangeIsoSha256 string

@description('Request a Let\'s Encrypt certificate through the managed identity.')
param enableLetsEncrypt bool

@description('Use Let\'s Encrypt staging (test CA) instead of production.')
param letsEncryptStaging bool

@description('Language of the lab data (de, en): locale of the VM.')
param labLanguage string

// Built-in role "DNS Zone Contributor"
var dnsZoneContributorRoleId = 'befefa01-2a29-4197-83a8-272ff33ce314'

resource zone 'Microsoft.Network/dnsZones@2018-05-01' existing = {
  name: publicDomainName
}

resource nic 'Microsoft.Network/networkInterfaces@2025-05-01' = {
  name: 'nic-${vmName}'
  location: location
  tags: tags
  properties: {
    enableAcceleratedNetworking: true
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          privateIPAllocationMethod: 'Static'
          privateIPAddress: privateIp
          subnet: {
            id: subnetId
          }
          publicIPAddress: {
            id: publicIpId
          }
        }
      }
    ]
  }
}

resource vm 'Microsoft.Compute/virtualMachines@2025-04-01' = {
  name: vmName
  location: location
  tags: tags
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }
    // LabUsers.psd1 of the lab language for Install-ExchangeServer (readable by IMDS). As a Run Command parameter
    // the command line would be too long (Windows limit 32,767 characters).
    userData: base64(labLanguage == 'en' ? loadTextContent('../../scripts/data/en/LabUsers.psd1') : loadTextContent('../../scripts/data/de/LabUsers.psd1'))
    securityProfile: {
      securityType: 'TrustedLaunch'
      uefiSettings: {
        secureBootEnabled: true
        vTpmEnabled: true
      }
    }
    osProfile: {
      computerName: computerName
      adminUsername: adminUsername
      adminPassword: adminPassword
      windowsConfiguration: {
        provisionVMAgent: true
        timeZone: 'W. Europe Standard Time'
        // Updates during the build would disturb the Exchange installation.
        enableAutomaticUpdates: false
        patchSettings: {
          patchMode: 'Manual'
          assessmentMode: 'ImageDefault'
        }
      }
    }
    storageProfile: {
      imageReference: {
        publisher: 'MicrosoftWindowsServer'
        offer: 'WindowsServer'
        sku: '2025-datacenter-g2'
        version: 'latest'
      }
      osDisk: {
        name: 'osdisk-${vmName}'
        createOption: 'FromImage'
        caching: 'ReadWrite'
        diskSizeGB: 128
        deleteOption: 'Delete'
        managedDisk: {
          storageAccountType: 'Premium_LRS'
        }
      }
      dataDisks: [
        {
          name: 'disk-${vmName}-data'
          lun: 0
          createOption: 'Empty'
          diskSizeGB: 128
          caching: 'None'
          deleteOption: 'Delete'
          managedDisk: {
            storageAccountType: 'Premium_LRS'
          }
        }
      ]
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: nic.id
          properties: {
            deleteOption: 'Delete'
          }
        }
      ]
    }
    diagnosticsProfile: {
      bootDiagnostics: {
        enabled: true
      }
    }
  }
}

resource dnsZoneContributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (enableLetsEncrypt) {
  name: guid(zone.id, vm.id, dnsZoneContributorRoleId)
  scope: zone
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', dnsZoneContributorRoleId)
    principalId: vm.identity.principalId
    principalType: 'ServicePrincipal'
    description: 'Let\'s Encrypt DNS challenge of the Exchange VM ${vmName}'
  }
}

resource initializeExchangeServer 'Microsoft.Compute/virtualMachines/runCommands@2025-04-01' = {
  parent: vm
  name: 'Initialize-ExchangeServer'
  location: location
  tags: tags
  properties: {
    source: {
      script: loadTextContent('../../scripts/Initialize-ExchangeServer.ps1')
    }
    // An empty value would be passed as a parameter without an argument, so IsoSha256 only when needed.
    parameters: concat([
      {
        name: 'PublicDomainName'
        value: publicDomainName
      }
      {
        name: 'IsoUri'
        value: exchangeIsoUri
      }
      {
        name: 'SubscriptionId'
        value: subscription().subscriptionId
      }
      {
        name: 'EnableLetsEncrypt'
        value: toLower(string(enableLetsEncrypt))
      }
      {
        name: 'LetsEncryptStaging'
        value: toLower(string(letsEncryptStaging))
      }
      {
        name: 'LabLanguage'
        value: labLanguage
      }
    ], empty(exchangeIsoSha256) ? [] : [
      {
        name: 'IsoSha256'
        value: exchangeIsoSha256
      }
    ])
    asyncExecution: false
    timeoutInSeconds: 5400
    treatFailureAsDeploymentFailure: true
  }
  dependsOn: [
    dnsZoneContributor
  ]
}

output vmName string = vm.name

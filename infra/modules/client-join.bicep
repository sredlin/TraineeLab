// Windows 11 client (domain join): wait for the DC, join, follow-up work (RDP for lab users,
// Lab-Info, connections in Remote Desktop Manager). Own module, so that it starts only after the DC build and
// the DNS switch of the VNet.
// The Exchange installation then moves the computer into the client OU of the lab structure.

@description('Azure region.')
param location string

@description('Tags for all resources.')
param tags object

@description('Name of the existing client VM.')
param vmName string

@description('Domain administrator (without domain prefix).')
param adminUsername string

@description('Password of the domain administrator.')
@secure()
param adminPassword string

@description('FQDN of the AD domain.')
param domainName string

@description('NetBIOS name of the AD domain.')
param netbiosName string

@description('Public domain of the trainee.')
param publicDomainName string

@description('Private IP of the first domain controller.')
param dcIp string

@description('Private IP of the Exchange server.')
param exchangeIp string

@description('Computer name of the first domain controller (connection in Remote Desktop Manager).')
param dcComputerName string

@description('Computer name of the second domain controller. Empty = no DC02.')
param secondDcComputerName string = ''

@description('Computer name of the Exchange server (connection in Remote Desktop Manager).')
param exchangeComputerName string

@description('Computer name of the optional file server for Lab-Info.txt and Remote Desktop Manager. Empty = no file server.')
param fileServerComputerName string = ''

@description('Language of the lab data (de, en): Lab-Info.txt.')
param labLanguage string

resource vm 'Microsoft.Compute/virtualMachines@2025-04-01' existing = {
  name: vmName
}

resource waitDomainController 'Microsoft.Compute/virtualMachines/runCommands@2025-04-01' = {
  parent: vm
  name: 'Wait-DomainController'
  location: location
  tags: tags
  properties: {
    source: {
      script: loadTextContent('../../scripts/Wait-DomainController.ps1')
    }
    parameters: [
      {
        name: 'DomainName'
        value: domainName
      }
      {
        name: 'NetbiosName'
        value: netbiosName
      }
      {
        name: 'AdminUser'
        value: adminUsername
      }
      {
        name: 'DcIp'
        value: dcIp
      }
      {
        name: 'PublicDomainName'
        value: publicDomainName
      }
      {
        name: 'ExchangeIp'
        value: exchangeIp
      }
    ]
    protectedParameters: [
      {
        name: 'AdminPasswordB64'
        value: base64(adminPassword)
      }
    ]
    asyncExecution: false
    timeoutInSeconds: 3600
    treatFailureAsDeploymentFailure: true
  }
}

resource joinDomain 'Microsoft.Compute/virtualMachines/extensions@2025-04-01' = {
  parent: vm
  name: 'JoinDomain'
  location: location
  tags: tags
  properties: {
    publisher: 'Microsoft.Compute'
    type: 'JsonADDomainExtension'
    typeHandlerVersion: '1.3'
    autoUpgradeMinorVersion: true
    settings: {
      Name: domainName
      // UPN format: NETBIOS\user fails from computers outside the domain.
      User: '${adminUsername}@${domainName}'
      Restart: 'true'
      Options: 3
    }
    protectedSettings: {
      Password: adminPassword
    }
  }
  dependsOn: [
    waitDomainController
  ]
}

// The extension restarts the VM only after its success message. This Run Command may be aborted by the restart
// (no deployment error), so that the next Run Command surely starts only afterwards.
resource waitJoinReboot 'Microsoft.Compute/virtualMachines/runCommands@2025-04-01' = {
  parent: vm
  name: 'Wait-DomainJoinReboot'
  location: location
  tags: tags
  properties: {
    source: {
      script: loadTextContent('../../scripts/Wait-DomainJoinReboot.ps1')
    }
    asyncExecution: false
    timeoutInSeconds: 1200
    treatFailureAsDeploymentFailure: false
  }
  dependsOn: [
    joinDomain
  ]
}

resource completeClient 'Microsoft.Compute/virtualMachines/runCommands@2025-04-01' = {
  parent: vm
  name: 'Complete-LabClient'
  location: location
  tags: tags
  properties: {
    source: {
      script: loadTextContent('../../scripts/Initialize-LabClient.ps1')
    }
    // Empty values would be passed as parameters without an argument, so optional values only when needed.
    parameters: concat([
      {
        name: 'Phase'
        value: 'Complete'
      }
      {
        name: 'DomainName'
        value: domainName
      }
      {
        name: 'NetbiosName'
        value: netbiosName
      }
      {
        name: 'PublicDomainName'
        value: publicDomainName
      }
      {
        name: 'AdminUser'
        value: adminUsername
      }
      {
        name: 'DcComputerName'
        value: dcComputerName
      }
      {
        name: 'ExchangeComputerName'
        value: exchangeComputerName
      }
      {
        name: 'LabLanguage'
        value: labLanguage
      }
    ], empty(secondDcComputerName) ? [] : [
      {
        name: 'SecondDcComputerName'
        value: secondDcComputerName
      }
    ], empty(fileServerComputerName) ? [] : [
      {
        name: 'FileServerComputerName'
        value: fileServerComputerName
      }
    ])
    // For the connections in Remote Desktop Manager (domain admin, for all users on the client).
    protectedParameters: [
      {
        name: 'AdminPasswordB64'
        value: base64(adminPassword)
      }
    ]
    asyncExecution: false
    timeoutInSeconds: 3600
    treatFailureAsDeploymentFailure: true
  }
  dependsOn: [
    waitJoinReboot
  ]
}

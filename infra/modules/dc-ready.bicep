// Barrier for the second DC: a Run Command on the first DC waits until DC02 is completely ready
// (DC, SYSVOL, DNS, replication in both directions). Only then the deployment enters DC02 as DNS server
// in the VNet and starts the Exchange installation. Fails after 75 minutes with the log of DC02.

@description('Azure region.')
param location string

@description('Tags for all resources.')
param tags object

@description('Name of the VM of the first DC (runs the check).')
param vmName string

@description('FQDN of the AD domain.')
param domainName string

@description('NetBIOS name of the AD domain.')
param netbiosName string

@description('Domain administrator.')
param adminUsername string

@description('Password of the domain administrator.')
@secure()
param adminPassword string

@description('Computer name of the second DC.')
param secondDcComputerName string

@description('Private IP of the second DC.')
param secondDcIp string

@description('Public domain of the trainee (split DNS).')
param publicDomainName string

@description('Private IP of the Exchange server (split DNS).')
param exchangeIp string

resource vm 'Microsoft.Compute/virtualMachines@2025-04-01' existing = {
  name: vmName
}

resource waitSecondDc 'Microsoft.Compute/virtualMachines/runCommands@2025-04-01' = {
  parent: vm
  name: 'Wait-SecondDomainController'
  location: location
  tags: tags
  properties: {
    source: {
      script: loadTextContent('../../scripts/Wait-SecondDomainController.ps1')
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
        name: 'SecondDcComputerName'
        value: secondDcComputerName
      }
      {
        name: 'SecondDcIp'
        value: secondDcIp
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
    // Internal wait 75 minutes plus reserve.
    timeoutInSeconds: 5400
    treatFailureAsDeploymentFailure: true
  }
}

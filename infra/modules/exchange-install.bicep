// Exchange server (installation): wait for the DC, domain join, Exchange setup and configuration.
// Own module, so that it starts only after the DC build and the DNS switch of the VNet.

@description('Azure region.')
param location string

@description('Tags for all resources.')
param tags object

@description('Name of the existing Exchange VM.')
param vmName string

@description('Domain administrator (without domain prefix).')
param adminUsername string

@description('Password of the domain administrator.')
@secure()
param adminPassword string

@description('Password of the lab users.')
@secure()
param labUserPassword string

@description('FQDN of the AD domain.')
param domainName string

@description('NetBIOS name of the AD domain.')
param netbiosName string

@description('Public domain of the trainee.')
param publicDomainName string

@description('Name of the company OU, e.g. LEARN-abc.')
param companyOu string

@description('Computer name of the domain controller.')
param dcComputerName string

@description('Computer name of the optional second DC. Empty = no second DC.')
param secondDcComputerName string = ''

@description('Computer name of the optional Windows 11 client, moved into the client OU. Empty = no client.')
param clientComputerName string = ''

@description('Computer name of the optional file server, only for Lab-Info.txt. Empty = no file server.')
param fileServerComputerName string = ''

@description('Language of the lab data (de, en): users and recipients, mailbox language, Lab-Info.txt.')
param labLanguage string

@description('Private IP of the domain controller.')
param dcIp string

@description('Private IP of the Exchange server.')
param exchangeIp string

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
      // UPN format: NETBIOS\user fails from computers outside the domain (test deployment).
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

resource installExchangeServer 'Microsoft.Compute/virtualMachines/runCommands@2025-04-01' = {
  parent: vm
  name: 'Install-ExchangeServer'
  location: location
  tags: tags
  properties: {
    source: {
      script: loadTextContent('../../scripts/Install-ExchangeServer.ps1')
    }
    // Empty values would be passed as parameters without an argument, so optional values only when needed.
    parameters: concat([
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
        name: 'PublicDomainName'
        value: publicDomainName
      }
      {
        name: 'CompanyOu'
        value: companyOu
      }
      {
        name: 'DcComputerName'
        value: dcComputerName
      }
      {
        name: 'OrganizationName'
        value: 'ExchOrg'
      }
      {
        name: 'UpdateScriptB64'
        value: base64(loadTextContent('../../scripts/Update-LabServer.ps1'))
      }
      {
        name: 'MaintenanceScriptB64'
        value: base64(loadTextContent('../../scripts/Invoke-LabMaintenance.ps1'))
      }
    ], empty(secondDcComputerName) ? [] : [
      {
        name: 'SecondDcComputerName'
        value: secondDcComputerName
      }
    ], empty(clientComputerName) ? [] : [
      {
        name: 'ClientComputerName'
        value: clientComputerName
      }
    ], empty(fileServerComputerName) ? [] : [
      {
        name: 'FileServerComputerName'
        value: fileServerComputerName
      }
    ], [
      {
        name: 'LabLanguage'
        value: labLanguage
      }
    ])
    protectedParameters: [
      {
        name: 'AdminPasswordB64'
        value: base64(adminPassword)
      }
      {
        name: 'LabUserPasswordB64'
        value: base64(labUserPassword)
      }
    ]
    asyncExecution: false
    // Join up to 30 min, task start up to about 15 min, installation phase up to 140 min (TimeoutMinutes).
    timeoutInSeconds: 12600
    treatFailureAsDeploymentFailure: true
  }
  dependsOn: [
    waitJoinReboot
  ]
}

// File server (domain join): wait for the DC, join, roles, groups, permissions, shares,
// home folders. Own module, so that it starts only after the DC build and the DNS switch of the VNet.

@description('Azure region.')
param location string

@description('Tags for all resources.')
param tags object

@description('Name of the existing file server VM.')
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

@description('Name of the company OU, e.g. LEARN-abc.')
param companyOu string

@description('Computer name of the first domain controller (target of all AD calls).')
param dcComputerName string

@description('Private IP of the first domain controller.')
param dcIp string

@description('Private IP of the Exchange server.')
param exchangeIp string

@description('Permanent size of the VM after the sample documents, empty = size stays.')
param finalVmSize string = ''

@description('Shrink only after the sample documents are done.')
param waitForSampleDocuments bool = true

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
// (no deployment error), so that Complete-FileServer surely starts only afterwards.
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

resource completeFileServer 'Microsoft.Compute/virtualMachines/runCommands@2025-04-01' = {
  parent: vm
  name: 'Complete-FileServer'
  location: location
  tags: tags
  properties: {
    source: {
      script: loadTextContent('../../scripts/Initialize-FileServer.ps1')
    }
    parameters: [
      {
        name: 'Phase'
        value: 'Complete'
      }
      {
        name: 'LabLanguage'
        value: labLanguage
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
        name: 'AdminUser'
        value: adminUsername
      }
      {
        name: 'DcComputerName'
        value: dcComputerName
      }
      {
        name: 'CompanyOu'
        value: companyOu
      }
      {
        name: 'UpdateScriptB64'
        value: loadFileAsBase64('../../scripts/Update-LabServer.ps1')
      }
      {
        name: 'FinalVmSize'
        value: finalVmSize
      }
      {
        name: 'ResizeScriptB64'
        value: empty(finalVmSize) ? '' : loadFileAsBase64('../../scripts/Resize-FileServer.ps1')
      }
      {
        name: 'WaitForSampleDocuments'
        value: waitForSampleDocuments ? 'true' : 'false'
      }
    ]
    protectedParameters: [
      {
        name: 'AdminPasswordB64'
        value: base64(adminPassword)
      }
    ]
    asyncExecution: false
    // Join up to 30 min, lab users from the Exchange installation up to 90 min, plus permissions, shares and home folders.
    timeoutInSeconds: 10800
    treatFailureAsDeploymentFailure: true
  }
  dependsOn: [
    waitJoinReboot
  ]
}

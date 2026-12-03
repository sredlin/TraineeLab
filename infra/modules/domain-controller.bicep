// Domain controller: Windows Server 2025, static IP, no public IP,
// NTDS/SYSVOL on its own data disk with host cache None (Microsoft recommendation for AD DS in Azure).
// Mode 'Forest' creates the forest (first DC), mode 'Replica' promotes another DC into the
// existing domain and first waits for the first DC.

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

@description('Static private IP of the DC.')
param privateIp string

@description('Local administrator, becomes the domain administrator after the promotion.')
param adminUsername string

@description('Password of the administrator, also the DSRM password.')
@secure()
param adminPassword string

@description('FQDN of the AD domain, e.g. abc.internal.')
param domainName string

@description('NetBIOS name of the AD domain.')
param netbiosName string

@description('Public domain of the trainee for split DNS, e.g. abc.lab.example.com.')
param publicDomainName string

@description('Private IP of the Exchange server for split DNS.')
param exchangeIp string

@description('Forest = first DC, creates the forest. Replica = another DC in the existing domain.')
@allowed([
  'Forest'
  'Replica'
])
param mode string = 'Forest'

@description('Private IP of the first DC (mode Replica only).')
param firstDcIp string = ''

@description('Language of the lab data (de, en): locale of the VM and names of the AD sites.')
param labLanguage string

var isReplica = mode == 'Replica'

resource nic 'Microsoft.Network/networkInterfaces@2025-05-01' = {
  name: 'nic-${vmName}'
  location: location
  tags: tags
  properties: {
    // Replica: first DC as DNS, so that the domain resolves without waiting for the DNS switch of the VNet.
    // Azure DNS as the second entry, so that provisioning and extensions work
    // as long as the first DC does not answer yet. After the promotion the script sets the DNS client.
    dnsSettings: {
      dnsServers: isReplica ? [
        firstDcIp
        '168.63.129.16'
      ] : []
    }
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          privateIPAllocationMethod: 'Static'
          privateIPAddress: privateIp
          subnet: {
            id: subnetId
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
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }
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
        // Updates during the build would restart the DC without control.
        // The first update run happens by startup task after the Exchange installation.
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
        deleteOption: 'Delete'
        managedDisk: {
          storageAccountType: 'StandardSSD_LRS'
        }
      }
      dataDisks: [
        {
          name: 'disk-${vmName}-adds'
          lun: 0
          createOption: 'Empty'
          diskSizeGB: 32
          caching: 'None'
          deleteOption: 'Delete'
          managedDisk: {
            storageAccountType: 'StandardSSD_LRS'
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

// Replica: waits until the first DC including split DNS is done and the domain admin can sign in by LDAP.
resource waitDomainController 'Microsoft.Compute/virtualMachines/runCommands@2025-04-01' = if (isReplica) {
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
        value: firstDcIp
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

resource installDomainController 'Microsoft.Compute/virtualMachines/runCommands@2025-04-01' = {
  parent: vm
  name: 'Install-DomainController'
  location: location
  tags: tags
  properties: {
    source: {
      script: loadTextContent('../../scripts/Install-DomainController.ps1')
    }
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
        name: 'PublicDomainName'
        value: publicDomainName
      }
      {
        name: 'ExchangeIp'
        value: exchangeIp
      }
      {
        name: 'Mode'
        value: mode
      }
      {
        name: 'LabLanguage'
        value: labLanguage
      }
    ], isReplica ? [
      {
        name: 'AdminUser'
        value: adminUsername
      }
      {
        name: 'FirstDcIp'
        value: firstDcIp
      }
    ] : [])
    // Only the Replica mode needs the domain admin sign-in, for Install-ADDSDomainController.
    protectedParameters: concat([
      {
        name: 'SafeModePasswordB64'
        value: base64(adminPassword)
      }
    ], isReplica ? [
      {
        name: 'AdminPasswordB64'
        value: base64(adminPassword)
      }
    ] : [])
    asyncExecution: false
    timeoutInSeconds: 3600
    treatFailureAsDeploymentFailure: true
  }
  dependsOn: [
    waitDomainController
  ]
}

output vmName string = vm.name

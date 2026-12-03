// Windows 11 client (base system): entry point to the lab and workstation for Outlook tests with its own public IP for RDP.
// Preparation by Run Command (language pack, Microsoft 365 Apps, Remote Desktop Manager) runs in parallel to the DC build.
// Windows 11 on Azure needs Multitenant Hosting Rights, therefore licenseType Windows_Client.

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

@description('Static private IP of the client.')
param privateIp string

@description('ID of the public IP.')
param publicIpId string

@description('Local administrator.')
param adminUsername string

@description('Password of the local administrator.')
@secure()
param adminPassword string

@description('SKU of the Windows 11 image (publisher MicrosoftWindowsDesktop, offer windows-11).')
param imageSku string

@description('Product ID of Microsoft 365 Apps for the Office Deployment Tool.')
param officeProductId string

@description('Install Devolutions Remote Desktop Manager with .NET Desktop Runtime, PowerShell 7 and the RDM module.')
param installRemoteDesktopManager bool

@description('winget package IDs that are installed machine-wide and updated daily.')
param wingetPackages array

@description('Language of the lab data (de, en): language pack, formats, Office language.')
param labLanguage string

resource nic 'Microsoft.Network/networkInterfaces@2025-05-01' = {
  name: 'nic-${vmName}'
  location: location
  tags: tags
  properties: {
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
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }
    // Multitenant Hosting Rights (e.g. Windows E3/E5 per user) instead of a Windows licence through Azure.
    licenseType: 'Windows_Client'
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
        // Clients update themselves (unlike the servers). Restarts are prevented by the
        // active hours policy from Initialize-LabClient.ps1 during the day and during the build.
        enableAutomaticUpdates: true
        patchSettings: {
          patchMode: 'AutomaticByOS'
          assessmentMode: 'ImageDefault'
        }
      }
    }
    storageProfile: {
      imageReference: {
        publisher: 'MicrosoftWindowsDesktop'
        offer: 'windows-11'
        sku: imageSku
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

resource prepareClient 'Microsoft.Compute/virtualMachines/runCommands@2025-04-01' = {
  parent: vm
  name: 'Initialize-LabClient'
  location: location
  tags: tags
  properties: {
    source: {
      script: loadTextContent('../../scripts/Initialize-LabClient.ps1')
    }
    // An empty value would be passed as a parameter without an argument, so WingetPackages only when needed.
    parameters: concat([
      {
        name: 'Phase'
        value: 'Prepare'
      }
      {
        name: 'OfficeProductId'
        value: officeProductId
      }
      {
        name: 'RemoteDesktopManager'
        value: installRemoteDesktopManager ? 'Install' : 'Skip'
      }
      {
        name: 'LabLanguage'
        value: labLanguage
      }
    ], empty(wingetPackages) ? [] : [
      {
        name: 'WingetPackages'
        value: join(wingetPackages, ',')
      }
    ])
    asyncExecution: false
    // Language pack up to 2 x 35 min, Office up to 60 min (own time limits in the script), plus RDM and winget.
    timeoutInSeconds: 9900
    treatFailureAsDeploymentFailure: true
  }
}

output vmName string = vm.name

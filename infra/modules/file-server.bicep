// File server (base system): Windows Server 2025 without public IP, data disk F: for the shares.
// Preparation by Run Command (disk, regional settings, folder skeleton) runs in parallel to the DC build,
// then New-SampleDocuments generates the sample documents (text corpus from the userData of the VM).
// Roles are installed only by file-server-join.bicep after the restart of the domain join.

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

@description('Static private IP of the file server.')
param privateIp string

@description('Local administrator.')
param adminUsername string

@description('Password of the local administrator.')
@secure()
param adminPassword string

@description('Size of the data disk in GB.')
param dataDiskSizeGB int = 256

@description('Amount of sample documents in percent of the data disk, 0 = none.')
param sampleDataPercent int = 90

@description('Time budget of the generator in the deployment in minutes. After that a background task continues.')
param sampleTimeBudgetMinutes int = 60

@description('Permanent size after the sample documents, empty = size stays. The VM shrinks itself (Resize-FileServer.ps1).')
param finalVmSize string = ''

@description('Language of the lab data (de, en): locale, lab data and text corpus of the sample documents.')
param labLanguage string

// Virtual Machine Contributor: resizing including the attached NIC and disks.
var vmContributorRoleId = '9980e02c-c2be-4d73-94e8-173b1dc7cf3c'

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
    // Text corpus for New-SampleDocuments (gzip JSON, readable by IMDS). Built by tools/Build-SampleArtifacts.ps1.
    userData: labLanguage == 'en' ? loadFileAsBase64('../../scripts/SampleCorpus.en.gz') : loadFileAsBase64('../../scripts/SampleCorpus.de.gz')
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
        // As with DC and Exchange: no uncontrolled restart during the build, the first
        // update run starts at the end of the setup (Initialize-FileServer.ps1, phase Complete).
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
          name: 'disk-${vmName}-data'
          lun: 0
          createOption: 'Empty'
          diskSizeGB: dataDiskSizeGB
          // Read cache for file access, writes go directly to the disk.
          caching: 'ReadOnly'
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

resource prepareFileServer 'Microsoft.Compute/virtualMachines/runCommands@2025-04-01' = {
  parent: vm
  name: 'Initialize-FileServer'
  location: location
  tags: tags
  properties: {
    source: {
      script: loadTextContent('../../scripts/Initialize-FileServer.ps1')
    }
    parameters: [
      {
        name: 'Phase'
        value: 'Prepare'
      }
      {
        name: 'LabLanguage'
        value: labLanguage
      }
      {
        name: 'LabUsersB64'
        value: labLanguage == 'en' ? loadFileAsBase64('../../scripts/data/en/LabUsers.psd1') : loadFileAsBase64('../../scripts/data/de/LabUsers.psd1')
      }
      {
        name: 'FileServerB64'
        value: labLanguage == 'en' ? loadFileAsBase64('../../scripts/data/en/FileServer.psd1') : loadFileAsBase64('../../scripts/data/de/FileServer.psd1')
      }
    ]
    asyncExecution: false
    timeoutInSeconds: 3600
    treatFailureAsDeploymentFailure: true
  }
}

// Sample documents before the domain join (its restart would abort the generation).
// After the time budget the Run Command ends successfully, the task TraineeLab-SampleDocuments continues.
resource sampleDocuments 'Microsoft.Compute/virtualMachines/runCommands@2025-04-01' = if (sampleDataPercent > 0) {
  parent: vm
  name: 'New-SampleDocuments'
  location: location
  tags: tags
  dependsOn: [
    prepareFileServer
  ]
  properties: {
    source: {
      script: loadTextContent('../../scripts/Start-SampleDocuments.ps1')
    }
    parameters: [
      {
        name: 'TargetPercent'
        value: string(sampleDataPercent)
      }
      {
        name: 'TimeBudgetMinutes'
        value: string(sampleTimeBudgetMinutes)
      }
    ]
    asyncExecution: false
    // Time budget plus reserve for running units, copies and folder timestamps.
    timeoutInSeconds: (sampleTimeBudgetMinutes + 45) * 60
    treatFailureAsDeploymentFailure: true
  }
}

// The VM shrinks itself after the generation. Role on the resource group, because the change
// also checks the attached NIC and the disks; the trainees are Owner of the group anyway.
resource resizeRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!empty(finalVmSize)) {
  name: guid(resourceGroup().id, vm.id, vmContributorRoleId)
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', vmContributorRoleId)
    principalId: vm.identity.principalId
    principalType: 'ServicePrincipal'
    description: 'Automatic resize of the file server ${vmName} after the sample documents'
  }
}

output vmName string = vm.name

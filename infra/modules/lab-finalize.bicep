// End of the deployment: only when Exchange, client and file server are done do the DCs start their
// one-time update run. Its restarts thus no longer hit a VM that is joining or being set up.

@description('Azure region.')
param location string

@description('Tags for all resources.')
param tags object

@description('Names of the DC VMs.')
param vmNames array

resource vms 'Microsoft.Compute/virtualMachines@2025-04-01' existing = [for name in vmNames: {
  name: name
}]

resource startUpdate 'Microsoft.Compute/virtualMachines/runCommands@2025-04-01' = [for (name, i) in vmNames: {
  parent: vms[i]
  name: 'Start-LabUpdate'
  location: location
  tags: tags
  properties: {
    source: {
      script: loadTextContent('../../scripts/Start-LabUpdate.ps1')
    }
    parameters: [
      {
        name: 'UpdateScriptB64'
        value: loadFileAsBase64('../../scripts/Update-LabServer.ps1')
      }
    ]
    asyncExecution: false
    timeoutInSeconds: 600
    treatFailureAsDeploymentFailure: true
  }
}]

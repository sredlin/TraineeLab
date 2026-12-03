// Daily automatic shutdown (deallocation) of a VM through a DevTest Labs schedule.
// The name shutdown-computevm-<vm> is fixed, otherwise the schedule does not appear in the portal blade of the VM.
// Do not use for the first DC: deallocation resets the VM generation ID, SYSVOL then becomes
// non-authoritative and needs a manual intervention without a reachable partner DC.

@description('Azure region.')
param location string

@description('Tags for all resources.')
param tags object

@description('Name of the existing VM.')
param vmName string

@description('Time of the shutdown in the format HHmm (time zone timeZoneId).')
@minLength(4)
@maxLength(4)
param shutdownTime string

@description('Windows time zone ID of the time, e.g. W. Europe Standard Time. Azure takes daylight saving time into account.')
param timeZoneId string

resource vm 'Microsoft.Compute/virtualMachines@2025-04-01' existing = {
  name: vmName
}

resource schedule 'Microsoft.DevTestLab/schedules@2018-09-15' = {
  name: 'shutdown-computevm-${vmName}'
  location: location
  tags: tags
  properties: {
    status: 'Enabled'
    taskType: 'ComputeVmShutdownTask'
    dailyRecurrence: {
      time: shutdownTime
    }
    timeZoneId: timeZoneId
    targetResourceId: vm.id
    notificationSettings: {
      status: 'Disabled'
      timeInMinutes: 30
    }
  }
}

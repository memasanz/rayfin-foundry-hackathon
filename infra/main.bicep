targetScope = 'subscription'

@description('Name of a new, dedicated hackathon resource group.')
param resourceGroupName string

@description('Azure region for the resource group and Foundry. Check model and Agent Service availability first.')
param foundryLocation string

@description('Azure region for the Fabric capacity; must support the required Fabric workloads.')
param fabricLocation string

@description('Short lowercase alphanumeric prefix, starting with a letter.')
@minLength(2)
@maxLength(16)
param namePrefix string

@description('UPNs of Fabric capacity administrators, including the organizer who runs workspace setup.')
@minLength(1)
param fabricAdminUpns array

@description('Fabric F SKU sized for the event. Capacity starts billing when deployed.')
@allowed([
  'F2'
  'F4'
  'F8'
  'F16'
  'F32'
  'F64'
  'F128'
  'F256'
  'F512'
  'F1024'
  'F2048'
])
param fabricSku string

@description('Model deployment type. Confirm availability, data-residency requirements and quota in the target subscription.')
@allowed([
  'GlobalStandard'
  'DataZoneStandard'
  'Standard'
])
param modelDeploymentSku string = 'GlobalStandard'

@description('Deployment capacity units for each model, not raw TPM. Confirm model-specific unit ratios and quota.')
@minValue(1)
param modelCapacity int

@description('Explicit model versions; update only after checking the target subscription model catalog.')
param astraModelVersion string = '2026-11-17'
param solModelVersion string = '2026-11-17'

param tags object = {
  workload: 'rayfin-foundry-hackathon'
}

resource resourceGroup 'Microsoft.Resources/resourceGroups@2025-04-01' = {
  name: resourceGroupName
  location: foundryLocation
  tags: tags
}

module resources './resources.bicep' = {
  name: '${deployment().name}-resources'
  scope: resourceGroup
  params: {
    foundryLocation: foundryLocation
    fabricLocation: fabricLocation
    namePrefix: namePrefix
    fabricAdminUpns: fabricAdminUpns
    fabricSku: fabricSku
    modelDeploymentSku: modelDeploymentSku
    modelCapacity: modelCapacity
    astraModelVersion: astraModelVersion
    solModelVersion: solModelVersion
    tags: tags
  }
}

output resourceGroupName string = resourceGroup.name
output foundryAccountName string = resources.outputs.foundryAccountName
output foundryAccountResourceId string = resources.outputs.foundryAccountResourceId
output foundryProjectName string = resources.outputs.foundryProjectName
output foundryProjectResourceId string = resources.outputs.foundryProjectResourceId
output foundryProjectEndpoint string = resources.outputs.foundryProjectEndpoint
output modelDeploymentNames array = resources.outputs.modelDeploymentNames
output fabricCapacityName string = resources.outputs.fabricCapacityName
output fabricCapacityResourceId string = resources.outputs.fabricCapacityResourceId

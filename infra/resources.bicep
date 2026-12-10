param foundryLocation string
param fabricLocation string
param namePrefix string
param fabricAdminUpns array
param fabricSku string
param modelDeploymentSku string
param modelCapacity int
param astraModelVersion string
param solModelVersion string
param tags object

var suffix = uniqueString(resourceGroup().id)
var models = [
  {
    name: 'gpt-6.2-astra'
    version: astraModelVersion
  }
  {
    name: 'gpt-6.2-sol'
    version: solModelVersion
  }
]

resource foundry 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: 'fdry-${namePrefix}-${suffix}'
  location: foundryLocation
  kind: 'AIServices'
  sku: {
    name: 'S0'
  }
  identity: {
    type: 'SystemAssigned'
  }
  tags: tags
  properties: {
    allowProjectManagement: true
    customSubDomainName: 'fdry-${namePrefix}-${suffix}'
    disableLocalAuth: true
    publicNetworkAccess: 'Enabled'
  }
}

resource project 'Microsoft.CognitiveServices/accounts/projects@2025-06-01' = {
  parent: foundry
  name: '${namePrefix}-spend'
  location: foundryLocation
  identity: {
    type: 'SystemAssigned'
  }
  tags: tags
  properties: {
    displayName: 'Northwind Spend Hackathon'
    description: 'Shared project for participant Spend Copilot agents using delegated Fabric IQ access.'
  }
}

@batchSize(1)
resource modelsDeployed 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' = [for model in models: {
  parent: foundry
  name: model.name
  sku: {
    name: modelDeploymentSku
    capacity: modelCapacity
  }
  properties: {
    model: {
      format: 'OpenAI'
      name: model.name
      version: model.version
    }
    versionUpgradeOption: 'NoAutoUpgrade'
  }
}]

resource fabricCapacity 'Microsoft.Fabric/capacities@2023-11-01' = {
  name: 'fab${namePrefix}${suffix}'
  location: fabricLocation
  tags: tags
  sku: {
    name: fabricSku
    tier: 'Fabric'
  }
  properties: {
    administration: {
      members: fabricAdminUpns
    }
  }
}

output foundryAccountName string = foundry.name
output foundryAccountResourceId string = foundry.id
output foundryProjectName string = project.name
output foundryProjectResourceId string = project.id
output foundryProjectEndpoint string = 'https://${foundry.name}.services.ai.azure.com/api/projects/${project.name}'
output modelDeploymentNames array = [for model in models: model.name]
output fabricCapacityName string = fabricCapacity.name
output fabricCapacityResourceId string = fabricCapacity.id

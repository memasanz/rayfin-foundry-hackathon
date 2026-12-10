#Requires -Version 5.1
<#
.SYNOPSIS
Previews hackathon resources, or deploys them after explicit confirmation.
.DESCRIPTION
Reads deployment context from infra\.env and resource parameters from JSON.
Does not change the selected Azure subscription, assign permissions, or set up the SPA.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [string] $ParametersFile = (Join-Path (Split-Path $PSScriptRoot -Parent) 'infra\main.parameters.local.json'),

    [string] $EnvFile = (Join-Path (Split-Path $PSScriptRoot -Parent) 'infra\.env'),

    [switch] $Deploy
)

$ErrorActionPreference = 'Stop'

function Invoke-AzureCli {
    param([string[]] $Arguments)

    $output = & az @Arguments --only-show-errors --output json
    if ($LASTEXITCODE -ne 0) {
        throw "Azure CLI failed. Inspect the error above. If sign-in is needed, run: az login --tenant $tenantId"
    }
    if ($output) {
        $parsed = ($output -join "`n") | ConvertFrom-Json
        $parsed
    }
}

if (-not (Test-Path -LiteralPath $EnvFile -PathType Leaf)) {
    throw "Create $EnvFile from infra\.env.example and fill in the deployment settings."
}
# Parse data only; never execute or expand expressions from the environment file.
$deployment = Get-Content -LiteralPath $EnvFile -Raw | ConvertFrom-StringData
foreach ($key in @('AZURE_TENANT_ID', 'AZURE_SUBSCRIPTION_ID')) {
    $id = [guid]::Empty
    if (-not [guid]::TryParse([string] $deployment[$key], [ref] $id) -or $id -eq [guid]::Empty) {
        throw "Set $key to a valid, nonempty GUID in $EnvFile. Use unquoted KEY=VALUE lines."
    }
}
$tenantId = [string] $deployment.AZURE_TENANT_ID
$subscriptionId = [string] $deployment.AZURE_SUBSCRIPTION_ID
$deploymentName = [string] $deployment.AZURE_DEPLOYMENT_NAME
if ($deploymentName -notmatch '^[A-Za-z0-9_.()-]{1,64}$') {
    throw 'Set AZURE_DEPLOYMENT_NAME to 1-64 letters, numbers, underscores, periods, hyphens or parentheses.'
}
$parametersPath = (Resolve-Path -LiteralPath $ParametersFile).ProviderPath
$settings = Get-Content -LiteralPath $parametersPath -Raw | ConvertFrom-Json
if ($settings.deployment) {
    throw 'Remove the deployment section from the JSON file; use infra\.env for deployment settings.'
}
# Windows PowerShell 5.1 escapes angle brackets when serializing JSON.
$settingsJson = ($settings | ConvertTo-Json -Depth 30) -replace '\\u003c', '<' -replace '\\u003e', '>'
if (-not $settings.parameters -or
    [string]::IsNullOrWhiteSpace([string] $settings.parameters.foundryLocation.value) -or
    $settingsJson -match '<[^>]+>') {
    throw 'Complete the resource parameters and replace all placeholders before continuing.'
}

Get-Command az -ErrorAction Stop | Out-Null
$account = Invoke-AzureCli -Arguments @('account', 'show', '--subscription', $subscriptionId)
if ($account.tenantId -ne $tenantId -or $account.id -ne $subscriptionId) {
    throw "Azure context does not match the settings. Sign in with: az login --tenant $tenantId"
}
if ($account.environmentName -ne 'AzureCloud') {
    throw 'These templates target Azure public cloud only.'
}
Write-Host "Tenant: $tenantId | Subscription: $subscriptionId | Deployment: $deploymentName"
if ($Deploy -and -not $PSCmdlet.ShouldProcess(
    "$subscriptionId / $deploymentName",
    'Deploy billable Azure resources (no permission assignments)')) {
    return
}

$arguments = @(
    '--name', $deploymentName
    '--location', [string] $settings.parameters.foundryLocation.value
    '--subscription', $subscriptionId
    '--template-file', (Join-Path (Split-Path $PSScriptRoot -Parent) 'infra\main.bicep')
    '--parameters', "@$parametersPath"
)
if ($Deploy) {
    Invoke-AzureCli -Arguments (@('deployment', 'sub', 'create') + $arguments +
        @('--query', 'properties.outputs'))
}
else {
    & az deployment sub what-if @arguments --only-show-errors
    if ($LASTEXITCODE -ne 0) {
        throw 'Azure preview failed. Do not deploy until the error is resolved.'
    }
}

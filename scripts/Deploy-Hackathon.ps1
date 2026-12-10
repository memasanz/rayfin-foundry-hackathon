#Requires -Version 5.1
<#
.SYNOPSIS
Previews hackathon resources, or deploys them after explicit confirmation.
.DESCRIPTION
Reads deployment context and resource parameters from one local settings file.
Does not change the selected Azure subscription, assign permissions, or set up the SPA.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [string] $ParametersFile = (Join-Path (Split-Path $PSScriptRoot -Parent) 'infra\main.parameters.local.json'),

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

$settings = Get-Content -LiteralPath $ParametersFile -Raw | ConvertFrom-Json
foreach ($property in @('tenantId', 'subscriptionId')) {
    $id = [guid]::Empty
    if (-not [guid]::TryParse([string] $settings.deployment.$property, [ref] $id) -or $id -eq [guid]::Empty) {
        throw "Set deployment.$property to a valid, nonempty GUID in $ParametersFile."
    }
}
$tenantId = [string] $settings.deployment.tenantId
$subscriptionId = [string] $settings.deployment.subscriptionId
$deploymentName = [string] $settings.deployment.deploymentName
if ($deploymentName -notmatch '^[A-Za-z0-9_.()-]{1,64}$') {
    throw 'Set deployment.deploymentName to 1-64 letters, numbers, underscores, periods, hyphens or parentheses.'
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

$bodyFile = [IO.Path]::GetTempFileName()
try {
    # Azure accepts only resource parameters, not the wrapper's deployment settings.
    $armParameters = @{
        '$schema' = 'https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#'
        contentVersion = '1.0.0.0'
        parameters = $settings.parameters
    }
    [IO.File]::WriteAllText($bodyFile, ($armParameters | ConvertTo-Json -Depth 30),
        [Text.UTF8Encoding]::new($false))
    $arguments = @(
        '--name', $deploymentName
        '--location', [string] $settings.parameters.foundryLocation.value
        '--subscription', $subscriptionId
        '--template-file', (Join-Path (Split-Path $PSScriptRoot -Parent) 'infra\main.bicep')
        '--parameters', "@$bodyFile"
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
}
finally {
    Remove-Item -LiteralPath $bodyFile -Force -WhatIf:$false -Confirm:$false
}

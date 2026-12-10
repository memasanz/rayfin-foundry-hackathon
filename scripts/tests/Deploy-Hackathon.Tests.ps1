#Requires -Version 5.1
$ErrorActionPreference = 'Stop'
$deploymentScript = Join-Path (Split-Path $PSScriptRoot -Parent) 'Deploy-Hackathon.ps1'
$exampleFile = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'infra\main.parameters.example.json'
$settingsFile = Join-Path ([IO.Path]::GetTempPath()) ("hackathon deployment $([guid]::NewGuid()).json")

function Assert {
    param([bool] $Condition, [string] $Message)
    if (-not $Condition) { throw $Message }
}

function Assert-Fails {
    param([scriptblock] $Action, [string] $Expected)
    $message = ''
    try { & $Action | Out-Null }
    catch { $message = $_.Exception.Message }
    Assert ($message -like "*$Expected*") "Expected '$Expected'; got '$message'."
}

function Save-Settings {
    [IO.File]::WriteAllText($settingsFile, ($script:settings | ConvertTo-Json -Depth 20))
}

function Reset-State {
    $script:settings = Get-Content -LiteralPath $exampleFile -Raw | ConvertFrom-Json
    $script:settings.deployment.tenantId = '11111111-1111-1111-1111-111111111111'
    $script:settings.deployment.subscriptionId = '22222222-2222-2222-2222-222222222222'
    $script:settings.parameters.resourceGroupName.value = 'event'
    $script:settings.parameters.foundryLocation.value = 'westus3'
    $script:settings.parameters.fabricLocation.value = 'westus3'
    $script:settings.parameters.namePrefix.value = 'event'
    $script:settings.parameters.fabricAdminUpns.value = @('admin@example.test')
    $script:settings.parameters.fabricSku.value = 'F32'
    $script:settings.parameters.modelCapacity.value = 300
    Save-Settings
    $global:HackathonDeploymentTestState = @{
        Account = @{
            tenantId = $script:settings.deployment.tenantId
            id = $script:settings.deployment.subscriptionId
            environmentName = 'AzureCloud'
        }
        ExpectedSubscription = $script:settings.deployment.subscriptionId
        Calls = @()
        Files = @()
        FailOperation = ''
    }
}

# All Azure calls are intercepted; even -Deploy cannot provision real resources.
function az {
    $global:LASTEXITCODE = 0
    $state = $global:HackathonDeploymentTestState
    $arguments = @($args)
    $state.Calls += ,$arguments
    $subscriptionIndex = [Array]::IndexOf($arguments, '--subscription')
    Assert ($subscriptionIndex -ge 0 -and
        $arguments[$subscriptionIndex + 1] -eq $state.ExpectedSubscription) 'Subscription was not explicit.'
    if ($arguments[0] -eq 'account') {
        Assert ($arguments[1] -eq 'show') 'The wrapper changed the selected Azure account.'
        return ($state.Account | ConvertTo-Json)
    }
    Assert ($arguments[0] -eq 'deployment' -and $arguments[1] -eq 'sub') 'Unexpected Azure operation.'
    $operation = $arguments[2]
    Assert ($operation -in @('what-if', 'create')) 'Unexpected deployment operation.'
    Assert ($arguments[[Array]::IndexOf($arguments, '--name') + 1] -eq 'rayfin-hackathon') 'Deployment name was not read.'
    Assert ($arguments[[Array]::IndexOf($arguments, '--location') + 1] -eq 'westus3') 'Location was not read.'
    $path = $arguments[[Array]::IndexOf($arguments, '--parameters') + 1].Substring(1)
    $state.Files += $path
    $body = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    Assert (-not $body.deployment -and $body.'$schema' -like '*deploymentParameters.json#') 'Invalid ARM parameter envelope.'
    Assert ($body.parameters.modelCapacity.value -eq 300) 'Resource parameters were not preserved.'
    if ($state.FailOperation -eq $operation) {
        $global:LASTEXITCODE = 1
        return
    }
    if ($operation -eq 'create') {
        Assert ($arguments[[Array]::IndexOf($arguments, '--query') + 1] -eq 'properties.outputs') 'Outputs were not requested.'
        return (@{ foundryProjectResourceId = @{ value = '/test/project' } } | ConvertTo-Json -Depth 5)
    }
}

function Assert-CleanedUp {
    foreach ($path in $global:HackathonDeploymentTestState.Files) {
        Assert (-not (Test-Path -LiteralPath $path)) 'Temporary ARM parameters were not removed.'
    }
}

try {
    Reset-State
    & $deploymentScript -ParametersFile $settingsFile | Out-Null
    Assert ($global:HackathonDeploymentTestState.Calls.Count -eq 2) 'Default preview made unexpected calls.'
    Assert ($global:HackathonDeploymentTestState.Calls[1][2] -eq 'what-if') 'Default action was not a preview.'
    Assert-CleanedUp

    Reset-State
    & $deploymentScript -ParametersFile $settingsFile -WhatIf | Out-Null
    Assert ($global:HackathonDeploymentTestState.Calls[1][2] -eq 'what-if') '-WhatIf changed the preview operation.'
    Assert-CleanedUp

    Reset-State
    $result = & $deploymentScript -ParametersFile $settingsFile -Deploy -Confirm:$false
    Assert ($result.foundryProjectResourceId.value -eq '/test/project') 'Deployment outputs were not returned.'
    Assert ($global:HackathonDeploymentTestState.Calls[1][2] -eq 'create') 'Explicit deployment did not run.'
    Assert-CleanedUp

    Reset-State
    & $deploymentScript -ParametersFile $settingsFile -Deploy -WhatIf
    Assert ($global:HackathonDeploymentTestState.Calls.Count -eq 1) '-WhatIf reached deployment.'
    Assert ($global:HackathonDeploymentTestState.Files.Count -eq 0) '-WhatIf wrote an unnecessary parameter file.'

    foreach ($property in @('tenantId', 'id', 'environmentName')) {
        Reset-State
        $global:HackathonDeploymentTestState.Account[$property] = 'wrong'
        $expected = if ($property -eq 'environmentName') { 'public cloud' } else { 'context does not match' }
        Assert-Fails { & $deploymentScript -ParametersFile $settingsFile -Deploy -Confirm:$false } $expected
        Assert ($global:HackathonDeploymentTestState.Calls.Count -eq 1) 'Invalid context reached deployment.'
    }

    Reset-State
    $script:settings.deployment.tenantId = '<TENANT_ID>'
    Save-Settings
    Assert-Fails { & $deploymentScript -ParametersFile $settingsFile } 'valid, nonempty GUID'
    Assert ($global:HackathonDeploymentTestState.Calls.Count -eq 0) 'Invalid settings reached Azure.'

    Reset-State
    $script:settings.deployment = $null
    Save-Settings
    Assert-Fails { & $deploymentScript -ParametersFile $settingsFile } 'deployment.tenantId'

    Reset-State
    $script:settings.parameters.fabricSku.value = '<FABRIC_F_SKU>'
    Save-Settings
    Assert-Fails { & $deploymentScript -ParametersFile $settingsFile } 'replace all placeholders'

    foreach ($operation in @('what-if', 'create')) {
        Reset-State
        $global:HackathonDeploymentTestState.FailOperation = $operation
        $parameters = @{ ParametersFile = $settingsFile }
        if ($operation -eq 'create') { $parameters.Deploy = $true; $parameters.Confirm = $false }
        Assert-Fails { & $deploymentScript @parameters } 'failed'
        Assert-CleanedUp
    }
    Write-Output 'Deployment wrapper offline tests passed.'
}
finally {
    Remove-Item -LiteralPath $settingsFile -Force -ErrorAction SilentlyContinue
    Remove-Variable -Name HackathonDeploymentTestState -Scope Global -ErrorAction SilentlyContinue
}

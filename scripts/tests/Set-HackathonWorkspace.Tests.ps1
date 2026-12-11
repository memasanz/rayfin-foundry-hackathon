#Requires -Version 5.1
$ErrorActionPreference = 'Stop'
$workspaceScript = Join-Path (Split-Path $PSScriptRoot -Parent) 'Set-HackathonWorkspace.ps1'
$accessScript = Join-Path (Split-Path $PSScriptRoot -Parent) 'Set-HackathonAccess.ps1'
$tenantId = '11111111-1111-1111-1111-111111111111'
$capacityId = '22222222-2222-2222-2222-222222222222'
$workspaceId = '33333333-3333-3333-3333-333333333333'
$groupId = '44444444-4444-4444-4444-444444444444'
$capacityResourceId = '/subscriptions/55555555-5555-5555-5555-555555555555/resourceGroups/event/providers/Microsoft.Fabric/capacities/event'
$foundryAccountResourceId = '/subscriptions/55555555-5555-5555-5555-555555555555/resourceGroups/event/providers/Microsoft.CognitiveServices/accounts/event'
$foundryProjectResourceId = "$foundryAccountResourceId/projects/spend"
$projectIdentityId = '88888888-8888-8888-8888-888888888888'
$consumerGroupId = '99999999-9999-9999-9999-999999999999'
$parameters = @{ TenantId = $tenantId; CapacityResourceId = $capacityResourceId; BuilderGroupObjectId = $groupId }
$accessParameters = @{
    TenantId = $tenantId; CapacityResourceId = $capacityResourceId
    FoundryProjectResourceId = $foundryProjectResourceId; BuilderGroupObjectId = $groupId
}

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

function Reset-State {
    $script:state = @{
        TenantId = $tenantId
        SubscriptionId = '55555555-5555-5555-5555-555555555555'
        WorkspaceId = $workspaceId
        Workspace = $null
        Roles = @()
        Calls = @()
        FailRoles = $false
        FoundryAccountResourceId = $foundryAccountResourceId
        FoundryProjectResourceId = $foundryProjectResourceId
        ProjectIdentityId = $projectIdentityId
        AzureAssignments = @()
        AzureCalls = @()
        AzureCreateAttempts = 0
        FailAzureCreateAt = 0
        HideAzureReadback = $false
        Group = @{ id = $groupId; displayName = 'Event builders'; securityEnabled = $true; mailEnabled = $false; isAssignableToRole = $false }
        GroupExists = $false
        SameNameGroups = @()
        GroupCalls = @()
        GroupCreateAttempts = 0
        FailGroupCreate = $false
        LockEnvOnWorkspaceCreate = $null
        EnvironmentFileLock = $null
        Capacity = @{ id = $capacityId; state = 'Active'; azureResourceId = $capacityResourceId }
    }
    $global:HackathonWorkspaceTestState = $script:state
}

# All Azure CLI calls are intercepted, including delegated Fabric requests.
function az {
    $global:LASTEXITCODE = 0
    $state = $global:HackathonWorkspaceTestState
    $arguments = @($args)
    if ($arguments[0] -eq 'account') {
        return (@{ tenantId = $state.TenantId; id = $state.SubscriptionId; environmentName = 'AzureCloud' } | ConvertTo-Json)
    }
    if ($arguments[0] -eq 'ad') {
        Assert ($arguments[1] -eq 'group') 'Unexpected Entra operation.'
        $state.GroupCalls += ,$arguments
        switch ($arguments[2]) {
            'list' {
                Assert ($arguments[[Array]::IndexOf($arguments, '--filter') + 1] -eq "displayName eq 'Event builders'") 'Group lookup was not exact.'
                return (ConvertTo-Json -InputObject @($state.SameNameGroups) -Depth 10)
            }
            'create' {
                $state.GroupCreateAttempts++
                if ($state.FailGroupCreate) { $global:LASTEXITCODE = 1; return }
                Assert ($arguments[[Array]::IndexOf($arguments, '--force') + 1] -eq 'true') 'Group creation could update another group by name.'
                Assert ($arguments[[Array]::IndexOf($arguments, '--display-name') + 1] -eq 'Event builders') 'The configured group name was ignored.'
                Assert ($arguments[[Array]::IndexOf($arguments, '--mail-nickname') + 1] -eq 'Eventbuilders') 'Invalid mail nickname.'
                $state.GroupExists = $true
                return ($state.Group | ConvertTo-Json)
            }
            'show' {
                Assert ($arguments[[Array]::IndexOf($arguments, '--group') + 1] -eq $state.Group.id) 'Group lookup did not use its saved object ID.'
                if (-not $state.GroupExists) { $global:LASTEXITCODE = 1; return }
                return ($state.Group | ConvertTo-Json)
            }
            default { throw 'Group setup attempted an unexpected or destructive operation.' }
        }
    }
    if ($arguments[0] -in @('role', 'resource')) {
        Assert ($arguments[[Array]::IndexOf($arguments, '--subscription') + 1] -eq $state.SubscriptionId) 'The Azure subscription was not explicit.'
        $state.AzureCalls += ,$arguments
        if ($arguments[0] -eq 'resource') {
            $id = $arguments[[Array]::IndexOf($arguments, '--ids') + 1]
            if ($id -eq $state.FoundryAccountResourceId) {
                return (@{ id = $id; kind = 'AIServices' } | ConvertTo-Json)
            }
            Assert ($id -eq $state.FoundryProjectResourceId) 'Unexpected Azure resource lookup.'
            return (@{ id = $id; identity = @{ principalId = $state.ProjectIdentityId } } | ConvertTo-Json)
        }
        Assert ($arguments[1] -eq 'assignment') 'Unexpected role operation.'
        $scope = $arguments[[Array]::IndexOf($arguments, '--scope') + 1]
        Assert ($scope -in @($state.FoundryAccountResourceId, $state.FoundryProjectResourceId)) 'A role escaped the approved account/project scopes.'
        if ($arguments[2] -eq 'list') {
            $items = @($state.AzureAssignments | Where-Object { $_.scope -eq $scope })
            if ($state.HideAzureReadback) { $items = @() }
            return (ConvertTo-Json -InputObject $items -Depth 10)
        }
        Assert ($arguments[2] -eq 'create') 'Access setup attempted a destructive role operation.'
        $state.AzureCreateAttempts++
        if ($state.AzureCreateAttempts -eq $state.FailAzureCreateAt) {
            $global:LASTEXITCODE = 1
            return
        }
        $assignment = [pscustomobject] @{
            scope = $scope
            principalId = $arguments[[Array]::IndexOf($arguments, '--assignee-object-id') + 1]
            principalType = $arguments[[Array]::IndexOf($arguments, '--assignee-principal-type') + 1]
            roleDefinitionId = '/providers/Microsoft.Authorization/roleDefinitions/' +
                $arguments[[Array]::IndexOf($arguments, '--role') + 1]
            condition = $null
        }
        $state.AzureAssignments += $assignment
        return ($assignment | ConvertTo-Json)
    }
    Assert ($arguments[0] -eq 'rest') 'Unexpected Azure CLI command.'
    Assert ($arguments[[Array]::IndexOf($arguments, '--resource') + 1] -eq 'https://api.fabric.microsoft.com') 'The Fabric audience was not explicit.'
    $method = $arguments[[Array]::IndexOf($arguments, '--method') + 1]
    $url = $arguments[[Array]::IndexOf($arguments, '--url') + 1]
    $bodyIndex = [Array]::IndexOf($arguments, '--body')
    $body = $null
    $bodyFile = $null
    if ($bodyIndex -ge 0) {
        $bodyFile = $arguments[$bodyIndex + 1].Substring(1)
        $body = Get-Content -LiteralPath $bodyFile -Raw | ConvertFrom-Json
    }
    $state.Calls += @{ Method = $method; Url = $url; BodyFile = $bodyFile }
    $result = $null
    switch -Regex ($url) {
        '/capacities$' {
            $result = @{
                value = @()
                continuationUri = 'https://api.fabric.microsoft.com/v1/capacities?continuationToken=next'
            }; break
        }
        '/capacities\?continuationToken=next$' {
            $result = @{ value = @($state.Capacity) }; break
        }
        '/workspaces$' {
            if ($method -eq 'POST') {
                Assert ($body.capacityId -eq $state.Capacity.id) 'Workspace was not created on the selected capacity.'
                $state.Workspace = @{ id = $state.WorkspaceId; displayName = $body.displayName; capacityId = $body.capacityId }
                if ($state.LockEnvOnWorkspaceCreate) {
                    $state.EnvironmentFileLock = [IO.File]::Open($state.LockEnvOnWorkspaceCreate,
                        [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
                }
                $result = $state.Workspace
            }
            else {
                $result = @{ value = @() }
                if ($state.Workspace) { $result.value = @($state.Workspace) }
            }
            break
        }
        '/roleAssignments$' {
            if ($method -eq 'POST') {
                if ($state.FailRoles) { $global:LASTEXITCODE = 1; return }
                Assert ($body.principal.type -eq 'Group' -and $body.role -eq 'Member') 'An unexpected role was granted.'
                $state.Roles += $body
                $result = $body
            }
            else { $result = @{ value = $state.Roles } }
            break
        }
        "/workspaces/$($state.WorkspaceId)$" {
            $result = $state.Workspace; break
        }
        default { throw "Unexpected Fabric request: $method $url" }
    }
    if ($null -ne $result) { $result | ConvertTo-Json -Depth 20 }
}

Reset-State
& $workspaceScript @parameters -DisplayName 'Event' -WhatIf
Assert (@($script:state.Calls | Where-Object { $_.Method -ne 'GET' }).Count -eq 0) 'WhatIf mutated Fabric.'
$result = & $workspaceScript @parameters -DisplayName 'Event'
Assert ($result.WorkspaceId -eq $workspaceId -and $result.CapacityId -eq $capacityId) 'Returned workspace/capacity IDs were incorrect.'
Assert ($result.BuilderRole -eq 'Member') 'Builder group membership was not verified.'
$result = & $workspaceScript @parameters -WorkspaceId $workspaceId
Assert (@($script:state.Calls | Where-Object { $_.Method -eq 'POST' -and $_.Url -match '/workspaces$' }).Count -eq 1) 'Rerun created another workspace.'
Assert ($script:state.Roles.Count -eq 1) 'Rerun duplicated group access.'
Assert-Fails { & $workspaceScript @parameters -DisplayName 'Event' } 'already uses this name'
$script:state.Roles[0].role = 'Admin'
$result = & $workspaceScript @parameters -WorkspaceId $workspaceId
Assert ($result.BuilderRole -eq 'Admin') 'Existing Admin access was downgraded.'
$script:state.Roles[0].role = 'Viewer'
Assert-Fails { & $workspaceScript @parameters -WorkspaceId $workspaceId } 'incompatible existing workspace role'
Assert ($script:state.Roles[0].role -eq 'Viewer') 'An existing role was overwritten.'
$script:state.Workspace.capacityId = '66666666-6666-6666-6666-666666666666'
Assert-Fails { & $workspaceScript @parameters -WorkspaceId $workspaceId } 'not assigned to the requested capacity'
Assert (@($script:state.Calls | Where-Object { $_.BodyFile -and (Test-Path -LiteralPath $_.BodyFile) }).Count -eq 0) 'Temporary request files were left behind.'
Reset-State
$script:state.Capacity.state = 'Inactive'
Assert-Fails { & $workspaceScript @parameters -DisplayName 'Event' } 'Active'
Assert (@($script:state.Calls | Where-Object { $_.Method -ne 'GET' }).Count -eq 0) 'An inactive capacity was used.'
Reset-State
$script:state.TenantId = '77777777-7777-7777-7777-777777777777'
Assert-Fails { & $workspaceScript @parameters -DisplayName 'Event' } 'Sign into the requested tenant'
Assert ($script:state.Calls.Count -eq 0) 'Wrong-tenant invocation reached Fabric.'
Reset-State
$script:state.FailRoles = $true
Assert-Fails { & $workspaceScript @parameters -DisplayName 'Event' } 'Azure CLI failed'
Assert ($null -ne $script:state.Workspace) 'A partial creation was not retained for recovery.'
Assert (@($script:state.Calls | Where-Object { $_.BodyFile -and (Test-Path -LiteralPath $_.BodyFile) }).Count -eq 0) 'Failure left a body file.'
$script:state.FailRoles = $false
$result = & $workspaceScript @parameters -WorkspaceId $workspaceId
Assert ($result.BuilderRole -eq 'Member') 'Recovery by explicit workspace ID failed.'
Write-Host 'PASS: Workspace creation, capacity pagination, safe reruns, role preservation, tenant checks, WhatIf and partial-failure recovery.'

Reset-State
& $accessScript @accessParameters -DisplayName 'Event' -WhatIf
Assert ($script:state.AzureCreateAttempts -eq 0 -and $null -eq $script:state.Workspace) 'Access WhatIf made changes.'
$result = & $accessScript @accessParameters -DisplayName 'Event'
Assert ($result.AzureRoleAssignmentsVerified -eq 4 -and $result.BuilderWorkspaceRole -eq 'Member') 'Combined access setup did not verify both systems.'
Assert (@($script:state.AzureAssignments | Where-Object {
    $_.principalId -eq $groupId -and $_.scope -eq $foundryAccountResourceId
}).Count -eq 2) 'Builder account permissions were not assigned.'
Assert (@($script:state.AzureAssignments | Where-Object {
    $_.principalId -eq $groupId -and $_.scope -eq $foundryProjectResourceId
}).Count -eq 1) 'Builder connection access was not project-scoped.'
$identityAssignments = @($script:state.AzureAssignments | Where-Object { $_.principalId -eq $projectIdentityId })
Assert ($identityAssignments.Count -eq 1 -and $identityAssignments[0].scope -eq $foundryAccountResourceId -and
    $identityAssignments[0].principalType -eq 'ServicePrincipal' -and
    $identityAssignments[0].roleDefinitionId.EndsWith('/53ca6127-db72-4b80-b1b0-d745d6d5456d')) 'Runtime identity received incorrect or excessive permissions.'
$result = & $accessScript @accessParameters -WorkspaceId $workspaceId
Assert ($script:state.AzureCreateAttempts -eq 4 -and $script:state.Roles.Count -eq 1) 'A rerun duplicated Azure/Fabric access.'
$result = & $accessScript @accessParameters -WorkspaceId $workspaceId -ConsumerGroupObjectId $consumerGroupId
Assert ($result.AzureRoleAssignmentsVerified -eq 5) 'Optional consumer access was not verified.'
$consumerAssignments = @($script:state.AzureAssignments | Where-Object { $_.principalId -eq $consumerGroupId })
Assert ($consumerAssignments.Count -eq 1 -and $consumerAssignments[0].scope -eq $foundryProjectResourceId -and
    $consumerAssignments[0].roleDefinitionId.EndsWith('/eed3b665-ab3a-47b6-8f48-c9382fb1dad6') -and
    $script:state.Roles.Count -eq 1) 'Consumer access was overprivileged or added to the workspace.'
$result = & $accessScript @accessParameters -WorkspaceId $workspaceId
Assert ($script:state.AzureAssignments.Count -eq 5) 'Omitting the consumer group revoked existing access.'
$script:state.AzureAssignments[0].condition = 'existing restriction'
Assert-Fails { & $accessScript @accessParameters -WorkspaceId $workspaceId } 'Review it explicitly'
Assert ($script:state.AzureCreateAttempts -eq 5) 'A conditional existing assignment was broadened.'

Reset-State
$script:state.TenantId = '77777777-7777-7777-7777-777777777777'
Assert-Fails { & $accessScript @accessParameters -DisplayName 'Event' } 'Select the requested tenant/subscription'
Assert ($script:state.AzureCalls.Count -eq 0 -and $script:state.Calls.Count -eq 0) 'Wrong-tenant access setup reached resource APIs.'
Reset-State
$script:state.ProjectIdentityId = $null
Assert-Fails { & $accessScript @accessParameters -DisplayName 'Event' } 'managed identity could not be verified'
Assert ($script:state.AzureCreateAttempts -eq 0 -and $null -eq $script:state.Workspace) 'A missing identity did not stop access setup.'

Reset-State
$script:state.FailAzureCreateAt = 2
Assert-Fails { & $accessScript @accessParameters -DisplayName 'Event' } 'Azure CLI failed'
Assert ($script:state.AzureAssignments.Count -eq 1 -and $null -ne $script:state.Workspace) 'Partial access changes were not retained for recovery.'
$result = & $accessScript @accessParameters -WorkspaceId $workspaceId
Assert ($script:state.AzureAssignments.Count -eq 4 -and $result.AzureRoleAssignmentsVerified -eq 4) 'Access recovery did not reuse successful assignments.'
Assert (@($script:state.Calls | Where-Object { $_.Method -eq 'POST' -and $_.Url -match '/workspaces$' }).Count -eq 1) 'Access recovery created a duplicate workspace.'
Reset-State
$script:state.HideAzureReadback = $true
Assert-Fails { & $accessScript @accessParameters -DisplayName 'Event' } 'read-back validation failed'
Write-Host 'PASS: Combined Foundry/Fabric access, scoped builder/runtime/consumer roles, safe previews and reruns, fail-closed validation and partial-failure recovery.'

$envFile = Join-Path ([IO.Path]::GetTempPath()) ("hackathon access " + [guid]::NewGuid().ToString('N') + '.env')
$envParameters = @{
    TenantId = $tenantId; CapacityResourceId = $capacityResourceId
    FoundryProjectResourceId = $foundryProjectResourceId; EnvFile = $envFile
}
$envText = @"
# Preserve settings and comments.
AZURE_TENANT_ID=$tenantId
AZURE_SUBSCRIPTION_ID=55555555-5555-5555-5555-555555555555
AZURE_DEPLOYMENT_NAME=event
FABRIC_WORKSPACE_NAME=Workspace from env
FABRIC_WORKSPACE_ID=
BUILDER_SECURITY_GROUP_NAME=Event builders
  BUILDER_SECURITY_GROUP_OBJECT_ID=
"@
function Write-TestEnvironment {
    param([string] $Text = $envText)
    [IO.File]::WriteAllText($envFile, $Text, [Text.UTF8Encoding]::new($false))
}
try {
    Reset-State
    Write-TestEnvironment
    & $accessScript @envParameters -WhatIf
    Assert ($script:state.GroupCreateAttempts -eq 0 -and $script:state.AzureCreateAttempts -eq 0 -and
        $null -eq $script:state.Workspace) 'A preview created a group, workspace or role.'
    Assert ((Get-Content -LiteralPath $envFile -Raw) -eq $envText) 'A preview wrote to the environment file.'
    $result = & $accessScript @envParameters
    Assert ($script:state.GroupCreateAttempts -eq 1 -and $result.BuilderGroupObjectId -eq $groupId -and
        $result.WorkspaceDisplayName -eq 'Workspace from env') 'Environment-based names or group creation failed.'
    $savedText = Get-Content -LiteralPath $envFile -Raw
    $savedSettings = $savedText | ConvertFrom-StringData
    Assert ($savedSettings.BUILDER_SECURITY_GROUP_OBJECT_ID -eq $groupId -and
        $savedSettings.FABRIC_WORKSPACE_ID -eq $workspaceId -and
        $savedSettings.AZURE_DEPLOYMENT_NAME -eq 'event' -and $savedText.Contains('# Preserve settings and comments.')) 'Group/workspace IDs were not saved without disturbing other settings.'
    & $accessScript @envParameters -WhatIf
    Assert ((Get-Content -LiteralPath $envFile -Raw) -eq $savedText -and
        $script:state.GroupCreateAttempts -eq 1) 'Saved-ID preview changed settings or created a group.'
    $result = & $accessScript @envParameters
    Assert ($script:state.GroupCreateAttempts -eq 1 -and $script:state.AzureCreateAttempts -eq 4) 'A saved-ID rerun duplicated the group or roles.'
    Assert (@($script:state.Calls | Where-Object { $_.Method -eq 'POST' -and $_.Url -match '/workspaces$' }).Count -eq 1) 'Automatic ID reuse created another workspace.'
    $script:state.Workspace.capacityId = '66666666-6666-6666-6666-666666666666'
    Assert-Fails { & $accessScript @envParameters } 'not assigned to the requested capacity'
    Assert (@($script:state.Calls | Where-Object { $_.Method -eq 'POST' -and $_.Url -match '/workspaces$' }).Count -eq 1 -and
        $script:state.AzureCreateAttempts -eq 4) 'A mismatched saved workspace triggered fallback creation or new grants.'

    Reset-State
    Write-TestEnvironment ($envText -replace '(?m)^[ \t]*(BUILDER_SECURITY_GROUP_OBJECT_ID|FABRIC_WORKSPACE_ID)=.*$', '')
    $script:state.FailAzureCreateAt = 2
    Assert-Fails { & $accessScript @envParameters } 'Azure CLI failed'
    $partialSettings = Get-Content -LiteralPath $envFile -Raw | ConvertFrom-StringData
    Assert ($partialSettings.BUILDER_SECURITY_GROUP_OBJECT_ID -eq $groupId -and
        $partialSettings.FABRIC_WORKSPACE_ID -eq $workspaceId) 'A partial failure lost the created group/workspace IDs.'
    $result = & $accessScript @envParameters
    Assert ($script:state.GroupCreateAttempts -eq 1 -and $result.AzureRoleAssignmentsVerified -eq 4) 'Recovery recreated the group or failed to finish access.'

    Reset-State
    Write-TestEnvironment
    $script:state.FailRoles = $true
    Assert-Fails { & $accessScript @envParameters } 'Azure CLI failed'
    $partialSettings = Get-Content -LiteralPath $envFile -Raw | ConvertFrom-StringData
    Assert ($partialSettings.FABRIC_WORKSPACE_ID -eq $workspaceId -and $script:state.AzureCreateAttempts -eq 0) 'A Fabric membership failure lost the new workspace ID or granted Foundry access.'
    $script:state.FailRoles = $false
    $result = & $accessScript @envParameters
    Assert ($result.BuilderWorkspaceRole -eq 'Member' -and
        @($script:state.Calls | Where-Object { $_.Method -eq 'POST' -and $_.Url -match '/workspaces$' }).Count -eq 1) 'Automatic recovery after membership failure duplicated the workspace.'

    Reset-State
    Write-TestEnvironment ($envText -replace 'BUILDER_SECURITY_GROUP_OBJECT_ID=', "BUILDER_SECURITY_GROUP_OBJECT_ID=$groupId")
    $script:state.GroupExists = $true
    $script:state.LockEnvOnWorkspaceCreate = $envFile
    try {
        Assert-Fails { & $accessScript @envParameters } "FABRIC_WORKSPACE_ID=$workspaceId"
    }
    finally {
        if ($script:state.EnvironmentFileLock) { $script:state.EnvironmentFileLock.Dispose() }
    }
    Assert ($null -ne $script:state.Workspace -and $script:state.Roles.Count -eq 0 -and
        $script:state.AzureCreateAttempts -eq 0) 'Failure to save the workspace ID continued granting access.'
    Write-TestEnvironment (($envText -replace 'BUILDER_SECURITY_GROUP_OBJECT_ID=', "BUILDER_SECURITY_GROUP_OBJECT_ID=$groupId") `
        -replace 'FABRIC_WORKSPACE_ID=', "FABRIC_WORKSPACE_ID=$workspaceId")
    $result = & $accessScript @envParameters
    Assert ($result.AzureRoleAssignmentsVerified -eq 4 -and
        @($script:state.Calls | Where-Object { $_.Method -eq 'POST' -and $_.Url -match '/workspaces$' }).Count -eq 1) 'Recovery after a workspace-ID save failure created another workspace.'

    foreach ($count in @(1, 2)) {
        Reset-State
        Write-TestEnvironment
        $script:state.SameNameGroups = @($script:state.Group) * $count
        Assert-Fails { & $accessScript @envParameters } 'already uses BUILDER_SECURITY_GROUP_NAME'
        Assert ($script:state.GroupCreateAttempts -eq 0 -and $script:state.AzureCreateAttempts -eq 0 -and
            $null -eq $script:state.Workspace) 'A name collision changed group/workspace access.'
    }

    Reset-State
    Write-TestEnvironment
    $script:state.FailGroupCreate = $true
    Assert-Fails { & $accessScript @envParameters } 'Azure CLI failed'
    Assert ((Get-Content -LiteralPath $envFile -Raw) -eq $envText -and
        $script:state.AzureCreateAttempts -eq 0 -and $null -eq $script:state.Workspace) 'Failed group creation changed settings or access.'

    Reset-State
    Write-TestEnvironment
    $fileLock = [IO.File]::Open($envFile, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        Assert-Fails { & $accessScript @envParameters } "BUILDER_SECURITY_GROUP_OBJECT_ID=$groupId"
    }
    finally {
        $fileLock.Dispose()
    }
    Assert ($script:state.GroupCreateAttempts -eq 1 -and $script:state.AzureCreateAttempts -eq 0 -and
        $null -eq $script:state.Workspace) 'Failure to save the real group ID continued granting access.'
    Write-TestEnvironment ($envText -replace 'BUILDER_SECURITY_GROUP_OBJECT_ID=', "BUILDER_SECURITY_GROUP_OBJECT_ID=$groupId")
    $result = & $accessScript @envParameters
    Assert ($script:state.GroupCreateAttempts -eq 1 -and $result.AzureRoleAssignmentsVerified -eq 4) 'Manual ID recovery created another group.'

    foreach ($property in @('securityEnabled', 'mailEnabled', 'isAssignableToRole')) {
        Reset-State
        Write-TestEnvironment ($envText -replace 'BUILDER_SECURITY_GROUP_OBJECT_ID=', "BUILDER_SECURITY_GROUP_OBJECT_ID=$groupId")
        $script:state.GroupExists = $true
        $script:state.Group[$property] = -not $script:state.Group[$property]
        Assert-Fails { & $accessScript @envParameters } 'non-mail-enabled Entra security group'
        Assert ($script:state.GroupCreateAttempts -eq 0 -and $script:state.AzureCreateAttempts -eq 0 -and
            $null -eq $script:state.Workspace) 'An incompatible saved group received access.'
    }

    Reset-State
    Write-TestEnvironment ($envText -replace 'BUILDER_SECURITY_GROUP_OBJECT_ID=', 'BUILDER_SECURITY_GROUP_OBJECT_ID=not-a-guid')
    Assert-Fails { & $accessScript @envParameters } 'valid, nonempty GUID'
    Write-TestEnvironment ($envText -replace 'Workspace from env', '<WORKSPACE_NAME>')
    Assert-Fails { & $accessScript @envParameters } 'Set FABRIC_WORKSPACE_NAME'
    foreach ($invalidWorkspaceId in @('not-a-guid', '00000000-0000-0000-0000-000000000000')) {
        Write-TestEnvironment ($envText -replace 'FABRIC_WORKSPACE_ID=', "FABRIC_WORKSPACE_ID=$invalidWorkspaceId")
        Assert-Fails { & $accessScript @envParameters } 'Set FABRIC_WORKSPACE_ID'
    }
    Write-TestEnvironment ($envText -replace 'Event builders', '<GROUP_NAME>')
    Assert-Fails { & $accessScript @envParameters } 'Set BUILDER_SECURITY_GROUP_NAME'
    Write-TestEnvironment ($envText -replace $tenantId, '77777777-7777-7777-7777-777777777777')
    Assert-Fails { & $accessScript @envParameters } 'environment file tenant must match'
    Assert ($script:state.GroupCalls.Count -eq 0 -and $script:state.AzureCalls.Count -eq 0) 'Invalid environment settings reached service APIs.'

    Reset-State
    Write-TestEnvironment
    $script:state.TenantId = '77777777-7777-7777-7777-777777777777'
    Assert-Fails { & $accessScript @envParameters } 'Select the requested tenant/subscription'
    Assert ($script:state.GroupCalls.Count -eq 0) 'Wrong-tenant setup reached Entra group APIs.'

    Reset-State
    Write-TestEnvironment
    $script:state.ProjectIdentityId = $null
    Assert-Fails { & $accessScript @envParameters } 'managed identity could not be verified'
    Assert ($script:state.GroupCalls.Count -eq 0) 'Invalid infrastructure created a security group.'
    Write-Host 'PASS: Environment workspace/group names, automatic ID persistence/reuse, read-only previews, collision/type validation, and partial-failure/file-write recovery.'
}
finally {
    Remove-Item -LiteralPath $envFile -Force
}

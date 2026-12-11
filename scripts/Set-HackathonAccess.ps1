#Requires -Version 5.1
<#
.SYNOPSIS
Sets up Foundry roles and Fabric workspace membership after resource deployment.
.DESCRIPTION
Wraps Set-HackathonWorkspace.ps1 and Azure CLI role assignments. Creates a workspace
or uses an explicit workspace ID, preserves existing access, and verifies changes.
Reads the workspace and builder-group settings from infra\.env when not supplied.
Creates the builder security group if needed and saves group/workspace IDs in that
file for automatic reuse, including recovery after partial failures.
Does not deploy Azure resources, add group members, or configure the SPA.
#>
[CmdletBinding(DefaultParameterSetName = 'Create', SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [ValidateScript({ $_ -ne [guid]::Empty })]
    [guid] $TenantId,

    [Parameter(Mandatory)]
    [ValidatePattern('^/subscriptions/[0-9a-fA-F-]{36}/resourceGroups/[^/]+/providers/Microsoft\.CognitiveServices/accounts/[^/]+/projects/[^/]+$')]
    [string] $FoundryProjectResourceId,

    [Parameter(Mandatory)]
    [ValidatePattern('^/subscriptions/[0-9a-fA-F-]{36}/resourceGroups/[^/]+/providers/Microsoft\.Fabric/capacities/[^/]+$')]
    [string] $CapacityResourceId,

    [Parameter(ParameterSetName = 'Create')]
    [ValidateLength(1, 256)]
    [string] $DisplayName,

    [Parameter(Mandatory, ParameterSetName = 'Update')]
    [ValidateScript({ $_ -ne [guid]::Empty })]
    [guid] $WorkspaceId = [guid]::Empty,

    [ValidateScript({ $_ -ne [guid]::Empty })]
    [guid] $BuilderGroupObjectId = [guid]::Empty,

    [guid] $ConsumerGroupObjectId = [guid]::Empty,

    [string] $EnvFile = (Join-Path (Split-Path $PSScriptRoot -Parent) 'infra\.env')
)

$ErrorActionPreference = 'Stop'
$useGroupSettings = -not $PSBoundParameters.ContainsKey('BuilderGroupObjectId')
$useWorkspaceSettings = -not ($PSBoundParameters.ContainsKey('DisplayName') -or $PSBoundParameters.ContainsKey('WorkspaceId'))
$useEnvSettings = $useGroupSettings -or $useWorkspaceSettings -or $PSBoundParameters.ContainsKey('EnvFile')
if ($useEnvSettings) {
    if (-not (Test-Path -LiteralPath $EnvFile -PathType Leaf)) {
        throw "Create $EnvFile from infra\.env.example and fill in the setup settings."
    }
    $settings = Get-Content -LiteralPath $EnvFile -Raw | ConvertFrom-StringData
    if ($settings.AZURE_TENANT_ID -ne $TenantId.ToString()) {
        throw 'The environment file tenant must match TenantId before reading workspace/group settings.'
    }
    if ($useWorkspaceSettings) {
        $savedWorkspaceId = [string] $settings.FABRIC_WORKSPACE_ID
        if (-not [string]::IsNullOrWhiteSpace($savedWorkspaceId)) {
            $parsedWorkspaceId = [guid]::Empty
            if (-not [guid]::TryParse($savedWorkspaceId, [ref] $parsedWorkspaceId) -or
                $parsedWorkspaceId -eq [guid]::Empty) {
                throw 'Set FABRIC_WORKSPACE_ID to the saved workspace GUID, or leave it blank for a new workspace.'
            }
            $WorkspaceId = $parsedWorkspaceId
        }
        else {
            $DisplayName = [string] $settings.FABRIC_WORKSPACE_NAME
        }
    }
    if ($useGroupSettings) {
        $savedGroupId = [string] $settings.BUILDER_SECURITY_GROUP_OBJECT_ID
        if (-not [string]::IsNullOrWhiteSpace($savedGroupId)) {
            $parsedGroupId = [guid]::Empty
            if (-not [guid]::TryParse($savedGroupId, [ref] $parsedGroupId) -or
                $parsedGroupId -eq [guid]::Empty) {
                throw 'Set BUILDER_SECURITY_GROUP_OBJECT_ID to a valid, nonempty GUID, or leave it blank to create a group.'
            }
            $BuilderGroupObjectId = $parsedGroupId
        }
        else {
            $builderGroupName = [string] $settings.BUILDER_SECURITY_GROUP_NAME
            if ($builderGroupName -notmatch '^[A-Za-z0-9][A-Za-z0-9_. -]{0,63}$') {
                throw 'Set BUILDER_SECURITY_GROUP_NAME to 1-64 letters, numbers, spaces, periods, underscores or hyphens; start with a letter/number.'
            }
        }
    }
}
if ($WorkspaceId -eq [guid]::Empty -and
    ([string]::IsNullOrWhiteSpace($DisplayName) -or $DisplayName.Length -gt 256 -or $DisplayName -match '[<>\r\n]')) {
    throw 'Set FABRIC_WORKSPACE_NAME in the environment file, or supply a valid DisplayName (1-256 characters, no placeholders).'
}

function Invoke-AzureCli {
    param([string[]] $Arguments)
    $output = & az @Arguments --only-show-errors --output json
    if ($LASTEXITCODE -ne 0) {
        throw "Azure CLI failed (exit $LASTEXITCODE). Check the service error/request ID above and your tenant, subscription, group-management and access-management permissions. Existing successful changes were not rolled back; retain the builder group ID and rerun with the saved WorkspaceId when available."
    }
    if ($output) {
        $parsed = ($output -join "`n") | ConvertFrom-Json
        # Enumerate top-level JSON arrays consistently on Windows PowerShell 5.1.
        $parsed
    }
}

function Save-EnvironmentSetting {
    param([string] $Key, [string] $Value)

    try {
        $envText = Get-Content -LiteralPath $EnvFile -Raw
        $currentSettings = $envText | ConvertFrom-StringData
        if ($currentSettings.AZURE_TENANT_ID -ne $TenantId.ToString()) {
            throw 'The environment file tenant changed during setup.'
        }
        if ($currentSettings[$Key] -eq $Value) { return }
        $setting = "$Key=$Value"
        $pattern = '(?m)^[ \t]*' + [regex]::Escape($Key) + '[ \t]*=.*$'
        if ($envText -match $pattern) {
            $envText = $envText -replace $pattern, $setting
        }
        else {
            $envText = $envText.TrimEnd([char[]] "`r`n") + [Environment]::NewLine + $setting + [Environment]::NewLine
        }
        [IO.File]::WriteAllText((Resolve-Path -LiteralPath $EnvFile).ProviderPath, $envText, [Text.UTF8Encoding]::new($false))
    }
    catch {
        throw "Cannot save $Key in $EnvFile. Existing resources remain. Save $Key=$Value there before retrying. $($_.Exception.Message)"
    }
}

function Get-RoleAssignments {
    param([string[]] $Scopes)
    foreach ($scope in $Scopes) {
        Invoke-AzureCli -Arguments @('role', 'assignment', 'list', '--scope', $scope,
            '--subscription', $subscriptionId)
    }
}

function Find-RoleAssignment {
    param([object[]] $Assignments, [hashtable] $Grant)
    $Assignments | Where-Object {
        $_.scope -eq $Grant.Scope -and $_.principalId -eq $Grant.PrincipalId -and
        ($_.roleDefinitionId -split '/')[-1] -eq $Grant.RoleId
    }
}

Get-Command az -ErrorAction Stop | Out-Null
$subscriptionId = $FoundryProjectResourceId.Split('/')[2]
$accountResourceId = $FoundryProjectResourceId.Substring(0, $FoundryProjectResourceId.LastIndexOf('/projects/', [StringComparison]::OrdinalIgnoreCase))
if ($CapacityResourceId.Split('/')[2] -ne $subscriptionId) {
    throw 'The Foundry project and Fabric capacity must be in the same deployment subscription.'
}
if ($ConsumerGroupObjectId -ne [guid]::Empty -and $ConsumerGroupObjectId -eq $BuilderGroupObjectId) {
    throw 'Use a separate consumer group; the builder group already has authoring permissions.'
}
$account = Invoke-AzureCli -Arguments @('account', 'show')
if ($account.tenantId -ne $TenantId.ToString() -or $account.id -ne $subscriptionId) {
    throw "Select the requested tenant/subscription first: az login --tenant $TenantId; az account set --subscription $subscriptionId"
}
if ($account.environmentName -ne 'AzureCloud') {
    throw 'These scripts target Azure public cloud only.'
}
$foundryAccount = Invoke-AzureCli -Arguments @('resource', 'show', '--ids', $accountResourceId,
    '--api-version', '2025-06-01', '--subscription', $subscriptionId)
$project = Invoke-AzureCli -Arguments @('resource', 'show', '--ids', $FoundryProjectResourceId,
    '--api-version', '2025-06-01', '--subscription', $subscriptionId)
$projectIdentity = [guid]::Empty
if ($foundryAccount.id -ne $accountResourceId -or $foundryAccount.kind -ne 'AIServices' -or
    $project.id -ne $FoundryProjectResourceId -or
    -not [guid]::TryParse($project.identity.principalId, [ref] $projectIdentity) -or
    $projectIdentity -eq [guid]::Empty) {
    throw 'The deployed Foundry account/project or project managed identity could not be verified.'
}

if ($useGroupSettings) {
    if ($BuilderGroupObjectId -eq [guid]::Empty) {
        $sameNameGroups = @(Invoke-AzureCli -Arguments @('ad', 'group', 'list',
            '--filter', "displayName eq '$builderGroupName'"))
        if ($sameNameGroups.Count) {
            throw 'A group already uses BUILDER_SECURITY_GROUP_NAME. Verify the intended security group and set its BUILDER_SECURITY_GROUP_OBJECT_ID in the environment file; no group was changed.'
        }
        if (-not $PSCmdlet.ShouldProcess($builderGroupName, "Create builder security group and save its object ID in $EnvFile")) {
            if ($WhatIfPreference) {
                $workspaceTarget = $DisplayName
                if ($WorkspaceId -ne [guid]::Empty) { $workspaceTarget = $WorkspaceId.ToString() }
                Write-Host "Planned workspace: $workspaceTarget; builder group: $builderGroupName."
                Write-Host 'After group creation: grant workspace Member, account Foundry User/OpenAI Contributor, project Foundry Project Manager, and runtime Foundry User.'
                if ($ConsumerGroupObjectId -ne [guid]::Empty) {
                    Write-Host "Optional consumer group: $ConsumerGroupObjectId; project Foundry Agent Consumer only."
                }
                Write-Host 'Full workspace/access checks require the real builder group ID; no group, file, workspace or role changes were made.'
            }
            return
        }
        $group = Invoke-AzureCli -Arguments @('ad', 'group', 'create',
            '--display-name', $builderGroupName, '--mail-nickname', ($builderGroupName -replace '[^A-Za-z0-9_-]', ''),
            '--description', 'Rayfin hackathon builders', '--force', 'true')
        $parsedGroupId = [guid]::Empty
        if (-not [guid]::TryParse([string] $group.id, [ref] $parsedGroupId) -or
            $parsedGroupId -eq [guid]::Empty) {
            throw 'Group creation did not return a valid object ID. Inspect Entra before retrying; do not create another group blindly.'
        }
        $BuilderGroupObjectId = $parsedGroupId
        Write-Host "Created builder security group: $BuilderGroupObjectId. Retain this ID for recovery."
        Save-EnvironmentSetting -Key 'BUILDER_SECURITY_GROUP_OBJECT_ID' -Value $BuilderGroupObjectId.ToString()
    }
    $group = Invoke-AzureCli -Arguments @('ad', 'group', 'show', '--group', $BuilderGroupObjectId.ToString())
    if ($group.id -ne $BuilderGroupObjectId.ToString() -or $group.securityEnabled -ne $true -or
        $group.mailEnabled -ne $false -or $group.isAssignableToRole -eq $true) {
        throw 'The saved builder group must be a non-mail-enabled Entra security group, not a role-assignable group. No workspace or role access was changed.'
    }
    if ($ConsumerGroupObjectId -eq $BuilderGroupObjectId) {
        throw 'Use a separate consumer group; the builder group already has authoring permissions.'
    }
}

$foundryUserRole = '53ca6127-db72-4b80-b1b0-d745d6d5456d'
$grants = @(
    @{
        Scope = $accountResourceId; PrincipalId = $BuilderGroupObjectId.ToString()
        PrincipalType = 'Group'; RoleId = $foundryUserRole; RoleName = 'Foundry User'
    }
    @{
        Scope = $accountResourceId; PrincipalId = $BuilderGroupObjectId.ToString()
        PrincipalType = 'Group'; RoleId = 'a001fd3d-188f-4b5d-821b-7da978bf7442'
        RoleName = 'Cognitive Services OpenAI Contributor'
    }
    @{
        Scope = $FoundryProjectResourceId; PrincipalId = $BuilderGroupObjectId.ToString()
        PrincipalType = 'Group'; RoleId = 'eadc314b-1a2d-4efa-be10-5d325db5065e'
        RoleName = 'Foundry Project Manager'
    }
    @{
        Scope = $accountResourceId; PrincipalId = $projectIdentity.ToString()
        PrincipalType = 'ServicePrincipal'; RoleId = $foundryUserRole; RoleName = 'Foundry User'
    }
)
if ($ConsumerGroupObjectId -ne [guid]::Empty) {
    $grants += @{
        Scope = $FoundryProjectResourceId; PrincipalId = $ConsumerGroupObjectId.ToString()
        PrincipalType = 'Group'; RoleId = 'eed3b665-ab3a-47b6-8f48-c9382fb1dad6'
        RoleName = 'Foundry Agent Consumer'
    }
}
$scopes = @($accountResourceId, $FoundryProjectResourceId)
$existingAssignments = @(Get-RoleAssignments -Scopes $scopes)
$missingGrants = @(
    foreach ($grant in $grants) {
        $existing = @(Find-RoleAssignment -Assignments $existingAssignments -Grant $grant)
        if (@($existing | Where-Object { $_.condition -or $_.principalType -ne $grant.PrincipalType }).Count) {
            throw "An existing $($grant.RoleName) assignment has a condition or incompatible principal type. Review it explicitly; no access was changed."
        }
        if ($existing.Count -eq 0) { $grant }
    }
)
$workspaceParameters = @{
    TenantId = $TenantId
    CapacityResourceId = $CapacityResourceId
    BuilderGroupObjectId = $BuilderGroupObjectId
    Confirm = $false
}
if ($WorkspaceId -ne [guid]::Empty) { $workspaceParameters.WorkspaceId = $WorkspaceId }
else { $workspaceParameters.DisplayName = $DisplayName }
if ($useEnvSettings) {
    $workspaceParameters.OnWorkspaceCreated = {
        param([guid] $CreatedWorkspaceId)
        Save-EnvironmentSetting -Key 'FABRIC_WORKSPACE_ID' -Value $CreatedWorkspaceId.ToString()
    }
}
$workspaceScript = Join-Path $PSScriptRoot 'Set-HackathonWorkspace.ps1'

foreach ($grant in $missingGrants) {
    Write-Host "Planned Azure role: $($grant.RoleName); principal $($grant.PrincipalId); scope $($grant.Scope)"
}
if (-not $PSCmdlet.ShouldProcess($FoundryProjectResourceId,
    'Create/verify Fabric workspace and builder membership, then add missing Foundry role assignments')) {
    if ($WhatIfPreference) { & $workspaceScript @workspaceParameters -WhatIf }
    return
}

$workspace = & $workspaceScript @workspaceParameters
if ($useEnvSettings) {
    Save-EnvironmentSetting -Key 'FABRIC_WORKSPACE_ID' -Value $workspace.WorkspaceId
}
foreach ($grant in $missingGrants) {
    Invoke-AzureCli -Arguments @('role', 'assignment', 'create',
        '--assignee-object-id', $grant.PrincipalId, '--assignee-principal-type', $grant.PrincipalType,
        '--role', $grant.RoleId, '--scope', $grant.Scope, '--subscription', $subscriptionId) | Out-Null
}
$verifiedAssignments = @(Get-RoleAssignments -Scopes $scopes)
foreach ($grant in $grants) {
    $verified = @(Find-RoleAssignment -Assignments $verifiedAssignments -Grant $grant | Where-Object {
        -not $_.condition -and $_.principalType -eq $grant.PrincipalType
    })
    if ($verified.Count -eq 0) {
        throw "Azure role read-back validation failed for $($grant.RoleName). Wait for propagation and rerun with WorkspaceId $($workspace.WorkspaceId)."
    }
}

[pscustomobject] @{
    TenantId = $TenantId.ToString()
    BuilderGroupObjectId = $BuilderGroupObjectId.ToString()
    FoundryAccountResourceId = $accountResourceId
    FoundryProjectResourceId = $FoundryProjectResourceId
    AzureRoleAssignmentsVerified = $grants.Count
    WorkspaceId = $workspace.WorkspaceId
    WorkspaceDisplayName = $workspace.DisplayName
    CapacityId = $workspace.CapacityId
    BuilderWorkspaceRole = $workspace.BuilderRole
}

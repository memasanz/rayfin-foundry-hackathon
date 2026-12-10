#Requires -Version 5.1
<#
.SYNOPSIS
Sets up Foundry roles and Fabric workspace membership after resource deployment.
.DESCRIPTION
Wraps Set-HackathonWorkspace.ps1 and Azure CLI role assignments. Creates a workspace
or uses an explicit workspace ID, preserves existing access, and verifies changes.
Does not deploy Azure resources, manage Entra groups, or configure the SPA.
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

    [Parameter(Mandatory, ParameterSetName = 'Create')]
    [ValidateLength(1, 256)]
    [string] $DisplayName,

    [Parameter(Mandatory, ParameterSetName = 'Update')]
    [ValidateScript({ $_ -ne [guid]::Empty })]
    [guid] $WorkspaceId,

    [Parameter(Mandatory)]
    [ValidateScript({ $_ -ne [guid]::Empty })]
    [guid] $BuilderGroupObjectId,

    [guid] $ConsumerGroupObjectId = [guid]::Empty
)

$ErrorActionPreference = 'Stop'

function Invoke-AzureCli {
    param([string[]] $Arguments)
    $output = & az @Arguments --only-show-errors --output json
    if ($LASTEXITCODE -ne 0) {
        throw "Azure CLI failed (exit $LASTEXITCODE). Check the service error/request ID above and your tenant, subscription and access-management permissions. Existing successful changes were not rolled back; rerun with the saved WorkspaceId."
    }
    if ($output) {
        $parsed = ($output -join "`n") | ConvertFrom-Json
        # Enumerate top-level JSON arrays consistently on Windows PowerShell 5.1.
        $parsed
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
if ($ConsumerGroupObjectId -eq $BuilderGroupObjectId) {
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
if ($PSCmdlet.ParameterSetName -eq 'Create') { $workspaceParameters.DisplayName = $DisplayName }
else { $workspaceParameters.WorkspaceId = $WorkspaceId }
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

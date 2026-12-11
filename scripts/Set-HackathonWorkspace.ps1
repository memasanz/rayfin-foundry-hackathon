#Requires -Version 5.1
<#
.SYNOPSIS
Creates a Fabric workspace on the deployed capacity and grants builder-group membership.
.DESCRIPTION
Uses the signed-in organizer's delegated Fabric permissions through Azure CLI.
Existing workspaces must be selected by ID and already be on the requested capacity;
this script never moves workspaces, changes existing roles or removes access.
The access wrapper uses OnWorkspaceCreated to save the ID before membership setup.
#>
[CmdletBinding(DefaultParameterSetName = 'Create', SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [guid] $TenantId,

    [Parameter(Mandatory)]
    [ValidatePattern('^/subscriptions/[0-9a-fA-F-]{36}/resourceGroups/[^/]+/providers/Microsoft\.Fabric/capacities/[^/]+$')]
    [string] $CapacityResourceId,

    [Parameter(Mandatory, ParameterSetName = 'Create')]
    [ValidateLength(1, 256)]
    [string] $DisplayName,

    [Parameter(Mandatory, ParameterSetName = 'Update')]
    [guid] $WorkspaceId,

    [Parameter(Mandatory)]
    [guid] $BuilderGroupObjectId,

    [scriptblock] $OnWorkspaceCreated
)

$ErrorActionPreference = 'Stop'

function Invoke-AzureCli {
    param([string[]] $Arguments)
    $output = & az @Arguments --only-show-errors --output json
    if ($LASTEXITCODE -ne 0) {
        throw "Azure CLI failed (exit $LASTEXITCODE). Check the service error/request ID above, tenant sign-in and Fabric permissions."
    }
    if ($output) { ($output -join "`n") | ConvertFrom-Json }
}

function Invoke-Fabric {
    param([string] $Method, [string] $Url, [hashtable] $Body)
    $uri = [Uri] $Url
    if ($uri.Scheme -ne 'https' -or $uri.Host -ne 'api.fabric.microsoft.com' -or
        $uri.UserInfo -or $uri.Port -ne 443 -or -not $uri.AbsolutePath.StartsWith('/v1/')) {
        throw 'Unexpected Fabric API URL.'
    }
    $arguments = @('rest', '--method', $Method, '--url', $Url,
        '--resource', 'https://api.fabric.microsoft.com')
    $bodyFile = $null
    try {
        if ($Body) {
            $bodyFile = [IO.Path]::GetTempFileName()
            [IO.File]::WriteAllText($bodyFile, ($Body | ConvertTo-Json -Depth 10),
                [Text.UTF8Encoding]::new($false))
            $arguments += @('--headers', 'Content-Type=application/json', '--body', "@$bodyFile")
        }
        Invoke-AzureCli -Arguments $arguments
    }
    finally {
        if ($bodyFile) { Remove-Item -LiteralPath $bodyFile -Force }
    }
}

function Get-FabricItems {
    param([string] $Url)
    do {
        $page = Invoke-Fabric -Method GET -Url $Url
        $page.value
        $Url = $page.continuationUri
    } while ($Url)
}

Get-Command az -ErrorAction Stop | Out-Null
$account = Invoke-AzureCli -Arguments @('account', 'show')
if ($account.tenantId -ne $TenantId.ToString()) {
    throw "Sign into the requested tenant first: az login --tenant $TenantId"
}
$api = 'https://api.fabric.microsoft.com/v1'
$capacities = @(Get-FabricItems -Url "$api/capacities" | Where-Object {
    $_.azureResourceId -eq $CapacityResourceId
})
if ($capacities.Count -ne 1 -or $capacities[0].state -ne 'Active') {
    throw 'The requested capacity is not uniquely visible and Active. Check its deployment, Fabric propagation and your capacity administrator/contributor access, then rerun.'
}
$capacity = $capacities[0]

if ($PSCmdlet.ParameterSetName -eq 'Create') {
    $existing = @(Get-FabricItems -Url "$api/workspaces" | Where-Object { $_.displayName -eq $DisplayName })
    if ($existing.Count -gt 0) {
        throw 'A visible workspace already uses this name. Rerun with its explicit -WorkspaceId or choose a distinct name.'
    }
    if (-not $PSCmdlet.ShouldProcess($DisplayName, "Create Fabric workspace on capacity $($capacity.id) and add builder group as Member")) {
        return
    }
    $workspace = Invoke-Fabric -Method POST -Url "$api/workspaces" -Body @{
        displayName = $DisplayName
        capacityId = $capacity.id
        description = 'Northwind Rayfin and Foundry hackathon'
    }
    $createdWorkspaceId = [guid]::Empty
    if (-not [guid]::TryParse([string] $workspace.id, [ref] $createdWorkspaceId) -or
        $createdWorkspaceId -eq [guid]::Empty) {
        throw 'Workspace creation did not return a valid ID. Inspect Fabric before retrying; do not create another workspace blindly.'
    }
    $WorkspaceId = $createdWorkspaceId
    Write-Host "Created workspace: $WorkspaceId."
    if ($OnWorkspaceCreated) {
        & $OnWorkspaceCreated $WorkspaceId
    }
    else {
        Write-Host "Save WorkspaceId $WorkspaceId for later runs, including recovery after a failure."
    }
}
elseif (-not $PSCmdlet.ShouldProcess($WorkspaceId, 'Verify workspace capacity and add builder group as Member')) {
    return
}

$workspaceUrl = "$api/workspaces/$WorkspaceId"
$verified = Invoke-Fabric -Method GET -Url $workspaceUrl
if ($verified.capacityId -ne $capacity.id) {
    throw "Workspace $WorkspaceId is not assigned to the requested capacity. No capacity migration or role changes were performed."
}
$rolesUrl = "$workspaceUrl/roleAssignments"
$roles = @(Get-FabricItems -Url $rolesUrl)
$groupRoles = @($roles | Where-Object { $_.principal.id -eq $BuilderGroupObjectId.ToString() })
if ($groupRoles.Count -gt 0) {
    if ($groupRoles.Count -ne 1 -or $groupRoles[0].principal.type -ne 'Group' -or
        $groupRoles[0].role -notin @('Member', 'Admin')) {
        throw 'The builder group has an incompatible existing workspace role. Review it explicitly; no role was overwritten.'
    }
}
else {
    Invoke-Fabric -Method POST -Url $rolesUrl -Body @{
        principal = @{ id = $BuilderGroupObjectId.ToString(); type = 'Group' }
        role = 'Member'
    } | Out-Null
}
$verifiedRoles = @(Get-FabricItems -Url $rolesUrl | Where-Object {
    $_.principal.id -eq $BuilderGroupObjectId.ToString() -and
    $_.principal.type -eq 'Group' -and $_.role -in @('Member', 'Admin')
})
if ($verifiedRoles.Count -ne 1) { throw 'Builder-group workspace access read-back validation failed.' }

[pscustomobject] @{
    TenantId = $TenantId.ToString()
    WorkspaceId = $WorkspaceId.ToString()
    DisplayName = $verified.displayName
    CapacityId = $capacity.id
    BuilderGroupObjectId = $BuilderGroupObjectId.ToString()
    BuilderRole = $verifiedRoles[0].role
}

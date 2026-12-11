# Environment setup: script order

Run commands in **PowerShell from the repository root**, not this folder. You need Azure CLI, its Bicep component (`az bicep version`), and PowerShell 5.1 or later.

**Azure resources already deployed? Start at step 2. A Fabric capacity is not a workspace.**

| Step | What you do |
|---|---|
| 1 | Deploy Azure resources |
| 2 | Create the Fabric workspace and grant participant access |
| 3 | Create the shared SPA sign-in registration |
| 4 | Build and deploy participant apps |
| 5 | Add each app's sign-in callback |

## 1. Deploy Azure resources

Create local settings files without overwriting existing ones:

```powershell
if (-not (Test-Path .\infra\.env)) {
    Copy-Item .\infra\.env.example .\infra\.env
}
if (-not (Test-Path .\infra\main.parameters.local.json)) {
    Copy-Item .\infra\main.parameters.example.json .\infra\main.parameters.local.json
}
```

In `infra\.env`, fill in `AZURE_TENANT_ID` and `AZURE_SUBSCRIPTION_ID`; keep `AZURE_DEPLOYMENT_NAME=rayfin-hackathon` or choose a stable name. Use unquoted `KEY=VALUE` lines. Choose the workspace and builder-group names there too:

```text
FABRIC_WORKSPACE_NAME=rayfin-hackathon
BUILDER_SECURITY_GROUP_NAME=rayfin-hackathon-builders
BUILDER_SECURITY_GROUP_OBJECT_ID=
```

If you already have `.env`, add these lines without replacing your existing settings. **Leave the group ID blank for a new environment**; access setup creates the security group and saves its ID automatically.

In `infra\main.parameters.local.json`, replace `<ORGANIZER_UPN>` with your Fabric capacity administrator's tenant sign-in name. Review the supplied resource names, regions, Fabric SKU and model capacity. Confirm both models are available and have sufficient quota. Keep both local files out of Git.

Sign in, preview, then deploy:

```powershell
$deployment = Get-Content .\infra\.env -Raw | ConvertFrom-StringData
az login --tenant $deployment.AZURE_TENANT_ID
.\scripts\Deploy-Hackathon.ps1
```

Stop on preview errors. **Deployment starts billable resources.**

```powershell
.\scripts\Deploy-Hackathon.ps1 -Deploy
```

This creates the resource group, Foundry account/project, two model deployments and Fabric capacity. It does not create the workspace or assign participant access. `-Deploy` runs without a confirmation prompt; keep the same settings for reruns.

## 2. Create the Fabric workspace and grant access

| What you need | Details |
|---|---|
| Workspace/group names | Set `FABRIC_WORKSPACE_NAME` and `BUILDER_SECURITY_GROUP_NAME` in `infra\.env` |
| Entra permissions | Read security groups and create one if the saved group ID is blank; tenant group-creation policy must permit this |
| Fabric permissions | Tenant permission to create workspaces and capacity administrator/contributor access; capacity must be Active |
| Azure permissions | Read the Foundry resources and read/create role assignments; Contributor alone cannot assign roles |

Load the saved deployment settings and sign in as the authorized access-setup organizer. This also works in a new terminal:

```powershell
$deployment = Get-Content .\infra\.env -Raw | ConvertFrom-StringData
az login --tenant $deployment.AZURE_TENANT_ID
az account set --subscription $deployment.AZURE_SUBSCRIPTION_ID

$resourcesJson = az deployment sub show --name $deployment.AZURE_DEPLOYMENT_NAME `
    --subscription $deployment.AZURE_SUBSCRIPTION_ID --query properties.outputs --output json
if ($LASTEXITCODE -ne 0) { throw 'Cannot read deployment resource IDs. Stop before setting access.' }
$resources = ($resourcesJson -join "`n") | ConvertFrom-Json

$accessParameters = @{
    TenantId = $deployment.AZURE_TENANT_ID
    FoundryProjectResourceId = $resources.foundryProjectResourceId.value
    CapacityResourceId = $resources.fabricCapacityResourceId.value
}
.\scripts\Set-HackathonAccess.ps1 @accessParameters -WhatIf
```

The script reads workspace/group settings from `.env`. For a new group, `-WhatIf` previews its creation and the intended access; full workspace/access checks need the real group ID. No preview creates a group or changes `.env`.

After reviewing the preview, apply the changes:

```powershell
$access = .\scripts\Set-HackathonAccess.ps1 @accessParameters
$access
```

The group starts empty. Add each participant's existing Entra user object ID:

```powershell
az ad group member add --group $access.BuilderGroupObjectId `
    --member-id '<PARTICIPANT_ENTRA_OBJECT_ID>'
```

You need group membership-management permission; this does not create user accounts or assign licenses. Allow membership propagation before testing.

| Assignee | Access granted |
|---|---|
| Builder group | Fabric workspace Member |
| Builder group | Foundry User and Cognitive Services OpenAI Contributor on the Foundry account |
| Builder group | Foundry Project Manager on the existing project |
| Project managed identity | Foundry User on the account |

Optionally add `ConsumerGroupObjectId = '<CONSUMER_SECURITY_GROUP_OBJECT_ID>'` to the hashtable before previewing. Use a distinct group; it receives only Foundry Agent Consumer on the project, not Fabric access.

Save the returned **WorkspaceId**. For reruns or recovery, use it instead of creating another workspace:

```powershell
$accessParameters.WorkspaceId = '<SAVED_WORKSPACE_ID>'
$access = .\scripts\Set-HackathonAccess.ps1 @accessParameters
```

If setup fails, successful changes remain. The saved group ID prevents duplicate groups; save any reported workspace ID and rerun by ID. Existing compatible access is preserved; incompatible roles stop for review.

To use an existing non-mail-enabled, non-role-assignable security group, put its verified object ID in `BUILDER_SECURITY_GROUP_OBJECT_ID`. Name collisions stop for review instead of adopting a group by name. Explicit `-DisplayName` and `-BuilderGroupObjectId` parameters still override the file; `-EnvFile` selects another settings file.

**Do not run both workspace scripts.** `Set-HackathonAccess.ps1` calls `Set-HackathonWorkspace.ps1` automatically. Run the latter directly only for Fabric-only setup; it creates the workspace and membership but does not assign Foundry roles.

## 3. Create the shared SPA sign-in registration

The **lab administrator** runs this, with permission to manage Entra app registrations and enterprise applications. Replace the display-name placeholder:

```powershell
$deployment = Get-Content .\infra\.env -Raw | ConvertFrom-StringData
az login --tenant $deployment.AZURE_TENANT_ID --allow-no-subscriptions
$spaParameters = @{
    TenantId = $deployment.AZURE_TENANT_ID
    DisplayName = '<EVENT_SPA_DISPLAY_NAME>'
}
.\scripts\Set-HackathonSpaRegistration.ps1 @spaParameters -WhatIf
```

Review the preview, then create the registration:

```powershell
$spa = .\scripts\Set-HackathonSpaRegistration.ps1 @spaParameters
$spa
```

Save the returned **ClientId**. This creates a single-tenant SPA using authorization code with PKCE and Foundry's delegated `user_impersonation` permission. No secret is needed. Callbacks are added after app deployment.

For later updates, use `-ClientId` instead of `-DisplayName`; do not recreate the registration. If tenant-wide consent is needed, an authorized Entra administrator explicitly runs:

```powershell
.\scripts\Set-HackathonSpaRegistration.ps1 -TenantId $deployment.AZURE_TENANT_ID `
    -ClientId '<CREATED_SPA_CLIENT_ID>' -GrantAdminConsent
```

Otherwise, user consent depends on tenant policy. Enable enterprise-app sign-in and assign users/groups if the tenant requires it. If the script reports a missing Foundry API enterprise application, the tenant administrator must enable that API before rerunning. Consent does not grant Foundry or Fabric data access.

## 4. Build and deploy participant apps

Give participants the tenant ID, workspace name/ID, Foundry project endpoint from the deployment outputs, model deployment names, and SPA client ID.

Participants build and deploy their Rayfin apps into the workspace, then provide each actual HTTPS **hosting URL** to the lab administrator. The setup scripts do not create apps, lakehouses, semantic models, agents or Fabric IQ connections.

## 5. Add each app's sign-in callback

The **lab administrator** runs this after each app's hosting URL exists. Reload settings and sign in as in step 3 if using a new terminal. Replace both placeholders:

```powershell
$callbackParameters = @{
    TenantId = $deployment.AZURE_TENANT_ID
    ClientId = '<CREATED_SPA_CLIENT_ID>'
    FabricEndpoint = '<ACTUAL_DEPLOYED_HTTPS_APP_HOSTING_URL>'
}
.\scripts\Add-HackathonSpaCallback.ps1 @callbackParameters -WhatIf
```

Review the hosting root, then apply:

```powershell
.\scripts\Add-HackathonSpaCallback.ps1 @callbackParameters
```

The callback is the exact HTTPS hosting root **with a trailing slash**, not a Fabric portal/API URL. Match the app's MSAL `redirectUri` to it. Do not register `/foundry-popup.html`; that is a popup relay, not the callback.

Existing callbacks are preserved. Add callbacks one at a time to avoid concurrent updates.

## Before participants start

Confirm required licenses and Fabric tenant features are enabled; these scripts do not configure them. With an actual participant account, test workspace access, both model deployments, Fabric IQ authentication and live data, and app sign-in in both a standalone browser tab and the Fabric portal. Builder Member/Admin access does not verify Viewer-level RLS.

**Capacity bills while active.** Plan pause/resume times; the scripts do not schedule pauses or cleanup.

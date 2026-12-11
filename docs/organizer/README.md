# Organizer: provision a fresh environment

Run this before participants start [Setup Tooling](../setup/README.md). These files prepare a new environment; they do not deploy participant apps, agents, lakehouses or semantic models.

For the setup sequence and workspace-creation scripts, see the [script order](../../scripts/README.md).

| File | Purpose |
|---|---|
| `infra/main.bicep` | Subscription deployment: dedicated resource group and the resources below |
| `infra/resources.bicep` | Foundry account/project, GPT-6.2 Astra/Sol deployments, and Fabric capacity; no Azure RBAC assignments |
| `scripts/Deploy-Hackathon.ps1` | Read deployment settings from `infra/.env` and Bicep parameters from JSON; preview by default or deploy with `-Deploy`, without a confirmation prompt |
| `scripts/Set-HackathonAccess.ps1` | Separate access setup: create/save the builder security group, assign Foundry roles and create/verify the Fabric workspace with group Member access |
| `scripts/Set-HackathonWorkspace.ps1` | Fabric-only helper called by the access script; no need to run it separately |
| `scripts/Set-HackathonSpaRegistration.ps1` | Create/update the shared SPA, save its client ID in `.env`, and grant the hackathon's required targeted admin consent |
| `scripts/Add-HackathonSpaCallback.ps1` | Append a deployed app's exact HTTPS hosting root to that SPA's callbacks |

**Deploy resources first, then run access setup separately.** Bicep provisions the Azure resources. The PowerShell access script handles Azure RBAC and Fabric workspace creation/membership. Separate Microsoft Graph scripts handle the SPA. Required permissions are listed below.

## 1. Confirm inputs, permissions and tenant readiness

Use an existing Entra tenant and Azure subscription. Creating a tenant, inviting participants, assigning licenses and changing tenant policies are not automated.

Confirm the [required licenses and subscriptions](../../README.md#licenses-and-subscriptions), including each builder's Power BI Pro/PPU and coding-assistant access, before the event.

Have the organizer confirm:

- The target tenant/subscription, a new resource group name, and a short lowercase alphanumeric naming prefix starting with a letter.
- Foundry and Fabric regions. They can differ. Check Agent Service, Fabric IQ, Rayfin, and the exercise's Fabric workloads in those regions.
- Fabric capacity SKU and model capacity units sized for participant concurrency, budget and quota. No SKU or model quota is assumed sufficient for the whole event.
- Workspace and builder **security-group** names in `infra\.env`. Access setup creates the group and saves its object ID there; optionally supply a verified existing group ID instead. Add builders/organizers to the group and ensure memberships are effective before testing.
- Capacity administrator UPNs, including the organizer who runs workspace setup. These are user identities, not the builder group's object ID.

Install the [local tools and Foundry Dev Pack](../setup/README.md), plus a current Azure CLI Bicep component (`az bicep version`). The scripts support Windows PowerShell 5.1 and PowerShell 7. Use your organization's approved installation process.

These templates target **Azure public cloud**, use Entra authentication only, and enable Foundry's public HTTPS endpoint so participant machines and Fabric can reach it. They do not create private networking or override Azure Policy. If public access is prohibited, stop and design the required networking before deployment. No client secrets or API keys are created or exported.

### Organizer permissions

| Task | Required access | Scope / owner |
|---|---|---|
| Deploy Bicep | Create resource groups and the specified Azure resources; no RBAC-assignment write permission needed | Resource-deployment organizer; target subscription and resource group |
| Register resource providers | Register `Microsoft.CognitiveServices` and `Microsoft.Fabric` if not already registered | Authorized subscription administrator |
| Set Foundry access | Read the deployed Foundry resources and read/create the specified Azure role assignments; Contributor alone cannot assign roles | Access-setup organizer; Foundry account and project |
| Create/read the builder group | Read security groups and create one under the tenant's group-creation policy; Azure RBAC alone is insufficient | Access-setup organizer; Entra tenant |
| Add participants to the group | Manage membership of the builder security group | Group owner or authorized Entra administrator |
| Create the Fabric workspace | Tenant permission to create workspaces and capacity administrator/contributor access | Access-setup organizer; Fabric tenant and target capacity |
| Set existing workspace membership | Workspace Member or Admin, subject to Fabric's role-assignment rules | Access-setup organizer; target workspace |
| Enable Fabric features and licenses | Authority to enable the required apps, functions/writeback, semantic-model and Fabric IQ features and assign licenses | Fabric / licensing administrator |
| Manage SPA sign-in | Create/manage the SPA and enterprise application, read the Foundry API service principal, enable sign-in/assign users when required, and add callbacks | Lab administrator; Entra tenant |
| Grant tenant-wide consent | Tenant authority to grant the approved delegated consent; app ownership alone is insufficient | Authorized Entra administrator |
| Configure Fabric IQ OAuth | Any tenant-level OAuth-app setup or admin consent required by the supported delegated flow | Lab administrator; separate from SPA administration |

### Participant permissions

After resource deployment, run `scripts/Set-HackathonAccess.ps1` to create/reuse the builder security group and apply these assignments. Add each participant to the group afterward:

| Assignee | Role | Scope | Purpose |
|---|---|---|---|
| Builder security group | Foundry User | Shared Foundry account; inherited by the project | Build/test agents, use models and perform Foundry data-plane operations; alone, this cannot deploy models or add connections |
| Builder security group | Cognitive Services OpenAI Contributor | Shared Foundry account | Create/manage Azure OpenAI model deployments, including GPT-6.2 Astra/Sol |
| Builder security group | Foundry Project Manager | Existing hackathon Foundry project only | Create Fabric IQ project connections and manage project resources |
| Builder security group | Fabric Member | Hackathon Fabric workspace | Create lakehouses, notebooks, semantic models and Rayfin apps |
| Project's managed identity | Foundry User only | Shared Foundry account | Runtime access; no model-deployment or connection-management role |
| Optional, distinct consumer security group | Foundry Agent Consumer only | Existing hackathon Foundry project | Invoke agents; no model-deployment, connection-management or Fabric access assignment |

References: [built-in role definitions](https://learn.microsoft.com/azure/role-based-access-control/built-in-roles/ai-machine-learning), [connection permissions](https://learn.microsoft.com/azure/foundry/how-to/connections-add#prerequisites), [Foundry RBAC](https://learn.microsoft.com/azure/foundry/concepts/rbac-foundry), and [Fabric IQ prerequisites](https://learn.microsoft.com/fabric/iq/connectors/foundry-fabric-iq#prerequisites).

### Access boundaries and separate prerequisites

| Area | Requirement / boundary |
|---|---|
| Shared model management | OpenAI Contributor can update/delete any model deployment in the account and manage OpenAI content-filter policies and commitment plans |
| Project management | Project Manager can manage project resources and assign/remove Foundry User within that project, subject to its built-in restriction; not unrestricted IAM administration |
| Resource isolation | Use a dedicated hackathon account/project; aliases do not isolate participants or prevent changes to shared resources |
| Deployment scope | These roles cover the requested Azure OpenAI deployments, not every partner-model or managed-compute deployment type |
| Cost and quota | Organizer sets model/capacity limits, checks quota and tracks spending |
| Subscription quota visibility | Not assigned by the access script; separately approve Cognitive Services Usages Reader at subscription scope only if participants need quota browsing |
| Participant administration | No subscription/resource-group Owner or Contributor, capacity administrator, Entra administrator, or SPA ownership required |
| Fabric licensing | Required Fabric entitlement plus Power BI Pro or PPU for semantic-model authoring/collaboration; group RBAC does not assign licenses |
| Fabric data access | Signed-in user needs access to the target semantic model; Foundry roles and consent do not grant Fabric data access |
| RLS verification | Workspace Member/Admin is for builders, not an isolation test; verify RLS separately with an intended Viewer-level identity |
| SPA sign-in | Lab admin handles registration, enterprise-app sign-in enablement/user assignment when required, consent and callbacks; participants only sign in |
| Fabric IQ authentication | Participants create alias-named project connections using their own delegated Fabric identity; tenant OAuth setup/consent remains admin-owned |
| Credentials | No shared organizer tokens or client secrets in the SPA |
| Publishing agent applications | Additional account-scope permissions required; the project-scoped assignment does not prove publishing access |
| Capacity administrators | Required administrator UPNs remain Bicep capacity configuration; this does not add them to a Fabric workspace |
| Separate authorization systems | Azure subscription ownership does not grant Fabric tenant administration or Entra app-management rights |

Require aliases on participant deployments/connections, protect shared resources through event procedures, and agree capacity/cost limits before deployment. Resolve disabled features with the responsible administrator rather than bypassing policy.

## 2. Check both models and prepare parameters

The default deployments are **`gpt-6.2-astra`** and **`gpt-6.2-sol`**, both pinned to **`2026-11-17`**, with automatic model-version upgrades disabled. See the [current model documentation](https://learn.microsoft.com/azure/foundry/foundry-models/concepts/models-sold-directly-by-azure#gpt-62) and [region/deployment-type availability](https://learn.microsoft.com/azure/foundry/foundry-models/concepts/models-sold-directly-by-azure-region-availability). Documentation is not proof of subscription access or quota.

From the repository root, create local settings files without overwriting existing ones:

```powershell
if (-not (Test-Path .\infra\.env)) {
    Copy-Item .\infra\.env.example .\infra\.env
}
if (-not (Test-Path .\infra\main.parameters.local.json)) {
    Copy-Item .\infra\main.parameters.example.json .\infra\main.parameters.local.json
}
```

In `infra\.env`, set the tenant/subscription/deployment settings and choose `FABRIC_WORKSPACE_NAME`, `BUILDER_SECURITY_GROUP_NAME` and `EVENT_SPA_DISPLAY_NAME` using unquoted `KEY=VALUE` lines. Leave `FABRIC_WORKSPACE_ID`, `BUILDER_SECURITY_GROUP_OBJECT_ID` and `EVENT_SPA_CLIENT_ID` blank for a new environment; the setup scripts save and reuse these IDs. For an existing `.env`, add missing keys from the example without replacing existing values. The JSON example has pilot settings filled in; in `infra\main.parameters.local.json`, replace `<ORGANIZER_UPN>` and review the resource names, regions, `fabricSku` and `modelCapacity`. See the [short settings guide](../../infra/README.md#2-choose-your-settings).

Load those settings and sign into the intended tenant:

```powershell
$deployment = Get-Content .\infra\.env -Raw | ConvertFrom-StringData
$settings = Get-Content .\infra\main.parameters.local.json -Raw | ConvertFrom-Json
az login --tenant $deployment.AZURE_TENANT_ID
az account show --subscription $deployment.AZURE_SUBSCRIPTION_ID `
    --query '{subscription:id,tenant:tenantId}' --output table

az cognitiveservices model list --location $settings.parameters.foundryLocation.value `
    --subscription $deployment.AZURE_SUBSCRIPTION_ID --output json
az cognitiveservices usage list --location $settings.parameters.foundryLocation.value `
    --subscription $deployment.AZURE_SUBSCRIPTION_ID --output table
```

Confirm both exact model names, versions, deployment SKUs and available quota in the target subscription. The template defaults to `GlobalStandard`; choose `DataZoneStandard` or `Standard` only if both models support it in the chosen region. Check data-residency requirements before choosing global deployment. Model capacity is in **model-specific deployment units**, not raw tokens per minute. If access/quota is unavailable, request it or choose another supported region consistent with your data-residency requirements; do not silently substitute models.

The example uses `westus3`, `F32` and `300` capacity units per model as pilot starting points, not a validated concurrency guarantee. The two deployments share the configured capacity value; Azure still applies each model's own quota/unit conversion.

The JSON is a standard ARM/Bicep parameter file; deployment context and workspace/group setup settings belong only in `.env`. If upgrading from the earlier combined JSON, copy the three context values into `.env`, remove the JSON's `deployment` section, and restore `$schema` and `contentVersion` as shown in the example. Preserve your resource parameters.

Participant group IDs are **not Bicep parameters**. Access setup reads/saves the builder ID in `.env`; optionally supply a distinct runtime consumer group to that command. See the permission tables above for all assignments.

`infra/.env` and parameter/deployment-output files named `infra/*.local.json` are ignored by Git. Commit only the examples, not tenant-specific configuration, outputs or credentials.

## 3. Preview and deploy Azure resources

Preview the changes before deploying. The Azure CLI compiles Bicep as part of the preview:

```powershell
.\scripts\Deploy-Hackathon.ps1
```

Stop on errors. Review the resource group, names, model versions/quotas, public network access, capacity administrators and Fabric SKU. The Fabric capacity starts incurring charges when created, and model inference is billed separately. Do not run deployment commands merely to validate these files. Foundry RBAC and workspace Member access are configured separately in step 4.

```powershell
.\scripts\Deploy-Hackathon.ps1 -Deploy
```

The wrapper verifies the target subscription's tenant and explicitly scopes Azure calls. `-Deploy` runs without a confirmation prompt. It does not change the default subscription or run access/SPA setup.

Reuse the same deployment name, parameters and resource group for reruns. Stable resource names prevent duplicate resources. If a deployment partially fails, inspect it and rerun with the original inputs rather than creating another environment.

If upgrading from the earlier Bicep version, remove `builderGroupObjectId` and `consumerGroupObjectId` from any old local parameter files; pass them to the access script instead. Incremental deployment does **not** remove old RBAC assignments just because they are no longer in Bicep. The access script reuses existing matching assignments, including ones originally created by Bicep, without deleting or recreating them.

## 4. Set up Foundry and Fabric access

Run this **separately after deployment**, signed in as the authorized access-setup organizer. Select the target tenant/subscription first if using another account or terminal. The script requires the Foundry project and capacity to be in the same deployment subscription, verifies the deployed project identity, and checks existing Azure assignments before making changes.

The command reads workspace/group names from `.env`. If `BUILDER_SECURITY_GROUP_OBJECT_ID` is blank, it creates the builder group and saves the real ID before configuring access. Otherwise, it verifies the saved group. A name collision stops for explicit review rather than adopting an existing group. To reuse an existing non-mail-enabled, non-role-assignable security group, set its verified object ID in `.env`. Explicit `-DisplayName` and `-BuilderGroupObjectId` parameters remain supported; `-EnvFile` selects another settings file.

The capacity's Azure resource ID is not its Fabric capacity GUID; the helper resolves the GUID through Fabric and verifies that the capacity is Active. Workspace creation immediately saves `FABRIC_WORKSPACE_ID` in `.env`, before membership setup, so failed membership or Azure assignments can be retried without creating another workspace.

Read the resource IDs from the completed deployment, then preview access setup. This lookup does not redeploy resources.

```powershell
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

Optionally add `ConsumerGroupObjectId = '<CONSUMER_SECURITY_GROUP_OBJECT_ID>'` to the hashtable. It must be a different group; its assignment is listed in the participant table.

After reviewing the preview and obtaining access-change approval:

```powershell
$access = .\scripts\Set-HackathonAccess.ps1 @accessParameters
```

The workspace ID is saved automatically. The group starts empty; add participants using their existing Entra user object IDs:

```powershell
az ad group member add --group $access.BuilderGroupObjectId `
    --member-id '<PARTICIPANT_ENTRA_OBJECT_ID>'
```

Repeat for each participant, using an identity with group membership-management permission. For recovery or subsequent runs, rerun the same command; it reads `FABRIC_WORKSPACE_ID` from `.env`:

```powershell
$access = .\scripts\Set-HackathonAccess.ps1 @accessParameters
```

| Existing access | Script behavior |
|---|---|
| Matching exact-scope Azure assignments | Reuse without deleting/recreating |
| Builder group has workspace Member or Admin | Preserve the existing role |
| Incompatible workspace role or conditional Azure assignment | Stop for explicit review; do not overwrite or broaden |
| Other roles or memberships | Preserve; no removals or capacity migrations |
| Previously supplied consumer group omitted | Preserve its existing access; revocation needs separate approval |
| New participant added to the builder group | Inherits the group's assignments after propagation; no script rerun needed |
| Workspace creator | Remains workspace Admin |

`-WhatIf` makes no changes, including to `.env`. With a new group, it previews group creation and intended access; full workspace/access checks require the real group ID. Actual setup creates/verifies the group, creates/verifies the workspace, then adds missing Azure assignments and reads them back. These services do **not** form a transaction: on failure, successful changes remain. Rerun the same command to reuse saved IDs and complete missing access. If saving an ID fails, copy the reported setting into `.env` before retrying. If propagation is incomplete, wait and rerun. On authorization/consent errors, resolve the organizer's permissions interactively; on throttling, respect the service's retry guidance. No mock workspace or identity fallback is used.

This command does not deploy Bicep, create users, add group members, assign licenses, or configure the SPA.

## 5. Create the shared Foundry SPA registration

The **lab administrator with tenant-wide consent authority**, not each participant, performs this section. Tenant-wide Foundry delegated consent is required for this hackathon; app ownership alone does not grant that authority. Preview first:

```powershell
$deployment = Get-Content .\infra\.env -Raw | ConvertFrom-StringData
$spaParameters = @{
    TenantId = $deployment.AZURE_TENANT_ID
    EnvFile = '.\infra\.env'
    GrantAdminConsent = $true
}
.\scripts\Set-HackathonSpaRegistration.ps1 @spaParameters -WhatIf
```

Then create/configure the registration and grant the required consent:

```powershell
$spa = .\scripts\Set-HackathonSpaRegistration.ps1 @spaParameters
```

| SPA setting | Value |
|---|---|
| Tenant / authentication | Single-tenant SPA; authorization code with PKCE; implicit grants disabled |
| Delegated API permission | `https://ai.azure.com/user_impersonation` only |
| Secret / certificate | None |
| Tenant-wide consent | Required; `GrantAdminConsent = $true` above grants Foundry's delegated scope |
| Data and resource authorization | Consent does not grant Foundry RBAC or Fabric permissions |

Creation without callbacks is intentional: app hosting URLs do not exist yet. The script reads `EVENT_SPA_DISPLAY_NAME` from `.env` and saves `EVENT_SPA_CLIENT_ID` immediately after creation, before enterprise-app/consent setup. Rerun the same command to reuse that ID and complete any failed setup.

The script discovers the Foundry API and delegated scope from the target tenant rather than assuming scope IDs. If the Microsoft Foundry API enterprise application is absent, ask the tenant administrator to provision/enable that first-party API through the supported Foundry/Entra process, then rerun. The script does not create an arbitrary substitute API.

The consent switch preserves existing granted scopes. Saved client IDs are reused automatically; explicit `-ClientId` is still supported. A duplicate display name without a saved ID is rejected instead of guessing which app to modify. If saving the client ID fails, copy the reported `EVENT_SPA_CLIENT_ID` setting into `.env` before retrying. The scripts read back changes and preserve existing callbacks and unrelated API permissions. Run callback updates serially: Graph updates the whole callback array, so simultaneous organizer writes can race.

## 6. Add each deployed app's callback

The participant supplies their actual deployed Rayfin hosting URL to the **lab administrator**, who runs this only after that URL exists:

```powershell
$deployment = Get-Content .\infra\.env -Raw | ConvertFrom-StringData
.\scripts\Add-HackathonSpaCallback.ps1 -TenantId $deployment.AZURE_TENANT_ID `
    -ClientId $deployment.EVENT_SPA_CLIENT_ID `
    -FabricEndpoint '<ACTUAL_DEPLOYED_HTTPS_APP_HOSTING_URL>' -WhatIf
```

Review the derived hosting root, then rerun without `-WhatIf`. The script appends `https://<actual-host>/`, with a trailing slash, without removing other participants' callbacks. It rejects Fabric portal/API URLs, HTTP, wildcards, credentials, query strings and fragments. Rerunning for the same origin does not duplicate it.

Match the app's MSAL `redirectUri` exactly to that hosting root. Do **not** register `/foundry-popup.html`: it is the embedded popup relay, not an OAuth callback. See the [Foundry integration exercise](../foundry-agent/README.md#before-connecting) for callback bridging, memory-only tokens and both hosting contexts.

## 7. Verify before the event

Give participants the tenant ID, Fabric workspace name/ID, `foundryProjectEndpoint`, deployment names (`gpt-6.2-astra` and `gpt-6.2-sol`), and SPA client ID through your approved event channel.

Use an actual participant account to confirm workspace access, agent creation, and inference on **both** shared deployments. Check capacity/quota and cost, then create an alias-named test OpenAI deployment in the existing account; verify it without modifying the shared deployments. Confirm the same participant can create an alias-named **project-scoped Fabric IQ connection**, complete its delegated authentication and query the live semantic model as themselves. Creating the connection alone does not prove Fabric access or identity propagation. Obtain approval before removing any test resources.

Have the lab administrator complete the SPA setup/callbacks and any required tenant consent. Then use the participant account to verify Foundry popup sign-in, callback completion and live answers in **both** standalone hosting and Fabric embedding. Do not replace unavailable participant access with the organizer's identity.

The optional consumer group still needs separately approved Fabric model access. Test intended Viewer-level RLS separately; builder Member/Admin results do not prove it. Record any unavailable account, role or hosting-context check as **not verified**. Successful infrastructure deployment or offline tests alone do not prove these flows.

These scripts do not configure Fabric IQ connections, create agents/models from the workbook, deploy Rayfin apps, grant per-model/RLS access, or change tenant policies. Those steps remain in the participant exercises or require an administrator.

## Local validation without provisioning

```powershell
az bicep build --file .\infra\main.bicep --stdout | Out-Null
az bicep lint --file .\infra\main.bicep
.\scripts\tests\Set-HackathonSpaRegistration.Tests.ps1
.\scripts\tests\Set-HackathonWorkspace.Tests.ps1
.\scripts\tests\Deploy-Hackathon.Tests.ps1
git diff --check
```

The PowerShell tests replace Azure CLI with an offline stand-in; no live account or external test framework is needed. The workspace test script also exercises the combined access command. Together they verify additive registration changes, consent opt-in, callback validation, tenant/capacity checks, builder/runtime/consumer role scopes, workspace-role preservation, environment-file parsing, preview-only defaults, explicit deployment, `-WhatIf`, reruns and partial-failure recovery. They do not validate live service availability or tenant permissions.

After the event, review costs and explicitly approve capacity suspension or resource cleanup. No automatic suspension, deletion, consent revocation or app-registration removal is included.

[Back to the hackathon](../../README.md)

# Deploy the hackathon resources

**You do not need to edit the Bicep files.** Put deployment/access settings in `.env` and resource settings in JSON.

Bicep creates a resource group, Foundry account/project, GPT-6.2 Astra/Sol deployments, and Fabric capacity (compute). **It does not create the Fabric workspace.** Use the PowerShell scripts below for that.

Full setup order: [Azure resources -> workspace/access -> SPA -> apps -> callbacks](../scripts/README.md).

## 1. Before you start

- Install [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) and check `az bicep version`.
- Have an organizer confirm Azure permissions, model availability/quota, Fabric features, licensing and budget. See the [organizer guide](../docs/organizer/README.md#1-confirm-inputs-permissions-and-tenant-readiness).
- Run all commands below in **PowerShell from the repository root**, not the `infra` folder.

## 2. Choose your settings

Create the two local files without overwriting existing settings:

```powershell
if (-not (Test-Path .\infra\.env)) {
    Copy-Item .\infra\.env.example .\infra\.env
}
if (-not (Test-Path .\infra\main.parameters.local.json)) {
    Copy-Item .\infra\main.parameters.example.json .\infra\main.parameters.local.json
}
```

Open `infra\.env` and fill in these **unquoted** `KEY=VALUE` lines:

| In `infra\.env` | What to enter |
|---|---|
| `AZURE_TENANT_ID` | Your Entra tenant ID |
| `AZURE_SUBSCRIPTION_ID` | The Azure subscription to deploy into |
| `AZURE_DEPLOYMENT_NAME` | Keep `rayfin-hackathon`, or choose a stable deployment name |
| `FABRIC_WORKSPACE_NAME` | Name for the workspace created during access setup; example: `rayfin-hackathon` |
| `FABRIC_WORKSPACE_ID` | Leave blank for a new environment; access setup saves and reuses the workspace ID |
| `BUILDER_SECURITY_GROUP_NAME` | Name for the new participant security group; example: `rayfin-hackathon-builders` |
| `BUILDER_SECURITY_GROUP_OBJECT_ID` | Leave blank to create the group; access setup saves its ID here for reruns. Set a verified existing security-group ID to reuse it |
| `EVENT_SPA_DISPLAY_NAME` | Name for the shared sign-in registration; example: `rayfin-hackathon-spa` |
| `EVENT_SPA_CLIENT_ID` | Leave blank for a new environment; SPA setup saves and reuses the client ID |

The scripts read `.env` as data, not executable PowerShell. Blank lines and full-line `#` comments are allowed. If you already have `.env`, add any missing workspace/group lines from the example without replacing existing settings.

The JSON example includes the pilot settings. In `infra\main.parameters.local.json`, replace `<ORGANIZER_UPN>` with your capacity administrator's tenant sign-in name, then review the other values below. **Only Bicep resource settings belong in this JSON file.**

| Under `parameters` | What to enter |
|---|---|
| `resourceGroupName` | A new resource group name, such as `rg-rayfin-hackathon` |
| `foundryLocation` | Foundry region supporting both models |
| `fabricLocation` | Fabric region supporting the required workloads |
| `namePrefix` | 2-16 lowercase letters/numbers; start with a letter |
| `fabricAdminUpns` | Capacity administrators' tenant sign-in names, inside the existing array |
| `fabricSku` | `F32` for a pilot; consider `F64` for the event after testing |
| `modelCapacity` | `300` units **per model**, not raw tokens/minute; confirm quota before deploying |
| `modelDeploymentSku` | Keep `GlobalStandard` unless another supported option is needed |
| `astraModelVersion`, `solModelVersion` | Keep the supplied versions if available in your subscription |

For our 60-person pilot, the proposed settings are `westus3`, `F32` and `300` units per model. **These are starting points, not a concurrency guarantee.** Check [live model availability and quota](../docs/organizer/README.md#2-check-both-models-and-prepare-parameters) for your subscription.

The capacity administrator can differ from the deployer. This setting does **not** grant the tenant-wide Fabric Administrator role.

**Keep both local files out of Git; they are already ignored.** Commit only the examples.

## 3. Preview without deploying

```powershell
.\scripts\Deploy-Hackathon.ps1
```

The script reads both files, checks your sign-in, prints the target, and previews changes. If sign-in is needed, follow the `az login --tenant ...` instruction it reports, then rerun. It never switches your default subscription or changes your session's environment variables.

For a fresh environment, expect **six creates**: the resource group, Foundry account, project, two model deployments and Fabric capacity. Review any unexpected updates or deletions. A successful preview does not prove participant access or workload readiness.

## 4. Deploy

**This starts billable resources. Review the preview and costs first.**

```powershell
.\scripts\Deploy-Hackathon.ps1 -Deploy
```

`-Deploy` creates or updates resources without a confirmation prompt. Without `-Deploy`, the script only previews.

Keep the same names and settings for reruns; do not create another environment to recover from a partial failure.

## 5. Create the Fabric workspace

**After Azure deployment, run `scripts\Set-HackathonAccess.ps1`.** It creates the workspace on your capacity and sets participant access.

| Script | Purpose |
|---|---|
| `Set-HackathonAccess.ps1` | Normal setup: create/save the builder group, create the workspace, grant Member access and assign Foundry roles |
| `Set-HackathonWorkspace.ps1` | Fabric-only helper, called automatically by the access script; do not run both |

Workspace/group names come from `.env`; you do not need to look up IDs for a new environment. Access setup saves the group/workspace IDs there and reuses them on reruns. The organizer needs Entra group-creation permissions as well as Fabric/Azure access-management permissions. Use the [workspace setup commands](../scripts/README.md#2-create-the-fabric-workspace-and-grant-access), then add participants to the new group.

### Why not Bicep?

Bicep deploys the Azure [Fabric capacity resource](https://learn.microsoft.com/azure/templates/microsoft.fabric/capacities). There is no native ARM workspace resource; workspace creation uses the separate [Fabric REST API](https://learn.microsoft.com/rest/api/fabric/core/workspaces/create-workspace).

Bicep could invoke a deployment script to call that API, but it would still need Fabric authentication and permissions. We keep that work in PowerShell instead.

## 6. Finish setup and control costs

Continue with [admin-run SPA setup](../docs/organizer/README.md#5-create-the-shared-foundry-spa-registration), including required tenant-wide consent, then the app exercises and callback registration. SPA setup reads its display name from `.env` and saves the client ID there. See the [script order](../scripts/README.md).

**Capacity bills while active, even when nobody uses it.** Plan pause/resume times in Azure; these templates do not schedule them. Pausing interrupts Fabric workloads and can settle outstanding usage charges. Storage and model inference are billed separately.

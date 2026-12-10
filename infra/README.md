# Deploy the hackathon resources

**You do not need to edit the Bicep files.** Put deployment settings in `.env` and resource settings in JSON.

Creates a resource group, Foundry account/project, GPT-6.2 Astra/Sol deployments, and Fabric capacity. **Workspace access, SPA registration and Rayfin app deployment are separate steps.**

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

The script reads `.env` as data, not executable PowerShell. Blank lines and full-line `#` comments are allowed.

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
| `modelDeploymentSku` | Keep `GlobalStandard` unless another supported option is approved |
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

## 4. Deploy only after approval

**This starts billable resources. Obtain approval for the preview and costs first.**

```powershell
$outputs = .\scripts\Deploy-Hackathon.ps1 -Deploy
$outputs
```

The script asks for confirmation before creating or updating resources. Without `-Deploy`, it only previews.

Keep the same names and settings for reruns; do not create another environment to recover from a partial failure.

## 5. Finish setup and control costs

Continue with [workspace and Foundry access](../docs/organizer/README.md#4-set-up-foundry-and-fabric-access), then [admin-run SPA setup](../docs/organizer/README.md#5-create-the-shared-foundry-spa-registration). Bicep does not assign participant roles.

**Capacity bills while active, even when nobody uses it.** Plan approved pause/resume times in Azure; these templates do not schedule them. Pausing interrupts Fabric workloads and can settle outstanding usage charges. Storage and model inference are billed separately.

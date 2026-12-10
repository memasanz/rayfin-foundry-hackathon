# Deploy the hackathon resources

**You do not need to edit the Bicep files.** Bicep describes what Azure should create; you supply the settings in a JSON file.

Creates a resource group, Foundry account/project, GPT-6.2 Astra/Sol deployments, and Fabric capacity. **Workspace access, SPA registration and Rayfin app deployment are separate steps.**

## 1. Before you start

- Install [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) and check `az bicep version`.
- Have an organizer confirm Azure permissions, model availability/quota, Fabric features, licensing and budget. See the [organizer guide](../docs/organizer/README.md#1-confirm-inputs-permissions-and-tenant-readiness).
- Run all commands below in **PowerShell from the repository root**, not the `infra` folder.

## 2. Choose your settings

Create a local settings file only if you do not already have one:

```powershell
if (-not (Test-Path .\infra\main.parameters.local.json)) {
    Copy-Item .\infra\main.parameters.example.json .\infra\main.parameters.local.json
}
```

Open `infra\main.parameters.local.json`. Replace every placeholder:

| Under `deployment` | What to enter |
|---|---|
| `tenantId` | Your Entra tenant ID |
| `subscriptionId` | The Azure subscription to deploy into |
| `deploymentName` | Keep `rayfin-hackathon`, or choose a stable deployment name |

These settings are read by the PowerShell wrapper, not Bicep. **Use the wrapper below; do not pass this combined file directly to `az deployment`.**

| Under `parameters` | What to enter |
|---|---|
| `resourceGroupName` | A new resource group name, such as `rg-rayfin-hackathon` |
| `foundryLocation` | Foundry region supporting both models |
| `fabricLocation` | Fabric region supporting the required workloads |
| `namePrefix` | 2-16 lowercase letters/numbers; start with a letter |
| `fabricAdminUpns` | Capacity administrators' tenant sign-in names, inside the existing array |
| `fabricSku` | `F32` for a pilot; consider `F64` for the event after testing |
| `modelCapacity` | Units **per model**, not raw tokens/minute; `1` is only a placeholder starting value |
| `modelDeploymentSku` | Keep `GlobalStandard` unless another supported option is approved |
| `astraModelVersion`, `solModelVersion` | Keep the supplied versions if available in your subscription |

For our 60-person pilot, the proposed settings are `westus3`, `F32` and `300` units per model. **These are starting points, not a concurrency guarantee.** Check [live model availability and quota](../docs/organizer/README.md#2-check-both-models-and-prepare-parameters) for your subscription.

The capacity administrator can differ from the deployer. This setting does **not** grant the tenant-wide Fabric Administrator role.

**Keep this local file out of Git; it is already ignored.**

## 3. Preview without deploying

```powershell
.\scripts\Deploy-Hackathon.ps1
```

The script checks your sign-in against the file, prints the target, and previews changes. If sign-in is needed, follow the `az login --tenant ...` instruction it reports, then rerun. It never switches your default subscription.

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

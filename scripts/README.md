# Environment setup: script order

Run commands from the **repository root**, not this folder. Start with the [infra settings](../infra/README.md#2-choose-your-settings).

**Azure resources already deployed? Start at step 2. A Fabric capacity is not a workspace.**

| Step | Run | Result / instructions |
|---|---|---|
| 1. Azure resources | `Deploy-Hackathon.ps1` to preview; add `-Deploy` to deploy | Creates the resource group, Foundry account/project, two model deployments and Fabric capacity. [Commands](../infra/README.md#3-preview-without-deploying) |
| 2. Workspace and access | `Set-HackathonAccess.ps1` | **Creates the Fabric workspace on the new capacity**, grants the builder group workspace Member access, and assigns Foundry roles. [Commands](../docs/organizer/README.md#4-set-up-foundry-and-fabric-access) |
| 3. SPA registration | `Set-HackathonSpaRegistration.ps1` | Lab admin creates the sign-in registration; save its client ID. [Commands](../docs/organizer/README.md#5-create-the-shared-foundry-spa-registration) |
| 4. Rayfin apps | Follow the [app exercise](../docs/build-app/README.md) | Build and deploy apps into the workspace. The setup scripts do not deploy apps. |
| 5. SPA callbacks | `Add-HackathonSpaCallback.ps1` | Lab admin adds each app's actual hosting URL after deployment. [Commands](../docs/organizer/README.md#6-add-each-deployed-apps-callback) |

## Step 2: what you need

| Input / access | Where it comes from |
|---|---|
| Tenant/subscription | `infra\.env` |
| Foundry project and capacity resource IDs | Azure deployment outputs; the linked commands read them automatically |
| Workspace name | Choose a new name |
| Builder security-group object ID | Existing Entra security group containing the participants |
| Fabric access | Workspace-creation permission and capacity administrator/contributor access |
| Azure access | Permission to read the Foundry resources and read/create the required role assignments |

Preview access changes with `-WhatIf`, then run without it. Save the returned **WorkspaceId**; use that ID for reruns or recovery rather than creating another workspace.

**Do not run both workspace scripts.** `Set-HackathonAccess.ps1` calls `Set-HackathonWorkspace.ps1` automatically. Run the latter directly only for Fabric-only setup; it creates the workspace and membership but does not assign Foundry roles.

See the [organizer guide](../docs/organizer/README.md) for all parameters, sign-in requirements and offline tests.

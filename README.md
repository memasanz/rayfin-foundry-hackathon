# Welcome to the Rayfin & Foundry Hackathon

## Overview

Use an AI coding agent to turn the included Northwind procurement spend workbook into an interactive Microsoft Fabric app with Rayfin. Explore spend across business units, categories, and suppliers, and identify illustrative savings opportunities.

Then build a Microsoft Foundry Spend Copilot that answers questions using your Fabric semantic model and connect it to the app. Finally, add a Savings Opportunity Tracker so users can save and update opportunities that only they can read and edit.

The exercises guide you from **Excel data -> Fabric semantic model -> interactive app -> AI assistant -> writeback**, with prompts and checks at each stage.

![Workflow diagram showing an AI coding agent processing the Northwind procurement workbook in Microsoft Fabric, building a Rayfin app, and connecting a Foundry Spend Copilot through a Rayfin Function and Fabric IQ. The flow continues from the Fabric lakehouse and semantic model to the interactive app and AI assistant, then saves opportunities to a Rayfin database. It presents a practical, step-by-step data and app-building workflow.](/docs/hackathon-approach-diagram.png)

![Spend diagnostic app showing the executive overview dashboard and Spend Copilot panel.](docs/images/spend-diagnostic-executive-overview.png)

## Required permissions and licensing

Arrange these **before the hackathon**. Use the same hackathon Microsoft Entra account for Fabric and Foundry. Installing tools or joining the builder group does not assign licenses.

### Licenses and subscriptions

| Requirement | Who needs it | What to check |
|---|---|---|
| **Power BI Pro or Premium Per User (PPU)** | Every participant building semantic models | Required for authoring in the shared workspace, **even on F64 or larger**. A Fabric Free license alone is not enough for this lab. |
| **GitHub Copilot access** | Participants using Copilot | An active plan/seat, such as Pro, Pro+, Business or Enterprise, with agent mode and enough AI credits. Paid access is recommended; Copilot Free has limited usage. Organization policies must allow the required agent features and integrations. |
| **Alternative coding-assistant access** | Participants choosing Cursor or Claude Code instead | Appropriate vendor access and sufficient usage allowance. You need one supported coding assistant, not all three. |
| **Active Microsoft Fabric capacity** | Organizer provides shared capacity | The workspace must run on an active F capacity with the required workloads enabled. Pro/PPU user licenses do not replace Fabric capacity. |
| **Azure subscription and Foundry usage** | Organizer provides shared resources | An active subscription, Foundry project, deployed models, and sufficient quota/budget. Foundry usage is billed separately from coding-assistant access. |
| **Microsoft Entra ID P1 or P2, conditionally** | Users covered by group-based enterprise-app assignment | Required if the tenant assigns the SPA enterprise application to groups. Ordinary builder security-group membership is not the same as enterprise-app assignment. |

**Microsoft 365 Copilot is not GitHub Copilot** and is not required for these exercises. Excel desktop is not required to read the supplied workbook. Confirm any existing Power BI/Copilot entitlements before purchasing additional licenses.

### Required permissions

The organizer adds participants to the builder security group and runs access setup:

| Participant role | Scope | Allows |
|---|---|---|
| Fabric Member | Hackathon workspace | Create lakehouses, notebooks, semantic models and Rayfin apps |
| Foundry User | Shared Foundry account | Create/test agents and use models |
| Cognitive Services OpenAI Contributor | Shared Foundry account | Deploy/manage OpenAI models |
| Foundry Project Manager | Existing hackathon project | Create project-scoped Fabric IQ connections |

Organizers need resource-deployment, Azure role-assignment, Entra group-management and Fabric workspace/capacity permissions. An authorized Entra administrator must grant the required SPA consent. Participants do **not** need subscription Owner, Entra administrator or Fabric tenant-administrator access.

The Fabric administrator must enable the required Rayfin/apps, functions/database and Fabric IQ features in a supported tenant/region. Consent and Foundry roles do not grant Fabric data access. Setup scripts do not purchase or assign licenses.

See the [organizer permission checklist](docs/organizer/README.md#organizer-permissions). Licensing references: [Fabric and Power BI](https://learn.microsoft.com/fabric/enterprise/licenses), [GitHub Copilot plans](https://docs.github.com/en/copilot/get-started/plans), and [Entra group-based app assignment](https://learn.microsoft.com/entra/identity/enterprise-apps/assign-user-or-group-access-portal).

## Let's get started

**Organizers setting up a new environment:** use the [Bicep and PowerShell provisioning guide](docs/organizer/README.md) before participants begin.

1. **[Setup Tooling](docs/setup/README.md)** - Prepare your local, Fabric, and Foundry tools.
2. **[Build our App](docs/build-app/README.md)** - Create a semantic model in Fabric, build the app, and refine a visualization.
3. **[Build a Foundry Agent](docs/foundry-agent/README.md)** - Create and test an agent, then connect it to your Fabric app.
4. **[Update our App](docs/update-app/README.md)** - Add writeback to the app.

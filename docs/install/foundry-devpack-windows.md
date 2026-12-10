# Foundry Dev Pack - Windows

Foundry Dev Pack installs the developer tools for building with Microsoft Foundry. See Microsoft Learn's [Prepare your development environment](https://learn.microsoft.com/en-us/azure/foundry/how-to/develop/install-cli-sdk?tabs=windows%2Cpython%2Cazd-ai) for the official setup instructions. This is separate from the Fabric and Power BI skill installation.

## Before you start

- Install **Visual Studio Code** first if you want the Dev Pack to add the Microsoft Foundry Toolkit extension.
- You need **Windows Package Manager (`winget`)**. If it is unavailable, follow the [official installation guidance](https://learn.microsoft.com/windows/package-manager/winget/#install-winget).
- Use your organization's approved installation process. If installation is blocked, contact the hackathon organizer rather than changing managed settings.

## 1. Install Foundry Dev Pack

Open **PowerShell**, or select **Terminal > New Terminal** in VS Code and use PowerShell. Run:

```powershell
winget install Microsoft.FoundryDevPack
```

Follow the installer prompts and wait for setup to finish. Review any installation or permission prompts before accepting them.

The Dev Pack installs Foundry command-line tools, including Azure CLI (`az`), Azure Developer CLI (`azd`), the Foundry extensions for `azd`, and the **Microsoft Foundry Skill** for coding agents.

It also installs these integrations when their host apps are present:

| Integration | Required app |
|---|---|
| Microsoft Foundry Toolkit | Visual Studio Code |
| Foundry Canvas (preview) | GitHub Copilot App |

The Dev Pack does **not** install VS Code or GitHub Copilot App.

![Successful Foundry Dev Pack installation showing included tools and skill locations](images/foundry-devpack-windows-installed.png)

*Example Windows installation output; versions and integrations may vary.*

The installer places the **Microsoft Foundry Skill** in `%USERPROFILE%\.agents\skills\microsoft-foundry`, and also in `%USERPROFILE%\.claude\skills` when Claude Code is available. Copilot can discover the shared `.agents\skills` location; the skill does not need a separate copy in `.copilot\skills`.

## 2. Reopen VS Code and verify

Save your work, **close all VS Code windows**, and reopen VS Code so it picks up PATH changes. Open the hackathon folder and a new PowerShell terminal.

Check that Azure Developer CLI and its Foundry AI extension are available:

```powershell
azd version
azd ai agent --help
```

You should see the installed `azd` version and Foundry agent command help rather than a command-not-found error. If either command is unavailable, review the installer output and contact the organizer.

In VS Code, look for the **Microsoft Foundry** extension in the Activity Bar or check the Extensions view for **Microsoft Foundry Toolkit**.

Start a **new Copilot chat** and ask:

```text
Can you confirm that the microsoft-foundry skill is available in this session?
Check your available skills and report anything you cannot verify.
Do not install tools, sign in, or create Azure resources.
```

Installation does not sign you in, create Azure resources, or grant access to a Foundry project. Before building, use the Azure subscription and Foundry project provided by the organizer. Git, your application's language runtime, and scenario-specific SDK packages are separate prerequisites.

References: [Foundry Dev Pack announcement](https://devblogs.microsoft.com/foundry/foundry-devpack-announcement/) and [Microsoft Foundry Skill](https://learn.microsoft.com/azure/foundry/how-to/develop/use-microsoft-foundry-skill).

[Back to the hackathon](../../README.md)

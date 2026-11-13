# Installation and Service Startup

This guide covers first-time installation and daily startup for HOYA-AI-Adoption.
Run the commands below in Windows PowerShell.

## 1. First-time installations

### Required software

| Software or access | Purpose |
| --- | --- |
| Node.js 20 or later, including npm | Runs the launcher, backend, and frontend. Download from https://nodejs.org/. |
| Internet access | Downloads dependencies and connects to the selected AI provider. |
| Writable workspace folder | Stores uploaded references, generated documents, and settings. |
| One configured AI provider | Provides document generation: Copilot Bridge, Azure OpenAI, OpenAI, or Claude. |

For Copilot Bridge, install VS Code and GitHub Copilot, sign in with an account
that has Copilot access, and install the bridge as described below. An API key
is not required for the bridge. Other providers require their applicable API
credentials; Azure OpenAI also requires an endpoint and deployment.

### Open the tool folder and verify Node.js

Replace the example folder if the tool is installed elsewhere.

```powershell
Set-Location 'C:\Users\c.a.kumar.aedula\Downloads\AILite'
node --version
npm --version
```

| Command | Purpose |
| --- | --- |
| `Set-Location` | Changes to the tool's root folder. Run subsequent commands there. |
| `node --version` | Verifies that Node.js is available. The version must be 20 or later. |
| `npm --version` | Verifies that npm is available. |

### Install application dependencies

```powershell
npm run install:all
```

Installs dependencies for the root application, backend, and frontend.
Run this during first-time setup or after dependency changes, not on every startup.

### Optional: install Copilot Bridge

Only required when using the Copilot Bridge provider.

```powershell
& '.\tools\vscode-copilot-bridge\Install-Bridge.ps1'
```

This installs the bridge extension for the current Windows user. In VS Code,
open the Command Palette with **Ctrl+Shift+P** and run **Developer: Reload Window**.
Keep VS Code open while using the bridge.

Verify that it responds:

```powershell
Invoke-RestMethod 'http://127.0.0.1:3131/health'
```

### Optional: install ADO report prerequisites

Only required for the application's ADO Reports features.

```powershell
Install-Module Az.Accounts, ImportExcel -Scope CurrentUser
```

| Requirement | Purpose |
| --- | --- |
| Windows PowerShell | Executes report scripts. |
| `Az.Accounts` | Authenticates to Azure for report access. |
| `ImportExcel` | Creates Excel reports without requiring Microsoft Excel. |
| Microsoft Word desktop | Required to create Word deployment and release notes. |
| Azure DevOps and SharePoint permissions | Allows the relevant reports to read project and list data. |

The report authentication settings are in
[ado-config.ps1](tools/ado-reports/ado-config.ps1). Access to one resource does not
automatically grant access to the other.

## 2. Start services

Choose either the Setup Page or manual startup; do not start duplicate instances
with both methods.

### Recommended: use the Setup Page

From the tool folder, run:

```powershell
node launcher.js
```

Alternatively, run:

```powershell
npm run launcher
```

Both commands start the same launcher. You can also double-click
[Start.bat](Start.bat), which opens the Setup Page and runs the launcher.

1. Open **http://localhost:3030**.
2. Click **Start Server** and wait for its running status.
3. Click **Start Client** and wait for its running status.
4. If using Copilot Bridge, keep VS Code open and confirm the bridge is available.
5. Open **http://localhost:5173**.

### Alternative: start services manually

Open two PowerShell terminals. In each, change to the tool folder first.

**Terminal 1 - backend:**

```powershell
Set-Location 'C:\Users\c.a.kumar.aedula\Downloads\AILite'
npm run dev:server
```

**Terminal 2 - frontend:**

```powershell
Set-Location 'C:\Users\c.a.kumar.aedula\Downloads\AILite'
npm run dev:client
```

| Command | Purpose |
| --- | --- |
| `npm run dev:server` | Starts the backend with automatic restart when backend files change. |
| `npm run dev:client` | Starts the frontend development server. |
| `npm start` | Starts the backend without watch mode; not needed in addition to `dev:server`. |

### Default service addresses

| Service | Address |
| --- | --- |
| Setup Page | http://localhost:3030 |
| Backend | http://localhost:8080 |
| Frontend | http://localhost:5173 |
| Copilot Bridge, when used | http://127.0.0.1:3131 |

These ports must be available unless the applicable service configuration is changed.

### Fixing "address already in use" errors

If a service fails to start with an error such as `EADDRINUSE` or
"address already in use," a previous process is still holding that port
(commonly after a terminal was closed instead of stopped with **Ctrl+C**, or
the Setup Page's **Stop** button was not used).

From the tool folder, run:

```powershell
npm run stop:ports
```

This stops any process listening on the default ports (3030, 8080, 5173, and
3131). To target a specific port instead, pass it as an argument:

```powershell
node .\scripts\stop-ports.js 8080
```

After the command reports that the port is free, start the service again.

## 3. Configure the AI provider

On first use, open **LLM Settings** in the app:

1. Choose the provider.
2. Enter the required settings or credentials.
3. Click **Test** and confirm connectivity.
4. Click **Save** and select the active provider.

The application saves provider settings under the selected workspace. Do not share
credential files or commit them to source control.

## 4. Daily-use checklist

1. Start the launcher and use it to start the backend and frontend, or start them manually.
2. Make sure the configured AI provider is accessible.
3. Open **http://localhost:5173**.
4. Create or open a project and feature.
5. Upload and select reference files, choose a document type, and click **Generate**.

Use the Setup Page's **Stop** controls for services it started. For manually
started services, press **Ctrl+C** in their respective terminals.

## 5. Optional developer commands

Run these from the tool folder when validating code changes, not for normal startup.

| Command | Purpose |
| --- | --- |
| `npm run build` | Type-checks and builds the frontend. |
| `npm --prefix server run typecheck` | Checks backend TypeScript without generating files. |
| `npm --prefix client run typecheck` | Checks frontend TypeScript without generating files. |

For additional setup details, see [SETUP.md](SETUP.md).

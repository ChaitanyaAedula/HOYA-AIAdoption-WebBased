# HOYA-AI-Adoption — Installation, Setup and User Guide

One guide for everything: installing the prerequisites from scratch, starting the services,
configuring the AI provider, and using the tool from the **front end** (the browser app) and the
**back end** (the server API and the PowerShell scripts).

> **What the tool does, in one line:** generate design documents (technical design, design reviews, unit
> test cases, WRICEF inventory) from your reference files and a plain-English brief, **and** produce Azure
> DevOps / SharePoint reports (Daily Status, Test Report, Release Notes, Deployment Notes,
> CAR Report) and AI analyses (RFP Requirements, Business Requirement, Defects).

## Contents

1. [How the pieces fit together](#1-how-the-pieces-fit-together)
2. [Prerequisites (from scratch)](#2-prerequisites-from-scratch)
3. [Get the code and install](#3-get-the-code-and-install)
4. [Start the services](#4-start-the-services)
5. [Configure the AI provider](#5-configure-the-ai-provider)
6. [Configure the reports and analyzers (back end)](#6-configure-the-reports-and-analyzers-back-end)
7. [Using the front end](#7-using-the-front-end)
8. [Using the back end](#8-using-the-back-end)
9. [Where your files live](#9-where-your-files-live)
10. [Tips for great output](#10-tips-for-great-output)
11. [Daily-use checklist](#11-daily-use-checklist)
12. [Troubleshooting and FAQ](#12-troubleshooting-and-faq)

---

## 1. How the pieces fit together

```mermaid
flowchart LR
    U[You in the browser] --> C["Frontend<br/>React UI :5173"]
    C -->|API calls| S["Backend<br/>Express API :8080"]
    S -->|prompt + references| LLM{{"AI provider<br/>Copilot Bridge / Azure OpenAI / Claude / OpenAI"}}
    S -->|runs pwsh.exe| P["server/scripts/<br/>PowerShell reports + analyzers"]
    P -->|reads| ADO[(Azure DevOps)]
    P -->|reads| SP[(SharePoint list)]
    P -->|AI analyzers| B["Copilot Bridge :3131<br/>(VS Code extension)"]
    S -->|writes| W["output/projects/<br/>generated documents"]
    P -->|writes| O["output/<br/>Excel, Word, Markdown"]
    L["Setup Page :3030<br/>launcher.js"] -.starts / stops.-> S
    L -.starts / stops.-> C
```

| Piece | Port | What it is |
|---|---|---|
| **Setup Page** (`launcher.js`) | 3030 | Control panel: start/stop the server and client, install the Copilot Bridge. |
| **Frontend** (`client/`) | 5173 | The React app you use. |
| **Backend** (`server/`) | 8080 | Express API: prompt assembly, AI calls, file writes, live streaming, and it runs the PowerShell scripts in `server/scripts/`. |
| **Copilot Bridge** (`tools/vscode-copilot-bridge/`) | 3131 | Optional VS Code extension that exposes your GitHub Copilot as a local API. Only runs while VS Code is open. |

Repository layout (shown here as `HOYA-AI-Adoption/`, the folder name used in the setup steps):

```
HOYA-AI-Adoption/
├── Start.bat, launcher.js    start here: opens the Setup Page
├── package.json              root npm scripts (install:all, launcher, dev:server, dev:client, ...)
├── client/                   React/Vite frontend, the app you use
├── server/                   Express backend
│   ├── src/                  API routes and libraries
│   ├── prompts/              document-type prompts (lowercase file names)
│   └── scripts/              PowerShell the backend runs for reports and analyzers
├── config/           ado-settings.psd1 (Organization, Project) and one settings file per report (deployment, car-report, daily-status, test-report) (read first)
│       ├── reports/          auto-deployment-note, auto-release-note, daily-status, car-report-helper, test-report
│       ├── analyzers/        business-req-analyzer (+ prompt), defect-analyser
│       └── stop-ports.js     frees the default ports when a service is stuck
├── tools/                    helper tools
│   └── vscode-copilot-bridge/   the Copilot Bridge extension (install it before using the AI analyzers)
└── output/                   everything the tool generates (git-ignored)
    ├── projects/             generated documents (the default workspace)
    ├── reports/              Excel, Word and the daily-status snapshot
    └── analyzers/            analyzer results
```

Folders are listed as client, server, tools, output. Source files and folders under them are lowercase; generated reports and analyses use PascalCase names, while generated documents match their lowercase prompt filenames.

---

## 2. Prerequisites (from scratch)

### What you need

| # | Requirement | Needed for | Check with |
|---|---|---|---|
| 1 | **Windows 10/11** | The whole tool. Report and analyzer scripts open Windows (WPF) dialogs and use Word, so they are Windows-only. Document generation alone also works on macOS/Linux. | — |
| 2 | **Node.js 20 or later** (includes npm) | Launcher, backend, frontend | `node --version` |
| 3 | **PowerShell 7** (`pwsh`) | Reports and analyzers. The backend starts them with `pwsh.exe`; Windows PowerShell 5.1 is not enough. | `pwsh --version` |
| 4 | **Git** (optional) | Cloning the repository. You can copy the folder instead. | `git --version` |
| 5 | **VS Code + GitHub Copilot subscription** | The recommended AI provider (Copilot Bridge). Also needed by the two AI analyzers. | `code --version` |
| 6 | **An API key** (Azure OpenAI, Anthropic or OpenAI) | Only if you do not use the Copilot Bridge for document generation | — |
| 7 | PowerShell modules **Az.Accounts** and **ImportExcel** | Reports that sign in to Azure and write Excel | `Get-Module -ListAvailable Az.Accounts, ImportExcel` |
| 8 | **Microsoft Word (desktop)** | Only the Word notes (Release Notes and Deployment Notes) | — |
| 9 | **Azure DevOps and SharePoint access** | Reports. Access to one does not grant access to the other. | — |
| 10 | Internet access | Downloading packages and reaching your AI provider, Azure DevOps and SharePoint | — |

If you only want to generate documents, you need items 1–2 and an AI provider (5 or 6). Items 3, 7, 8 and 9
are for the reports and analyzers.

### Install them

Open **Windows PowerShell** (or Terminal) and run whichever are missing. `winget` ships with current
Windows 10/11; otherwise use the download pages instead.

```powershell
winget install OpenJS.NodeJS.LTS          # Node.js (https://nodejs.org)
winget install Microsoft.PowerShell       # PowerShell 7 (https://aka.ms/powershell)
winget install Git.Git                    # optional
winget install Microsoft.VisualStudioCode # for the Copilot Bridge
```

Close and reopen the terminal afterwards so the new tools are on `PATH`, then confirm:

```powershell
node --version     # v20 or later
npm --version
pwsh --version     # 7.x
```

> **If this fails:** "is not recognized" means the tool is not installed or the terminal was not reopened.
> Reopen the terminal and retry; if still missing, install it from its download page (`winget` may be
> unavailable). Details: [section 12](#12-troubleshooting-and-faq).

Install the PowerShell modules from **PowerShell 7** (`pwsh`), once per user:

```powershell
pwsh -NoProfile -Command "Install-Module Az.Accounts, ImportExcel -Scope CurrentUser"
```

Accept the prompt to trust the PowerShell Gallery if asked.

> **If this fails:** run `pwsh -NoProfile -Command "Set-PSRepository PSGallery -InstallationPolicy Trusted"`
> and install again. Behind a proxy or firewall, ask IT to allow `powershellgallery.com`. If a report later says
> the module is not found, you installed it from Windows PowerShell 5.1; run the command from `pwsh`.

For the Copilot Bridge: open VS Code, install the **GitHub Copilot** extension, and sign in with an
account that has Copilot access.

### Azure sign-in (Az.Accounts)

The reports use your Azure sign-in for **Azure DevOps** (`ado-config.ps1`) and for **SharePoint**
(Microsoft Graph, see below). There are no stored keys or passwords.

```powershell
# Check the module and any existing session (run in PowerShell 7)
pwsh -NoProfile -Command "Get-Module -ListAvailable Az.Accounts | Select-Object Name, Version"
pwsh -NoProfile -Command "Get-AzContext"

# Sign in manually (optional: the reports do this for you when no session exists)
pwsh -NoProfile -Command "Connect-AzAccount"

# Sign in to a specific tenant (the tenant that owns your Azure DevOps / SharePoint)
pwsh -NoProfile -Command "Connect-AzAccount -Tenant '<tenant-id-or-domain>'"

# Update the module if sign-in or token errors appear
pwsh -NoProfile -Command "Update-Module Az.Accounts -Scope CurrentUser"
```

How it behaves:
- If `Get-AzContext` returns nothing, the report opens a sign-in window on the machine running the backend.
  After that the session is cached, so later reports reuse it.
- Sign in with the work account that has access to the Azure DevOps organization. An Azure subscription is
  **not** required; if the sign-in says "no subscriptions found", the sign-in still works for Azure DevOps.
- To sign out, or to switch to a different account (for example after a wrong-account or "TF400813 /
  not authorized" error), disconnect and clear the cache, then run the report again so it asks you to sign in:

```powershell
pwsh -NoProfile -Command "Disconnect-AzAccount"        # sign out of the current account
pwsh -NoProfile -Command "Clear-AzContext -Force"       # remove all cached accounts and tokens
pwsh -NoProfile -Command "Get-AzContext"                # should now return nothing
```

### Excel output (ImportExcel)

Reports write `.xlsx` files with the **ImportExcel** module. Excel itself does **not** need to be installed.

```powershell
pwsh -NoProfile -Command "Install-Module ImportExcel -Scope CurrentUser"
pwsh -NoProfile -Command "Get-Module -ListAvailable ImportExcel | Select-Object Name, Version"
pwsh -NoProfile -Command "Update-Module ImportExcel -Scope CurrentUser"
```

- Close the generated workbook in Excel before generating the same report again, or the file is locked.
- Where it is supported, `-ReportFormat Csv` avoids the module entirely.
- The Test Report's suite dropdown (cell `B3`) is formula-driven. Excel recalculates it on opening; if you
  open the file in a viewer that does not recalculate formulas, you will see stale or empty values.

### SharePoint through Microsoft Graph

**Release Notes** and **Deployment Notes** read a SharePoint list. By default (`Api = 'Graph'` in
`deployment-settings.psd1`) they call Microsoft Graph with the same Azure sign-in, so no separate app
registration or client secret is needed.

```powershell
# Confirm you can get a Graph token for the tenant that owns the SharePoint site
pwsh -NoProfile -Command "Connect-AzAccount -Tenant '<sharepoint-tenant-id>'; Get-AzAccessToken -ResourceUrl 'https://graph.microsoft.com' -TenantId '<sharepoint-tenant-id>' | Select-Object ExpiresOn"

# Run a report against the REST API instead of Graph (if Graph is blocked for your account)
pwsh -NoProfile -STA -ExecutionPolicy Bypass -File .\server\scripts\reports\auto-deployment-note.ps1 -SharePointApi SharePointRest
```

Set these in `server/scripts/config/deployment-settings.psd1`:
- `SharePoint.SiteUrl`: the site, for example `https://<tenant>.sharepoint.com/sites/<site>`.
- `SharePoint.ListName`: the list that holds the changesets.
- `SharePoint.TenantId`: the tenant that owns the site. If this differs from your Azure DevOps tenant, you
  are asked to sign in to that tenant the first time.
- `SharePoint.Api`: `Graph` (default) or `SharePointRest`. `SharePointRest` requests a token for the
  SharePoint host instead of Graph.

Your account needs at least read access to the SharePoint site and list. If your organization requires
admin consent for Graph access, ask your Microsoft 365 admin to approve it. Access to Azure DevOps does not
grant SharePoint access, so a SharePoint failure in Release Notes only logs a warning.

---

## 3. Get the code and install

```powershell
git clone https://github.com/ChaitanyaAedula/AILite.git HOYA-AI-Adoption
Set-Location .\HOYA-AI-Adoption
npm run install:all
```

The GitHub repository is still named **AILite**; the final argument to `git clone` gives the local folder
the clearer **HOYA-AI-Adoption** name used throughout this guide.

If you received the folder as a copy or ZIP, skip the clone and `Set-Location` into it. Every command in
this guide runs from this root folder.

`npm run install:all` installs the root, `server/` and `client/` dependencies. Run it on first setup and
after dependency changes, not on every start.

> **If this fails:** check `node --version` is 20 or later. Delete the `node_modules` folder of the part that
> failed (root, `server\` or `client\`) and run `npm run install:all` again. For network errors, retry on a
> stable connection, or set a proxy with `npm config set proxy <url>`. If `git clone` is refused, check you have
> access to the repository, or copy the folder instead.

---

## 4. Start the services

Choose **one** method; do not start duplicate instances.

### Option A — Setup Page (recommended)

Double-click **`Start.bat`**, or run:

```powershell
node launcher.js        # same as: npm run launcher
```

Open **http://localhost:3030**, then:

1. **Start Server** — backend on `:8080`. Wait for the green **Running** badge and the PID chip.
2. **Start Client** — frontend on `:5173`.
3. *(Recommended)* **Install Copilot Bridge** — runs the installer. Then open VS Code and use
   **Ctrl+Shift+P → Developer: Reload Window**. Look for **AI Bridge** with an OK mark in the status bar.
4. Click **Open App →**, or browse to **http://localhost:5173**.

Once both services are up you may close the Setup Page; the app keeps working. Use its **Stop** buttons for
services it started and **Logs** on a service card to see errors.

> **If a service does not start:** open **Logs** on its card and read the first error. "Address already in
> use" means a port is taken: run `npm run stop:ports`, then **Start** again. A missing-module error means
> step 3 did not finish: run `npm run install:all`.

### Option B — Manual

Two terminals, both at the repository root:

```powershell
npm run dev:server     # terminal 1: backend :8080, restarts on file changes
npm run dev:client     # terminal 2: frontend :5173
```

`npm start` runs the backend without watch mode; you do not need it in addition to `dev:server`.
Stop either with **Ctrl+C**.

### Install the Copilot Bridge manually (optional)

```powershell
& '.\tools\vscode-copilot-bridge\install-bridge.ps1'
```

Reload VS Code, keep it open, and verify:

```powershell
Invoke-RestMethod 'http://127.0.0.1:3131/health'
```

### Default addresses

| Service | Address |
|---|---|
| Setup Page | http://localhost:3030 |
| Frontend (the app) | http://localhost:5173 |
| Backend | http://localhost:8080 |
| Copilot Bridge | http://127.0.0.1:3131 |

> **Port clash:** these ports must be free. If another app (for example the original "AI First Delivery") is
> already on 8080 or 5173, stop it first, or the browser will show that app instead. You are in the right
> app when the sidebar says **HOYA-AI-Adoption**. After switching, hard-refresh with **Ctrl+Shift+R**.

### "Address already in use" (`EADDRINUSE`)

A previous process still holds the port (usually a terminal closed instead of stopped).

```powershell
npm run stop:ports                    # frees 3030, 8080, 5173 and 3131
node .\server\scripts\stop-ports.js 8080     # or just one port
```

---

## 5. Configure the AI provider

Open **LLM Settings** in the app. Pick a provider, fill its fields, click **Test**, then **Save**, and set
the active provider at the top. Saving writes `{workspace}\.env` for you — you do not edit it by hand. No
restart is needed. The top-bar pill shows **Server online** when the backend is reachable.

| Provider | What you need | Notes |
|---|---|---|
| **Copilot Bridge** ⭐ | VS Code open, Copilot subscription, bridge installed (`:3131`) | Recommended. No API key. Pick a model Copilot exposes. |
| **GitHub Copilot** | GitHub Copilot access (token detected from `gh auth`) | Direct API; often restricted, so prefer the bridge. |
| **Azure OpenAI** | Endpoint, deployment, API key | Good for enterprise use. |
| **Claude (Anthropic)** | `ANTHROPIC_API_KEY` | Large context. |
| **OpenAI** | `OPENAI_API_KEY` | GPT-4o and similar. |

The **Default LLM model** you set here is also used by the AI analyzers (see section 7.4).

All keys are documented in [.env.example](./.env.example):

| Key | Purpose |
|---|---|
| `LLM_PROVIDER` | Active provider: `copilot-bridge`, `github-copilot`, `azure-openai`, `claude` or `openai` |
| `COPILOT_BRIDGE_URL`, `COPILOT_BRIDGE_MODEL_FAMILY` | Bridge address and default model |
| `AZURE_OPENAI_ENDPOINT`, `_DEPLOYMENT`, `_API_VERSION`, `_MAX_TOKENS`, `_API_KEY` | Azure OpenAI |
| `ANTHROPIC_MODEL`, `_MAX_TOKENS`, `_API_KEY` | Claude |
| `OPENAI_MODEL`, `_MAX_TOKENS`, `_API_KEY` | OpenAI |
| `PORT` | Backend port (default 8080) |
| `PROJECTS_ROOT` | Workspace folder (default `output/projects/`) |

Do not share credential files or commit them to source control.

---

## 6. Configure the reports and analyzers (back end)

You can skip this section if you only generate documents. The reports and analyzers read two small config
files in `server/scripts/config/`.

### 6.1 `ado-config.ps1` — Azure DevOps sign-in

Lives in `server/scripts/reports/`. The organization and project come from `server/scripts/config/ado-settings.psd1`.

Sets `$Organization` and `$Project`, signs in with `Connect-AzAccount` (a sign-in window opens on the first
run if you have no Azure session), and builds the authorization headers. Edit the two values if your
organization or project differs. It contains no secrets: the token comes from your Azure sign-in.

### 6.2 `deployment-settings.psd1` — defaults for the Deployment and Release notes

A plain-text settings file used by **auto-deployment-note.ps1** and **auto-release-note.ps1**. Edit it
whenever a value changes; no code change is needed. A command-line parameter always overrides the file. If
the file or a required key is missing, the script stops with a message naming it.

| Section | What it holds |
|---|---|
| `SharePoint` | `SiteUrl`, `ListName`, `TenantId` (tenant that owns the site), `Api` (`Graph` or `SharePointRest`) |
| `Columns` | List columns shared by both notes: `Changeset`, `KnownIssues`, `Prerequisites` |
| `Common` | `DevBranchName`, `MaxSourceSearch`, `ReportFormat` (`Excel` or `Csv`) |
| `Environments` | Each environment's `Url` and its `Aliases` (alternate spellings found in SharePoint) |
| `Deployment` | `TimeZoneId`, `NoteTitle`, `AdoIdFields`, `AdoIdPattern`, its own `Columns` (CreatedOn, MergeDate, DeploymentStatus, DeploymentPlannedIn, MainBranchChangeset, Workstream, FDDNumber, MergeStatus) and the `Wording` replacements |
| `Release` | `TimeZoneId`, `NoteTitle`, `RunLookupCount` |

Notes:
- The two notes use different time zones on purpose (Deployment: India Standard Time; Release: Singapore
  Standard Time).
- `Wording` entries must match text inside `auto-release-note.ps1` exactly; auto-deployment-note.ps1 stops
  with an error if one no longer matches.

The Settings page's **Connected systems** panel shows the ADO organization and project (from
`ado-config.ps1`) and the SharePoint site and list (from `deployment-settings.psd1`), read-only.

### 6.3 `car-report-settings.psd1` — settings for the CAR Report Helper

A separate settings file used only by **car-report-helper.ps1**. To reuse the report for another project,
change only this file; each setting has its purpose written on its right. `-BranchPath` on the command line
overrides the file; a missing file or key stops the script with a message naming it.

| Section | What it holds |
|---|---|
| `BranchPath` | The TFVC branch whose models and objects are scanned |
| `Pbi` | Which PBIs are linked to objects: `WorkItemType`, `ExcludedStates`, `FilterField` and `FilterValue` (use an empty `FilterField` for no filter), `WaveField` (the custom field holding the FUT wave; empty to leave that column blank), `MatchField` (the field whose text must contain the FDS ID, e.g. `System.Title` or `System.Tags`) and `Fields` (the fields fetched; the filter, wave and match fields are added automatically) |
| `FdsId` | How an FDS ID is worked out from a check-in comment: `DataMigration` (`Name` and `Pattern`), `Aliases` (tokens such as `O2C`, `OTC`, `0TC`, `02C` that become `O2C` or `O2C_<nn>`), `Special` (a pattern that maps to a fixed result), `IgnoredPrefixes`, `GenericPattern` (a regex with `prefix` and `number` groups) and `Fallback` |

The report's Excel columns are not settings, because they are the layout people read.

### 6.4 `daily-status-settings.psd1` — settings for the Daily Status page

A separate settings file used only by **daily-status.ps1**. Every setting has its purpose written on its right in the file.
`-AsOfDate` on the command line overrides the "today" the file's time zone would give; a missing file or key
stops the script with a message naming it.

| Setting | What it holds |
|---|---|
| `TimeZoneId` | The time zone that decides what "today" is |
| `NonWorkingDays` | Days that do not count when counting weekdays (default Saturday and Sunday) |
| `FdsKeyMarker` | The text in a PBI title (default `FDS_`) after which the FDS key follows |
| `Queries` | The Id and Name of the three saved queries: `tds`, `build` and `design` |
| `Tasks` | For each of the eight tasks (`handover`, `design`, `document`, `review`, `build`, `code`, `codeReview`, `functional`): the query it is in (`Source`) and the title `Prefix` that finds it |
| `Fields` | The names of the project's 14 custom Azure DevOps fields the report reads |

The sheet layout, column labels, formulas and the status labels (`Delayed`, `On Track`, `Needs data`) are not
settings, because the Daily Status page reads them by exact name.

### 6.4a `deployment-status-settings.psd1` — settings for the Deployment Status page

A separate settings file used only by **deployment-status.ps1**. Every setting has its purpose written on its right in the file.

| Setting | What it holds |
|---|---|
| `Branches` | The TFVC paths of `Dev`, `Main` (shown as FUT) and `SIT` |
| `Fields` | The Azure DevOps fields read for Root Cause, Build Status (PBI), Created and Closed date |
| `TargetTypes` | The work item types reported (PBI and Bug); a Task is followed up to its parent of one of these types |
| `IgnoredTypes` | Linked types that are skipped (Code Review Request and Response) |
| `MaxParentLevels` | How many parent levels are followed from a Task |
| `TimeZoneId` | The time zone of the Created and Closed dates (Singapore) |
| `NotDeployedText` | The text shown when a changeset has no Main or SIT match |
| `PageSize`, `MaxChangesPerChangeset` | Paging limits for the Azure DevOps calls |

The script keeps the details of each changeset in `output/reports/DeploymentStatus.changes-cache.json` so later
refreshes only read new changesets. Delete that file to force a full re-read.

### 6.5 `test-report-settings.psd1` — settings for the Test Report

A separate settings file used only by **test-report.ps1**. Every setting has its purpose written on its right in the file. A
missing file or key, an empty required value, or invalid or duplicate sheet names stop the script with a message
naming the problem.

| Setting | What it holds |
|---|---|
| `TimeZoneId` | The time zone for target and execution dates and for "today" |
| `TargetDateFieldName` | The display name of the test case's planned-date field (must match exactly one field) |
| `CycleSuitePrefix`, `CycleSuiteNamePattern` | The prefix removed from a cycle suite's name to make its label, and an optional filter on which suites are cycles |
| `DefaultCycleLabel` | The cycle selected by default in the E2E Progress View |
| `UnassignedLabel`, `UnnamedSuiteLabel` | Fallback text for a missing area path, E2E process or suite name |
| `Statuses` | Which Azure DevOps outcomes count as Passed, Failed, Blocked, Not Applicable, and as executed (`OtherExecuted`) |
| `Sheets`, `Titles` | The worksheet names and the headings of the progress sheets |
| `OutputFilePrefix` | The start of the output file name |

The test plan itself is chosen in a window on every run, and the metric column names, report structure and
Excel formulas are not settings.

### 6.6 Other places a value lives

- Nothing else needs editing for the Release, Deployment, CAR, Daily Status and Test reports; each has its own
  settings file above. The two analyzers still keep their defaults inside the scripts.

---

## 7. Using the front end

Open **http://localhost:5173**. The left menu has: **Dashboard**, **Daily Status**, **Analyzers**,
**Reports**, **LLM Settings** and **Settings**.

### 7.1 Generate a document (Dashboard → project → feature)

1. **Create a project.** On the **Dashboard**, use **New project** (name, optional description). A project is a
   folder that groups related work. Click **Open** on its card.
2. **Create a feature.** Inside the project, use **New feature**, for example `credit-limit`. A feature is the
   unit you generate documents for. Open it to reach the **Feature Workspace**.
3. **Upload reference files.** Add one or more files: `.txt`, `.md`, `.json`, `.csv`, `.yaml`, and Office files
   `.docx`, `.xlsx`, `.pptx` (text is extracted automatically). They land in the feature's `input/` folder and
   appear in a checklist. **Tick the ones** the model should use.
4. **Write the context note.** In the **Context window**, describe what you want: scope, audience, platform
   (for example "D365 F&O, X++"), points that must be covered, and anything the files do not say. This is the
   biggest lever on output quality.
5. **Pick the document type:**

   | Type | Produces | File |
   |---|---|---|
   | WRICEF Inventory Generator | Inventory of Workflows, Reports, Interfaces, Conversions, Enhancements and Forms | `wricef.md` |
   | Functional Design Document Review | Evidence-based findings and recommendations | `fdd-review.md` |
   | Technical Design Document | The technical design | `tdd.md` |
   | Technical Design Document Review | Evidence-based findings and recommendations | `tdd-review.md` |
   | Technical Unit Test Case Document | Unit-level technical test cases with steps, expected results and assertions | `tut-case.md` |
   | Functional Unit Test Case Document | Unit-level functional test cases with steps, expected results and assertions | `fut-case.md` |

   Choose the **runner and model** (defaults to your saved provider).
6. **Generate.** The terminal panel streams the document as it is written. When it finishes you see a token
   counter (input, output, total) and the new file under **Artifacts** and in the generations table (runner,
   tokens, time).
7. **Review, edit, save.** **Open** an artifact to see rendered Markdown (including Mermaid diagrams). Toggle
   **Edit**, change the text, and **Save**; it writes straight back to disk. Re-generate any time; each run is
   logged.

### 7.2 Daily Status

**Daily Status** shows four worksheets built from Azure DevOps queries: **TDS Tracker**, **Build Tracker**,
**Status** and **Mini Status**.

1. Select **Refresh** when you need current data. A sign-in window may open the first time.
2. Rows are hidden until you filter: pick a field and values, choose **All values**, or type a search.
   Filters are independent per tab, kept when you switch tabs and after a refresh. Values within one field
   combine with OR; different fields and the search combine with AND. **Clear selection** clears only the
   current field.
3. **Hide filters** folds the controls away; **Expand worksheet** uses the whole content area (exit with
   **Exit expanded view** or Esc). The sidebar stays open when you enter this page; use the arrow at the top
   left to collapse or reopen it.
4. A failed or stopped refresh keeps the previous data. No Excel or ImportExcel is needed for this page.

### 7.2a Deployment Status

**Reports → Deployment Status → Open** shows where each Dev changeset has been deployed, in the same full-screen
layout as Daily Status. Each row is one Dev → Main (FUT) → SIT path for one work item; a changeset is repeated,
never combined. A Task is shown as its parent PBI or Bug. A missing Main or SIT changeset shows **Not deployed**.

1. Select **Refresh** to read Azure DevOps (about 2 minutes the first time, faster afterwards). A failed or stopped
   refresh keeps the previous data.
2. Rows are hidden until you filter. The page opens with **Work Item Type = Bug** selected; remove that chip to see PBIs.
3. **Deployment** is a single-choice dropdown:
   - **Show all**: every row.
   - **Pending for FUT deployment**: rows with no Main changeset, whatever the Bug state.
   - **Pending for SIT deployment**: rows with no SIT changeset; Bugs appear only when their State is **Done** or **Ready for SIT deployment**, PBIs in any state.
4. The other filters work per field. Text columns offer text matches; **Created Date** and **Closed Date** offer date
   options (Less than, Greater than, Equal to, Between, Is empty, Last 7 days, This month and more, in Singapore time).
5. **Hide filters** and **Expand worksheet** behave as in Daily Status.

### 7.3 Reports

**Reports** pulls data from Azure DevOps and SharePoint into Excel and Word. Each card has a **Generate**
button; progress streams into the terminal panel, and finished files appear under **Generated reports** with
a **Download** link.

| **Report** | What it makes | Output file (in `output/reports/`; names are PascalCase) |
|---|---|---|
| **Test Report** | Overall, area-wise and end-to-end test progress. Opens a window to pick a test plan (required). | `TestReport_<timestamp>.xlsx` |
| **Release Notes** | Pipeline runs and linked changes (Excel) plus release notes (Word). Opens a window: pick a pipeline, then one or more of its recent successful runs. Adds Known issues and Prerequisites from SharePoint. | `<Pipeline>_<timestamp>.xlsx`, `<Pipeline>_RelNotes_<timestamp>.docx` |
| **Deployment Notes** | Planned changes and check-in authors (Excel) plus deployment notes (Word), driven by the SharePoint changeset list. | `DeploymentNotes_<timestamp>.xlsx`, `DeploymentNotes_<timestamp>.docx` |
| **CAR Report Helper** | Object authors, projects, PBI owners, area paths and FUT waves. | `D365FOObjectFirstCheckin_<timestamp>.xlsx` |

In the **Release Notes** window, select a pipeline first. The run list is deliberately cleared for each
new pipeline selection and reloads only that pipeline's recent successful runs; wait for the loading
caption to finish before selecting runs. Click **Generate** only after selecting one or more runs; otherwise
the window keeps open and asks you to select at least one successful run.
Use **Cancel** or press **Escape** to close the window without generating a report. If loading fails, the
window shows the pipeline-specific error and stays open so you can select another pipeline or retry.

How **Deployment Notes** chooses what to include: a SharePoint list item is included only when it has a
**MergeDate**, a **Deployment Planned In** value, valid **ChangesetNumber** and **MainBranchchangeset**
values, and **DeploymentStatus** is not ticked. Items that fail a check are skipped with a warning. If nothing
qualifies, the run finishes without a report.

Things to know:
- Windows open **on the machine running the backend** (sign-in, pipeline picker, test-plan picker). Use the
  tool on the same machine, or watch for a window behind your browser.
- The Word notes need Microsoft Word installed.
- Release Notes ends with the Word note; a SharePoint lookup failure only logs a warning.

### 7.4 Analyzers

**Analyzers** runs three AI-assisted analyses. They send data to the Copilot Bridge, so keep VS Code open with
the bridge running. The model is the **Default LLM model** from LLM Settings, or `gpt-4o` if none is set.

| Analyzer | What it does | Output (in `output/analyzers/`) |
|---|---|---|
| **RFP Requirement Analyzer** (first card) | Downloads a sample Excel workbook, then accepts your completed RFP Requirement Document (`.xlsx` only, maximum 10 MB). Reviews D365 F&O fit/gap and WRICEF using the bundled RFP prompt. No Azure DevOps sign-in, PowerShell or desktop Excel needed to generate. | `<original>_<run-id>_SA_Analysis.xlsx` |
| **Business Requirement Analyzer** | Opens a searchable list of Business Requirement work items (ID, title, area path, `GAP_ADF`). The chosen item and its parent are analyzed for fit/gap, best workaround, whether customization is needed (by WRICEF type), complexity, and effect on standard D365 behavior. A confirmation dialog appears before anything is sent. Does not change Azure DevOps. | `BusinessReqAnalysis_<id>_<Title>_<timestamp>.md` |
| **Defect Analyzer** | Scans FUT/SIT defects and builds a workbook with dashboards, charts and pivot tables; the AI assigns short generic Patterns per phase. | `DefectBugAnalysis_<Category>_<timestamp>.xlsx` |

Click **Generate** on a card, follow the terminal panel, then download the file from **Generated analyses**. The
**Generations** table records each run's model and token use. The Markdown output keeps its tables; paste them into Excel or use
Excel's *Data > Get Data > From File > From Markdown*.

**RFP workbook workflow**

1. On the first analyzer card, click **Download sample Excel**, save it locally and fill the input columns from row 3:
   Req #, Workstream, Requirement, Response S/C/D/T/N, Comments, Response After Peer Review S/C/D/T/N, Comments After Review.
   The review response/comments may be blank. Keep the two header rows; use unique requirement IDs.
2. Click **Generate** to open the browser's file picker. Select the saved `.xlsx`.
3. Check the selected filename and data-sharing notice, then click **OK - Analyse workbook**. This sends requirement
   data to the configured Copilot Bridge and its provider. Cancel sends nothing.
4. Follow progress, then download the analysed Excel from **Generated analyses**. It preserves the input and Key sheet,
   writes H-AB, and adds live totals, a **WRICEF Summary** with an **OK** check, and **RFP Analysis Notes**.
   The uploaded original is not saved or overwritten. Generated workbooks remain in `output/analyzers/` until removed.

To limit AI usage, code handles workbook reading/writing, header validation, output routing checks, all fifteen count
columns, formatting, formulas and summary checks. AI only performs semantic fit/gap and sizing in batches of up to
eight rows (also bounded by input size); T rows needing only product names use a shorter extraction prompt. T rows
with an existing ISV value or no commentary use no AI. The prompt's version history and code-only formatting
instructions are excluded from AI requests. A compact analysis/rulebook execution brief is sent instead of the full
reference prompt; each request payload is bounded to 12,000 characters, and oversized individual requirements are
rejected before an AI call with guidance to split or shorten them. This avoids provider context-limit errors like
"Message exceeds token limit" while retaining the fit-gap, classification, sizing, security and NFR decision rules.
There are no automatic retries or background AI calls before confirmation. Token usage in **Generations** is estimated.
AI judgments still need solution-architect review; this is not a zero-AI or guaranteed-low-token process.

The supplied prompt lives in `server/prompts/d365-fo-rfp-requirement-analyzer.md`; the downloadable sample is
`server/templates/RFP_Requirements_Sample.xlsx`. Both ship with the application.
The RFP upload uses `POST /api/analyzers/run` with `analyzerId: "rfp-requirement-analyzer"` and
`file: { filename, content }` (base64). The sample is served by `GET /api/analyzers/rfp/sample`.
Run its workbook/API tests with `npm --prefix server run test:rfp` (simulated AI, no provider calls).

### 7.5 LLM Settings and Settings

- **LLM Settings** — choose and test the AI provider (section 5).
- **Settings → Appearance → Theme** — choose the current classic light theme or another light or dark palette.
  Dark options include the original Dark-first, Teal, Ocean Blue, Emerald, Warm Amber and Rose. The app updates immediately and
  remembers your choice in this browser.
- **Settings** — the **Projects folder** (the workspace for generated documents; leave blank for the server
  default, or use **Use default**), stored per browser and sent with each request; and the read-only
  **Connected systems** panel.

---

## 8. Using the back end

### 8.1 Run the scripts directly

You do not need the browser to run a report. From the repository root, in **PowerShell 7**:

```powershell
pwsh -NoProfile -STA -ExecutionPolicy Bypass -File .\server\scripts\reports\auto-deployment-note.ps1
```

Replace the script path for the others. Output goes to the same `output/` folders and the console shows
`[Progress: n%]` lines.

| Script | Useful parameters |
|---|---|
| `reports\auto-deployment-note.ps1` | `-ReportFormat Excel\|Csv`, `-SkipWordNote`, `-ReportDate`, `-PlannedDeploymentDate`, `-DeploymentVersion`, `-PreparedBy`, `-Environment`, `-TimeZoneId`, `-SharePointApi Graph\|SharePointRest`, `-EnvironmentUrls @{}`, `-KnownIssues`, `-DataMigration` |
| `reports\auto-release-note.ps1` | `-ReportFormat`, `-PipelineNames`, `-RunLookupCount`, `-SkipSharePointLookup`, `-PreparedBy`, `-EnvironmentUrls @{}`, `-KnownIssues`, `-DataMigration` |
| `reports\daily-status.ps1` | `-AsOfDate`, `-OutputPath`, `-SourceDataPath` (offline verification) |
| `reports\car-report-helper.ps1` | `-BranchPath`, `-OutputPath` |
| `reports\test-report.ps1` | prompts for the test plan |
| `analyzers\business-req-analyzer.ps1` | `-BridgeUrl` (must be local), `-Model` |
| `analyzers\defect-analyser.ps1` | `-WorkItemType`, `-RootCauseCategoryFilter`, `-SkipChangesetLookup`, `-IncludeHotspotObjects`, `-SkipClassification`, `-BridgeUrl`, `-Model`, `-MaxBugsPerBatch` |

Any parameter in the table above that has a value in `deployment-settings.psd1` (or `-BranchPath` in
`car-report-settings.psd1`, `daily-status-settings.psd1` or `test-report-settings.psd1` for those reports) takes the file's value unless
you pass it. The scripts read `reports\ado-config.ps1` and the settings files by relative path,
so run them from anywhere as long as the folder layout is intact.

### 8.2 The backend API

The frontend calls these endpoints on `http://localhost:8080`. You can call them yourself, for example to
trigger a report from a scheduled task.

| Area | Endpoints |
|---|---|
| Health | `GET /api/health` |
| Configuration | `GET/POST /api/config`, `POST /api/config/test`, `GET /api/config/connections` |
| Providers and doc types | `GET /api/runners`, `GET /api/doc-types` |
| Projects and features | `GET/POST /api/projects`, `GET /api/projects/:name`, `GET/POST /api/projects/:name/features`, `POST …/features/:feature/upload`, `GET …/features/:feature/files`, `GET …/features/:feature/generations` |
| Generating documents | `POST /api/commands/run`, `POST /api/commands/:runId/stop`, `GET /api/stream/:runId` (live output) |
| Documents | `GET /api/docs/tree`, `GET /api/docs/content`, `POST /api/docs/save` |
| Reports | `GET /api/reports`, `POST /api/reports/run`, `GET /api/reports/files/:name`, `GET /api/reports/status`, `POST /api/reports/status/refresh` |
| Analyzers | `GET /api/analyzers`, `POST /api/analyzers/run`, `GET /api/analyzers/files/:name`, `GET /api/analyzers/generations` |

Example — start the Deployment Notes report and read its live output:

```powershell
$run = Invoke-RestMethod -Method Post http://localhost:8080/api/reports/run `
  -ContentType 'application/json' -Body '{"reportId":"deployment-notes"}'
$run.runId                                  # then open http://localhost:8080/api/stream/<runId> (server-sent events)
Invoke-RestMethod http://localhost:8080/api/reports   # lists reports and generated files
```

Report IDs: `test`, `deployment-notes`, `release-notes`, `car-report-helper`. Analyzer IDs:
`business-req-analyzer`, `defect-analyzer` (body `{"analyzerId":"…"}`, optional `"model"`). Send the header
`X-Projects-Root` to point a request at a different workspace.

### 8.3 Add a report or analyzer

1. Put the `.ps1` in `server/scripts/reports/` or `server/scripts/analyzers/`.
2. Add an entry to `REPORTS` in `server/src/routes/reports.ts` or `ANALYZERS` in
   `server/src/routes/analyzers.ts` (id, label, description, script name).
3. The new card appears in the app. Scripts write their results to `output/reports` or `output/analyzers`.

### 8.4 Developer commands

Run from the repository root when validating code changes, not for normal startup.

| Command | Purpose |
|---|---|
| `npm run build` | Type-checks and builds the frontend |
| `npm --prefix server run typecheck` | Checks backend TypeScript |
| `npm --prefix client run typecheck` | Checks frontend TypeScript |

If the backend runs from compiled output, restart it after code changes. `npm run dev:server` restarts
automatically.

---

## 9. Where your files live

```
{workspace}\                  default: output\projects\  (change it in Settings → Projects folder)
  .env                        your AI credentials (managed by LLM Settings)
  {project}\
    project.json
    {feature}\
      feature.json
      input\                  your uploaded reference files
      tdd.md                  generated documents (e.g. wricef.md, fut-case.md)
      .generations.json       run and token history

output\                       git-ignored; holds the workspace above plus:
  reports\                    Excel, Word and the DailyStatus.json snapshot
  analyzers\                  Markdown and Excel analyses, and the analyzer run log
```

---

## 10. Tips for great output

- **Be specific in the context note.** State platform, audience and expected sections. "Write an FDD for D365
  F&O credit-limit enforcement; cover entities, X++ extension points, security roles, and a Mermaid process
  flow" beats "write an FDD".
- **Upload the right references, not everything.** Tick only what is relevant; a focused prompt is better and
  cheaper.
- **Mind the context size.** Very large files are capped (about 80k characters each). Split or summarize huge
  inputs.
- **Use a bigger-context model for big jobs.** The bridge has a smaller transport limit; for very large
  documents choose Azure OpenAI (128k) or Claude (200k).
- **Trust the `<!-- TODO: clarify -->` markers.** The model flags genuine unknowns instead of inventing facts.
  Search for them, fill them in, and feed answers back through the context note on a re-run.
- **Iterate.** Generate, read, add specifics to the context note, generate again.

---

## 11. Daily-use checklist

1. Start the services (Setup Page or manual). Keep VS Code open if you use the bridge or an AI analyzer.
2. Open **http://localhost:5173** and confirm **Server online**.
3. Documents: Dashboard → project → feature → upload, pick a type → **Generate**.
4. Reports and analyzers: **Reports** / **Analyzers** → **Generate** → download from the list.
5. Daily Status: **Daily Status** → **Refresh** → filter.
   Deployment Status: **Reports → Deployment Status → Open** → **Refresh** → pick a Deployment filter.
6. Stop services with the Setup Page's **Stop** buttons, or **Ctrl+C** in manual terminals.

---

## 12. Troubleshooting and FAQ

### If something fails, work through it in this order

Fix problems at the earliest stage that fails; later stages depend on earlier ones. After each fix, re-run
only the step that failed.

| Stage | Symptom | What to do |
|---|---|---|
| 1. Tools | `node`, `npm`, `pwsh` or `git` "is not recognized" | Install it (section 2), then **close and reopen the terminal** so `PATH` refreshes. Confirm with `node --version`, `pwsh --version`. |
| 1. Tools | `winget` is not recognized | Use the download pages: https://nodejs.org, https://aka.ms/powershell, https://git-scm.com. |
| 2. Modules | `Install-Module` asks about an untrusted repository or NuGet | Answer **Y**. To avoid the prompt: `pwsh -NoProfile -Command "Set-PSRepository PSGallery -InstallationPolicy Trusted"`, then install again. |
| 2. Modules | `Install-Module` fails behind a proxy or firewall | Ask IT to allow `powershellgallery.com`, or install from a machine with access using `Save-Module ImportExcel -Path .\modules` and copy the folder into `$HOME\Documents\PowerShell\Modules`. |
| 2. Modules | Module installed but "not found" | It was installed for Windows PowerShell 5.1 only. Install it from **`pwsh`** (PowerShell 7), as shown in section 2. |
| 3. Dependencies | `npm run install:all` fails | Check `node --version` is 20+. Delete the failing folder's `node_modules` (and `package-lock.json` only if the error mentions it), then run `npm run install:all` again. For network errors, retry on a stable connection; for a proxy, set `npm config set proxy <url>`. |
| 4. Start | Service will not start / port in use | `npm run stop:ports`, then start again. Check **Logs** on the service card. |
| 5. AI provider | Generation fails immediately | Open **LLM Settings**: fix the credentials, or start VS Code with the bridge installed (pill must be green). |
| 6. Azure sign-in | Sign-in window never opens, loops, or the wrong account is used | `Disconnect-AzAccount`, then `Clear-AzContext -Force`, then re-run the report (see "Azure sign-in" in section 2). |
| 6. Azure DevOps | 401 / 403 / "not authorized" | Your account lacks access to the organization or project. Confirm the values in `ado-config.ps1`, sign in with the right account, or ask an admin for access. |
| 7. SharePoint | Lookup fails or returns nothing | Check `SiteUrl`, `ListName`, `TenantId` in `deployment-settings.psd1`; sign in to that tenant; try `-SharePointApi SharePointRest`. Release Notes only logs a warning and continues. |
| 8. Output | Excel file cannot be written | Close the workbook if it is open and run again. For the Release and Deployment notes you can also run with `-ReportFormat Csv`. |
| 8. Output | Word note not created | Install Microsoft Word (desktop). The Deployment Note can also be run with `-SkipWordNote` to skip it. |

If a report still fails, run it directly so the full error is visible (section 8.1):

```powershell
pwsh -NoProfile -STA -ExecutionPolicy Bypass -File .\server\scripts\reports\test-report.ps1
```

Read the **first** red error, not the last: later errors are usually a consequence. Include that message when
asking for help, along with the script name and the stage above.

**If you hit a problem that is not listed:** do not edit the scripts to bypass it. Re-run the failing step on
its own, note the exact message, and check the **Logs** on the Setup Page and the files in `output\reports`
or `output\analyzers`.

**I see the old "AI First Delivery" app, not HOYA-AI-Adoption.**
Another app holds 8080 or 5173. Stop it (`npm run stop:ports`), start this app's services, and hard-refresh
(**Ctrl+Shift+R**).

**A service will not start, or "port in use".**
Open **Logs** on its card in the Setup Page. Run `npm run stop:ports` (or `node .\server\scripts\stop-ports.js 8080`),
or find the process with `netstat -ano | findstr :8080` and end it with `taskkill /PID <pid> /T /F`.

**Generation fails immediately.**
Check **LLM Settings**: the active provider needs valid credentials, or for the Copilot Bridge, VS Code open
with the bridge installed on `:3131`. The top-bar pill must be green.

**The Copilot Bridge badge stays grey.**
VS Code must be open, and you must have run **Reload Window** after installing. The bridge only runs while
VS Code is open. Verify with `Invoke-RestMethod http://127.0.0.1:3131/health`.

**"Token limit" errors or the bridge drops.**
The prompt is too large for that provider. Trim reference files, or switch to Azure OpenAI or Claude.

**"No `<file>` blocks found" or nothing was written.**
The model did not follow the output format. Re-run, optionally with a clearer context note. The raw response is
shown in the stream.

**A report fails to start: "Failed to start PowerShell 7 (pwsh.exe)".**
Install PowerShell 7 (`winget install Microsoft.PowerShell`), reopen your terminal, and restart the backend so
it sees `pwsh` on `PATH`.

**"Install ImportExcel…" or `Az.Accounts` not found.**
Run `pwsh -NoProfile -Command "Install-Module Az.Accounts, ImportExcel -Scope CurrentUser"`, or run the
report with `-ReportFormat Csv` where supported.

**The sign-in or selection window never appears.**
Windows open on the machine running the backend, and may sit behind other windows. Use the tool on that
machine. The scripts run in an STA session, which the backend already does.

**"Settings file not found" or "Setting '…' is missing".**
`server/scripts/config/deployment-settings.psd1` (or `car-report-settings.psd1` / `daily-status-settings.psd1` / `test-report-settings.psd1` for those reports) must exist with all required keys, or you must pass the matching
parameter. Restore the file from the repository.

**Deployment Notes says there are no matching changesets.**
No SharePoint item passed the checks in section 7.3 (MergeDate, Deployment Planned In, changeset numbers, and
DeploymentStatus not ticked). Warnings above the message name the skipped items and why.

**Word notes are not created.**
Microsoft Word desktop must be installed. Excel output does not need it.

**Where is the generated document or report?**
Documents: **Artifacts** in the feature, and `{workspace}\{project}\{feature}\<doc>.md`. Reports and analyses:
the list on the Reports or Analyzers page, and `output\reports` or `output\analyzers`.

**Can I use it without VS Code or Copilot?**
Yes for document generation: configure Azure OpenAI, Claude or OpenAI in LLM Settings with an API key. The two
AI analyzers call the Copilot Bridge, so they need VS Code and Copilot.

---

*See also: [README.md](README.md) for a short overview, and [server/scripts/readme.md](server/scripts/readme.md) for the
detailed behavior of each report and analyzer script.*

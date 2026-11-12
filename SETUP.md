# HOYA-AI-Adoption — Setup Guide

This walks you from a fresh clone to generating your first document.

---

## 1. Prerequisites

| Requirement | Why |
|---|---|
| **Node.js >= 20** | Runs the launcher, server, and build tooling. Check with `node -v`. |
| **npm** | Installs dependencies (ships with Node). |
| **VS Code + GitHub Copilot** | *Only if you use the recommended Copilot Bridge provider.* Needs an active Copilot subscription. |
| An LLM API key | *Only if you use Azure OpenAI / Claude / OpenAI instead of the bridge.* |

> Windows is the primary target (the launcher uses `powershell` and `taskkill`),
> but the launcher also runs on macOS/Linux.

---

## 2. Install dependencies

From the project root:

```bash
npm run install:all
```

This installs the root workspace, then `server/`, then `client/`.

---

## 3. Start everything from the Setup Page

Double-click **`Start.bat`** (Windows) or run:

```bash
node launcher.js
```

Your browser opens the **Setup Page** at **http://localhost:3030**. From there:

1. **Start Server** — launches `npm run dev:server` on **:8080**. Wait for the
   green **Running** badge (a PID chip appears).
2. **Start Client** — launches `npm run dev:client` on **:5173**.
3. *(Recommended)* **Install Copilot Bridge** — runs
   `tools/vscode-copilot-bridge/Install-Bridge.ps1`, then click **Open in VS Code**
   and **Ctrl+Shift+P → Reload Window**. The bridge serves on **:3131** while VS
   Code is open (watch for **"AI Bridge OK"** in the VS Code status bar).
4. Click **Open App →** (or browse to **http://localhost:5173**).

> You can also use `node launcher.js` directly and open http://localhost:3030
> yourself. The launcher needs no npm dependencies.

---

## 4. Pick a provider (LLM Settings)

In the app, open **LLM Settings** and choose a provider. Click **Test**, then
**Save** — this writes `{PROJECTS_ROOT}/.env` for you (you do not edit `.env` by
hand). Finally set the active provider (`LLM_PROVIDER`).

| Provider | What you need | Notes |
|---|---|---|
| **copilot-bridge** | VS Code open + Copilot subscription + bridge installed on :3131 | **Recommended.** No API key. |
| **github-copilot** | GitHub Copilot access (direct API) | No local bridge needed. |
| **azure-openai** | `AZURE_OPENAI_ENDPOINT` + `AZURE_OPENAI_DEPLOYMENT` + `AZURE_OPENAI_API_KEY` | Direct Azure API. |
| **claude** | `ANTHROPIC_API_KEY` | Models: claude-sonnet-4-6 (default), opus, haiku. |
| **openai** | `OPENAI_API_KEY` | Single model from config. |

See **[.env.example](./.env.example)** for every key.

---

## 5. Generate your first document

1. **Create a project** on the Dashboard (name + optional description).
2. **Create a feature** inside it.
3. In the **Feature Workspace**:
   - **Upload files** — select one or more reference files (they land in the
     feature's `input/` folder).
   - **Context window** — type free-text instructions for the document.
    - **Doc type** — pick WRICEF Inventory Generator, FDD, Functional Design Document Review,
       TDD, Technical Design Document Review, FUT/TUT Test Case Document, BRD, or Test Plan.
   - **Runner / model** — pick your provider and model.
   - Select which uploaded files to use as references.
4. Click **Generate**. The **StreamOutput** terminal shows live output and the
   **token counter** populates when the run reports usage.
5. The generated `.md` file appears under **Artifacts**. Click **Open** to view the
   rendered Markdown (with Mermaid diagrams), toggle **Edit**, make changes, and
   **Save** — it persists to disk.

Generated files live under
`{PROJECTS_ROOT}/{project}/{feature}/<doc>.md`, with uploads in
`{PROJECTS_ROOT}/{project}/{feature}/input/`.

---

## Troubleshooting

- **A service won't start** — click **Logs** on its card in the Setup Page; the
  error appears there.
- **Stuck process on a port** — click **Stop** (the launcher kills by PID/port),
  or manually run `taskkill /PID <number> /T /F`.
- **Copilot Bridge badge stays grey** — make sure VS Code is open and you ran
  **Reload Window** after installing; the bridge only runs while VS Code is open.
- **LLM calls fail** — re-check **LLM Settings**; the active `LLM_PROVIDER` must
  have valid credentials (or a reachable bridge).

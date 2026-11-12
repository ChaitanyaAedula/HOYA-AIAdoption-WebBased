# HOYA-AI-Adoption — User Guide

The complete guide to setting up HOYA-AI-Adoption and using it to generate documents (FDD, TDD,
BRD, Test Plan, design reviews, or a WRICEF inventory) from your reference files and a
plain-English brief.

> **In one line:** create a **project** → create a **feature** → **upload reference files**
> + type a **context note** → pick a **document type** → **Generate**. You get a Markdown
> document you can view, edit, and save.

- New here? Start with **[Part A — One-time setup](#part-a--one-time-setup)**.
- Already set up? Jump to **[Part C — Generate a document](#part-c--generate-a-document)**.

---

## Part A — One-time setup

### 1. Prerequisites

| You need | For what |
|---|---|
| **Node.js ≥ 20** (`node -v`) | Runs the launcher, server, and build |
| **VS Code + a GitHub Copilot subscription** | The **recommended** LLM path (Copilot Bridge) — no API key needed |
| *or* an API key (Azure OpenAI / Anthropic / OpenAI) | If you'd rather use a direct API provider |

### 2. Install

From the project root folder:

```bash
npm run install:all
```

Installs the root, `server/`, and `client/` dependencies.

### 3. Start it (the Setup Page)

Double-click **`Start.bat`**, or run `node launcher.js`, then open **http://localhost:3030**.
This is the **Setup Page** — a small control panel. From it:

1. **Start Server** → backend on `:8080` (wait for the green **Running** badge + PID chip).
2. **Start Client** → UI on `:5173`.
3. *(Recommended)* **Install Copilot Bridge** → runs the installer, then open VS Code and
   **Reload Window**. The bridge runs on `:3131` while VS Code is open.
4. Open the app at **http://localhost:5173**.

> ⚠️ **Port clash:** HOYA-AI-Adoption uses **8080** and **5173**. If another app (e.g. the original
> "AI First Delivery" app) is already running on those ports, stop it first — otherwise the
> browser will show that app instead of HOYA-AI-Adoption. You'll know you're in HOYA-AI-Adoption when the sidebar
> says **"HOYA-AI-Adoption"** and the nav is just **Dashboard** + **LLM Settings** (no agent picker).
> If the page looks wrong after switching, **hard-refresh with `Ctrl + Shift + R`**.

---

## Part B — Configure your LLM (once)

Open **LLM Settings** (left nav). Pick a provider, fill its fields, click **Test**, then **Save**
(this writes credentials to `{workspace}\.env` for you — you never edit it by hand). Set the
active provider at the top.

| Provider | What you need | Notes |
|---|---|---|
| **Copilot Bridge** ⭐ | VS Code open + Copilot subscription + bridge installed (`:3131`) | **Recommended.** No API key. Pick a model (e.g. a Claude or GPT model exposed by Copilot). |
| **GitHub Copilot** | GitHub Copilot access (token auto-detected from `gh auth`) | Direct API; often restricted — prefer the bridge. |
| **Azure OpenAI** | Endpoint + deployment + API key | Best for enterprise/Accenture. |
| **Claude (Anthropic)** | `ANTHROPIC_API_KEY` | Sonnet 4.6 / Opus 4.8 / Haiku 4.5. |
| **OpenAI** | `OPENAI_API_KEY` | GPT-4o etc. |

The health pill in the top bar shows **Server online** when the backend is reachable.

---

## Part C — Generate a document

### Step 1 — Create a project
On the **Dashboard**, use **New project** (name + optional description). A project is just a
folder that groups related work. It appears as a card; click **Open**.

### Step 2 — Create a feature
Inside the project, use **New feature**. A feature is the unit you generate documents for
(e.g. `credit-limit`, `invoice-posting`). Open it to reach the **Feature Workspace**.

### Step 3 — Upload reference files
In the workspace, use the **upload** control to add **one or more** files. Supported:
`.txt`, `.md`, `.json`, `.csv`, `.yaml`, and Office files **`.docx` / `.xlsx` / `.pptx`**
(text is extracted automatically). Uploaded files land in the feature's `input/` folder and
appear in a checklist. **Tick the ones** you want the model to use as reference.

### Step 4 — Write the context note
In the **Context window** textarea, describe what you want in plain English — scope,
audience, platform (e.g. "D365 F&O, X++"), must-cover points, anything the reference files
don't say. This is the single biggest lever on output quality (see tips below).

### Step 5 — Pick the document type
Choose from:

| Type | Produces | File |
|---|---|---|
| **WRICEF Inventory Generator** | Inventory of Workflows, Reports, Interfaces, Conversions, Enhancements, and Forms | `WRICEF.md` |
| **FDD** | Functional Design Document | `fdd.md` |
| **Functional Design Document Review** | Evidence-based functional design findings and recommendations | `fdd-review.md` |
| **TDD** | Technical Design Document | `tdd.md` |
| **Technical Design Document Review** | Evidence-based technical design findings and recommendations | `tdd-review.md` |
| **FUT/TUT Test Case Document** | Unit-level test cases with steps, expected results, and assertions | `ut-case.md` |
| **BRD** | Business Requirements Document | `brd.md` |
| **Test Plan** | Test approach + cases | `test-plan.md` |

Pick your **runner + model** (defaults to your saved provider).

### Step 6 — Generate
Click **Generate**. The **terminal panel** streams the document live as it's written. When the
run finishes you'll see:
- A **token counter** — input / output / total tokens for the run.
- The new file under **Artifacts** (and in the **generations table** with runner, tokens, time).

### Step 7 — Review, edit, save
Click **Open** on an artifact to see the **rendered Markdown** (with Mermaid diagrams). Toggle
**Edit** to change the text in place, then **Save** — it writes straight back to disk. Re-generate
any time; each run is logged.

---

## Tips for great output

- **Be specific in the context note.** State the platform, the audience, and the sections you
  expect. "Write an FDD for D365 F&O credit-limit enforcement; cover entities, X++ extension
  points, security roles, and a Mermaid process flow" beats "write an FDD".
- **Upload the right references, not everything.** Tick only the files relevant to this document
  — a focused prompt is a better (and cheaper) prompt.
- **Mind the context size.** Very large reference files are capped (~40k chars each) to stay
  within the model's limit; split huge inputs or summarize them first.
- **Use a bigger-context model for big jobs.** The Copilot Bridge is reliable but has a smaller
  transport limit; for very large documents choose Azure OpenAI (128k) or Claude (200k).
- **Trust the `<!-- TODO: clarify -->` markers.** The model is instructed to flag genuine unknowns
  instead of inventing facts — search the document for these and fill them in or feed answers back
  via the context note on a re-run.
- **Iterate.** Generate → read → add specifics to the context note → Generate again. It's fast.

---

## Where your files live

```
{workspace}\
  .env                                  ← your LLM credentials (managed by LLM Settings)
  {project}\
    project.json
    {feature}\
      feature.json
      input\            <your uploaded reference files>
      fdd.md            <generated documents>
      .generations.json <run + token history>
```

The **workspace** is the projects root. By default it's `projects\`; you can point the app
at a different folder from the **Dashboard** (it's stored per-browser and sent to the server on
every call).

---

## Troubleshooting & FAQ

**I see the old "AI First Delivery" app with agents, not HOYA-AI-Adoption.**
Another app is holding ports 8080/5173. Stop it, make sure HOYA-AI-Adoption's server + client are started,
then **hard-refresh (`Ctrl+Shift+R`)**. HOYA-AI-Adoption has no agents — just Dashboard + LLM Settings.

**A service won't start / "port in use".**
Open the service's **Logs** on the Setup Page. For a stuck port: `taskkill /PID <pid> /T /F`
(find it with `netstat -ano | findstr :8080`).

**Generation fails immediately.**
Check **LLM Settings** — the active provider needs valid credentials (or, for Copilot Bridge,
VS Code open with the bridge installed on `:3131`). The top-bar health pill must be green.

**"Token limit" or the Copilot Bridge drops.**
The prompt is too large for that provider. Trim reference files, or switch to Azure OpenAI /
Claude (larger context) in LLM Settings.

**No `<file>` blocks found / nothing written.**
The model didn't follow the output format. Re-run (optionally with a clearer context note). The
raw response is shown in the stream for inspection.

**Where's the generated document?**
Under **Artifacts** in the feature, and on disk at `{workspace}\{project}\{feature}\<doc>.md`.

**Can I use it without VS Code/Copilot?**
Yes — configure Azure OpenAI, Claude, or OpenAI in LLM Settings with an API key instead.

---

*See also: [README.md](README.md) (overview) and [SETUP.md](SETUP.md) (install details).*

# HOYA-AI-Adoption

A stripped-down **document generator**. Upload reference files, type some context,
pick a document type, and HOYA-AI-Adoption assembles a prompt, calls an LLM, and writes the
generated document to disk — streaming the output live.

> **The short version:** project → feature → upload references + context → pick
> **a technical design document, a review, unit test cases, or a WRICEF inventory** → **Generate**. The result is a Markdown file
> you can view, edit, and save back.

---

## What it does

1. **Create a project** (a folder) and a **feature** inside it.
2. **Upload multiple reference files** (`.txt`, `.md`, `.docx`, `.xlsx`, `.pptx`, …)
   and type a free-text **context window** of instructions.
3. **Pick a document type** — WRICEF Inventory Generator, Functional Design Document Review,
   Technical Design Document, Technical Design Document Review, Technical Unit Test Case Document, or
   Functional Unit Test Case Document — and click **Generate**.
4. The server assembles a prompt from your references + context, calls your chosen
   **LLM provider**, extracts `<file path="…">` blocks from the response, writes them
   to disk, and **streams output live** over SSE with a **token counter**.
5. You **view and edit** any generated document (rendered Markdown + Mermaid) and
   **save it back**.

HOYA-AI-Adoption is deliberately self-contained: no agents, no workflow gates, no templates —
just the document generator.

### LLM providers

Documents are generated through one of these providers (configured in the app's
**LLM Settings** page, no restart needed):

| Provider | Needs | Notes |
|---|---|---|
| **GitHub Copilot via local bridge** | VS Code + Copilot subscription | **Recommended.** No API key. Install the bridge from the Setup Page. |
| Azure OpenAI | endpoint + deployment + key | Direct API. |
| Claude (Anthropic) | API key | Direct API. |
| OpenAI | API key | Direct API. |

---

## The pieces (how it fits together)

| Piece | Port | What it is |
|---|---|---|
| **Setup Page** (`launcher.js`) | **3030** | Zero-dependency control panel. Start/stop the server & client, install the Copilot Bridge. **Start here.** |
| **Frontend Client** (`client/`) | **5173** | React + Vite UI — the app you actually use. |
| **Backend Server** (`server/`) | **8080** | Express API — prompt assembly, LLM calls, file writes, SSE streaming, and the PowerShell report/analyzer scripts in `server/scripts/`. |
| **Copilot Bridge** (`tools/vscode-copilot-bridge/`) | **3131** | Optional VS Code extension exposing GitHub Copilot as a local API. |

```
HOYA-AI-Adoption/
├── Start.bat            # double-click → launcher + browser
├── launcher.js          # Setup Page (port 3030)
├── package.json         # root workspace scripts
├── client/              # React/Vite frontend (port 5173)
├── server/              # Express backend (port 8080)
│   ├── src/
│   ├── prompts/         # document-type prompts
│   └── scripts/         # PowerShell reports/analyzers
│       ├── config/      ado-settings.psd1 (organization and project) and one settings .psd1 per report
│   └── reports/ado-config.ps1
│       ├── reports/     # Deployment/Release notes, Daily Status, ...
│       ├── analyzers/   # AI analyzer scripts
│       └── stop-ports.js
├── tools/
│   └── vscode-copilot-bridge/   # the Copilot Bridge VS Code extension
└── output/              # everything generated: projects/, reports/, analyzers/ (git-ignored)
```

---

## Getting started

```bash
npm run install:all      # installs root + server + client deps
```

Then double-click **`Start.bat`** (or run `node launcher.js`) and open
**http://localhost:3030**. From the Setup Page: **Start Server** → **Start Client**
→ (optional) **Install Copilot Bridge** → open **http://localhost:5173**.

Full step-by-step instructions — prerequisites installed from scratch, starting the services, configuring the
AI provider, and using the app from the front end and back end, plus tips and an FAQ — are in the single
**[User Guide (HOW-TO-USE.md)](./HOW-TO-USE.md)**.

Configuration keys are documented in **[.env.example](./.env.example)** — but you
normally configure everything from the app's **LLM Settings** page, which writes
`{PROJECTS_ROOT}/.env` for you.

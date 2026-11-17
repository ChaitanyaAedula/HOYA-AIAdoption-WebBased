# HOYA-AI-Adoption — Build Contract (single source of truth)

> This file is the authoritative contract. Server, client, and infra are built in parallel
> by separate agents. **Match these types, routes, and formats EXACTLY** so the pieces fit.

---

## 0. What HOYA-AI-Adoption is

A stripped-down document generator. The user:
1. Creates a **project** (a folder).
2. Creates a **feature** inside it.
3. **Uploads multiple reference files** and types a **context window** (free-text instructions).
4. Picks a **document type** and clicks **Generate**.
5. The server assembles a prompt (reference files + context), calls an LLM (primarily
   **GitHub Copilot via the local bridge**, or Azure OpenAI / Claude / OpenAI), extracts
   `<file path="...">` blocks from the response, writes them to disk, and **streams output
   live** over SSE.
6. The UI shows a **token counter**, lists the **generated file artifacts**, and lets the
   user **view and edit** any generated document and save it back.

**Deliberately REMOVED vs. the reference app:** agents, agents.yaml, constitution, templates,
workflow gates/DAG, scaffold PowerShell scripts, brownfield, estimation, per-agent runners.
There is **no `agents/` dependency** — HOYA-AI-Adoption is fully self-contained.

Reference implementation to borrow patterns from (read-only, DO NOT depend on at runtime):
`C:/Users/s.a.prakash.patil/source/repos/aifirstdeliveryconsolidated/AIFirstDeliveryApp/`

---

## 1. Tech stack & pinned versions

**Server** (`server/`) — Node ESM (`"type": "module"`), TypeScript, run with tsx.
- express ^4.19.2, cors ^2.8.5, node-fetch ^3.3.2
- mammoth ^1.8.0, exceljs ^4.4.0, fflate ^0.8.2  (reference-file text extraction)
- dev: typescript ^5.5.4, tsx ^4.16.2, @types/express ^4.17.21, @types/cors ^2.8.17, @types/node ^20.14.0
- Dev script: `node --watch --import tsx/esm src/index.ts`
- Start script: `node --import tsx/esm src/index.ts`
- Import rule (ESM + tsx): local imports use the `.js` extension in source (e.g. `import { x } from "./lib/foo.js"`).

**Client** (`client/`) — React 18 + Vite + TypeScript.
- react ^18.3.1, react-dom ^18.3.1, react-router-dom ^6.26.0
- marked ^14.1.2 (markdown → HTML), mermaid ^11.2.0 (diagrams)
- dev: vite ^5.4.0, @vitejs/plugin-react ^4.3.1, typescript ^5.5.4, @types/react ^18.3.3, @types/react-dom ^18.3.0
- Vite dev server on **5173**, proxy `/api` → `http://localhost:8080`.
- Build output: `client/dist/` (server serves it in production).

**Ports:** launcher **3030**, server **8080**, client dev **5173**, copilot bridge **3131**.

---

## 2. Directory layout (final)

```
HOYA-AI-Adoption/
├── package.json                 # root workspace scripts (infra agent)
├── launcher.js                  # Setup Page control panel, port 3030 (infra agent)
├── Start.bat                    # double-click launcher (infra agent)
├── .env.example                 # provider template (infra agent)
├── .gitignore                   # (infra agent)
├── README.md, HOW-TO-USE.md     # overview + the single install/setup/usage guide
├── SPEC.md                      # this file
├── client/                      # React/Vite frontend
│   ├── package.json, tsconfig.json, vite.config.ts, index.html
│   └── src/
│       ├── main.tsx, app.tsx
│       ├── api/client.ts
│       ├── components/ layout.tsx, project-context.tsx, stream-output.tsx, markdown-view.tsx, doc-editor.tsx
│       ├── pages/ dashboard.tsx, project-home.tsx, feature-workspace.tsx, llm-setup.tsx, reports.tsx, analyzers.tsx, status.tsx, settings.tsx
│       └── styles/app.css        # SINGLE css file, design tokens below
├── server/                      # Express backend
│   ├── package.json, tsconfig.json
│   ├── prompts/                 # document-type prompts (lowercase names)
│   ├── scripts/                 # PowerShell reports/analyzers/config + stop-ports.js
│   └── src/
│       ├── index.ts
│       ├── lib/
│       │   ├── app-paths.ts         # APP_ROOT + projectsRoot(override) resolution
│       │   ├── logger.ts            # structured JSON logging
│       │   ├── workspace-env.ts     # load/save {PROJECTS_ROOT}/.env → settings map; penv()
│       │   ├── filesystem.ts        # safe read/list/write helpers
│       │   ├── office-reader.ts     # copied from reference (docx/xlsx/pptx → text/preview)
│       │   ├── file-extractor.ts    # <file> block extraction + projects/ whitelist
│       │   ├── prompt-assembler.ts  # build system+user prompt from docType + refs + context
│       │   ├── executor/llm-executor.ts  # run: assemble → provider → extract → stream
│       │   └── providers/
│       │       ├── azure-openai.ts
│       │       ├── anthropic.ts
│       │       ├── openai.ts
│       │       └── github-copilot.ts   # callGitHubCopilot + callCopilotBridge
│       └── routes/
│           ├── config.ts        # GET/POST /api/config, POST /api/config/test
│           ├── runners.ts       # GET /api/runners
│           ├── projects.ts      # projects + features + upload + files + generations
│           ├── doctypes.ts      # GET /api/doc-types
│           ├── commands.ts      # POST /api/commands/run, POST /api/commands/:runId/stop
│           ├── stream.ts        # GET /api/stream/:runId (SSE)
│           └── docs.ts          # GET /api/docs/content, /api/docs/tree, POST /api/docs/save
├── tools/
│   └── vscode-copilot-bridge/   # copied verbatim from reference (infra agent)
└── output/                      # generated projects, reports and analyzer output (git-ignored)
```

---

## 3. On-disk data model (under PROJECTS_ROOT)

```
{PROJECTS_ROOT}/
├── .env                              # LLM provider credentials (managed by /api/config)
└── {project}/
    ├── project.json                  # { name, description, created }
    └── {feature}/
        ├── feature.json              # { name, created }
        ├── input/                    # uploaded reference files land here
        │   └── <uploaded files>
        ├── .generations.json         # { entries: GenerationEntry[] } token+run log
        └── <generated docs>.md       # fdd.md, tdd.md, {custom-slug}.md …
```

- `PROJECTS_ROOT` resolution (server `app-paths.ts`): request header `X-Projects-Root`
  → else `process.env.PROJECTS_ROOT` → else `{APP_ROOT}/output/projects` where APP_ROOT is the
  application folder derived from `import.meta.url`.
- Project/feature/file names validated: `^[a-z0-9][a-z0-9-]*$` for project, `^[a-z0-9][a-z0-9-_]*$`
  for feature. Client slugifies display names → slugs before sending.

---

## 4. Document types (server registry in `prompt-assembler.ts`, exposed by `doctypes.ts`)

```ts
interface DocType { id: string; label: string; filename: string; guidance: string; }
```
Registry (IDs are case-sensitive, filenames are what the generated file is called):
| id | label | filename |
|---|---|---|
| WRICEF | WRICEF Inventory Generator | wricef.md |
| fdd | Functional Design Document | fdd.md |
| fdd-review | Functional Design Document Review | fdd-review.md |
| tdd | Technical Design Document | tdd.md |
| tdd-review | Technical Design Document Review | tdd-review.md |
| ut-case | FUT/TUT Test Case Document | ut-case.md |
| brd | Business Requirements Document | brd.md |
| test-plan | Test Plan | test-plan.md |

`guidance` is a short paragraph of section expectations per type. Review types ask for
evidence-backed findings and recommendations; the WRICEF type inventories Workflows,
Reports, Interfaces, Conversions, Enhancements, and Forms without inventing unknown details.

`GET /api/doc-types` → `{ docTypes: { id, label, filename }[] }` (guidance NOT sent to client).

---

## 5. Prompt assembly rules (`prompt-assembler.ts`)

Signature:
```ts
interface AssembleOptions {
  project: string; feature: string;
  docType: string;
  contextNote?: string;
  referenceTexts: Array<{ path: string; text: string }>;  // already-extracted text
  projectsRoot?: string;
}
interface AssembledPrompt { system: string; user: string; tokenEstimate: number; filename: string; }
export function assemblePrompt(opts: AssembleOptions): AssembledPrompt;
```

**system** =
```
You are an expert Microsoft Dynamics 365 / software delivery documentation author.
Produce a **{docType.label}** as a single, complete, well-structured Markdown document.

## Output rules (mandatory)
1. Output the ENTIRE document inside ONE `<file path="projects/{project}/{feature}/{filename}">...</file>` block.
2. The file path MUST start with `projects/{project}/{feature}/`. Never write outside this folder.
3. Markdown only. Use Mermaid fenced code blocks (```mermaid) for diagrams where useful.
4. Do not invent facts that contradict the reference material. If a detail is unknown,
   add a clearly-marked `<!-- TODO: clarify -->` note instead of guessing.
5. Be thorough and professional — this is a client deliverable.

## Document guidance
{docType.guidance}
```

**user** =
```
## Instructions / context from the author
{contextNote || "(none provided)"}

## Reference material ({N} file(s))
### {path 1}
{text 1}
---
### {path 2}
{text 2}
...
```
(Cap each reference file at ~40,000 chars; if truncated, append `<!-- [truncated] -->`.)

`tokenEstimate = Math.ceil((system.length + user.length) / 4)`.
`filename` = docType.filename.

---

## 6. File extraction (`file-extractor.ts`) — copy reference behavior

- Regex: `/<file\s+path="([^"]+)">([\s\S]*?)<\/file>/gi`.
- Each path must start with `projects/`; if `project` given, must start with `projects/{project}/`.
- Remap `projects/{rest}` → `{PROJECTS_ROOT}/{rest}` (strip the `projects/` prefix, join under
  PROJECTS_ROOT). Guard against path traversal (resolved path must stay under PROJECTS_ROOT).
- Returns `Array<{ path: string; content: string; written: boolean; skipped?: string }>`.
- `writeExtractedFiles(response, project, projectsRoot)` creates dirs and writes utf-8.

---

## 7. LLM executor (`executor/llm-executor.ts`)

```ts
interface LlmRunInput {
  runner: "azure-openai" | "claude" | "openai" | "github-copilot" | "copilot-bridge";
  model?: string;
  project: string; feature: string;
  docType: string; title?: string; instructions?: string;
  contextNote?: string;
  referenceTexts: Array<{ path: string; text: string }>;
  projectsRoot?: string;
  settings: Record<string,string>;   // from workspace .env, passed to providers via penv
}
export function startLlmRun(input: LlmRunInput): RunDescriptor;  // non-blocking, returns runId holder
export function getLlmRun(runId: string): RunDescriptor | undefined;
```
Flow (async, non-blocking — same shape as reference `startLlmRun`):
1. `record("info", "Assembling prompt…")`.
2. `assemblePrompt(...)`; `record("info", "Prompt ready — ~N tokens. Calling {runner}…")`.
3. Build message array `[{role:"system"}, {role:"user"}]`; pick provider generator by runner,
   passing `settings` as the 4th arg so credentials resolve from workspace .env.
4. Stream chunks: `record("stdout", chunk)` and accumulate `response`.
5. `writeExtractedFiles(response, project, projectsRoot)`; for each → `record("info", "✓ Wrote: {path}")`
   or `record("stderr", "⚠ Skipped: {path} — {reason}")`. If none: info "No <file> blocks found…".
6. Emit a `usage` event: `record("usage", JSON.stringify({ promptTokens, completionTokens, totalTokens }))`
   where `completionTokens = Math.ceil(response.length/4)`, `promptTokens = assembled.tokenEstimate`.
7. `record("exit", undefined, { code: 0 })` then `emitter.emit("close")`. Catch errors → stderr + exit 1.

`RunDescriptor` carries: `runId`, `startedAt`, `endedAt?`, `exitCode?`, `buffer: RunEvent[]`
(ring buffer max 2000), `emitter: EventEmitter`, and an `abort()` method (AbortController).

`RunEvent = { kind: "stdout"|"stderr"|"info"|"usage"|"exit"; data?: string; code?: number|null; ts: string }`.

Provider limits (soft warn only — no hard batching in HOYA-AI-Adoption):
copilot-bridge 24000, github-copilot 32000, azure-openai 128000, claude 200000, openai 128000.
If tokenEstimate > limit, still proceed but `record("stderr", "⚠ prompt near/over {runner} limit…")`.

---

## 8. Providers (`providers/*.ts`) — copy from reference, keep `settings`/`penv`

Each is an async generator yielding text chunks. **Copy these almost verbatim** from
`{reference}/server/src/lib/providers/`:
- `azure-openai.ts` — exports `ChatMessage` type + `callAzureOpenAI(messages, signal?, settings?)`.
- `anthropic.ts` — `callAnthropic(messages, model, signal?, settings?)` (splits system out).
- `openai.ts` — `callOpenAI(messages, model, signal?, settings?)`.
- `github-copilot.ts` — `callCopilotBridge(messages, model, signal?, settings?)` (local 3131,
  no key) and `callGitHubCopilot(...)` (direct API).

`penv(key, settings)` returns `settings[key] ?? process.env[key]`. Provide it in `workspace-env.ts`:
```ts
export type Settings = Record<string, string | undefined>;
export function penv(key: string, s: Settings): string | undefined { return s[key] ?? process.env[key]; }
export function loadWorkspaceEnv(projectsRoot: string): Settings;   // parse {root}/.env → map
export function saveWorkspaceEnv(projectsRoot: string, patch: Record<string,string>): void; // merge+write .env
```
(Providers import `penv`/`ProjectSettings` — alias `ProjectSettings = Settings`. Keep provider
import path working: providers may `import { penv, type ProjectSettings } from "../workspace-env.js"`.)

---

## 9. SSE protocol (`stream.ts`) — EXACT

- `GET /api/stream/:runId`: look up run via `getLlmRun(runId)`.
- Headers: `Content-Type: text/event-stream`, `Cache-Control: no-cache, no-transform`,
  `Connection: keep-alive`, `X-Accel-Buffering: no`; `res.flushHeaders()`.
- Replay `run.buffer` first. If `run.endedAt` already set → `res.end()`.
- Subscribe `emitter.on("event", ev => writeSSE(res, ev))` and `emitter.on("close", () => res.end())`.
- **`writeSSE` writes NO `event:` line** — only `data: ${JSON.stringify(ev)}\n\n`. The `kind`
  field inside the JSON carries the type.
- Client consumes with `es.onmessage` / `addEventListener("message", …)` and switches on `kind`.

---

## 10. HTTP API contract (every endpoint)

All JSON. All requests may carry `X-Projects-Root` header → `res.locals.projectsRoot`.
Errors: `{ error: string }` with appropriate status.

### Health & config
- `GET /api/health` → `{ ok: true, provider: string, defaultProjectsRoot: string, workspaceEnv: string }`
- `GET /api/config` → `{ config: ConfigMap, workspaceEnv: string }` (reads `{root}/.env`; do NOT redact — single-user local tool, but mask nothing is fine. Keep simple: return values.)
- `POST /api/config` (body: `Partial<ConfigMap>`) → merge-write `{root}/.env` → `{ ok: true, message: string }`
- `POST /api/config/test` (body: `{ provider: string, settings?: Record<string,string> }`) →
  attempt a 1-token ping of that provider → `{ ok: boolean, provider, message }` (never throw; report message).

`ConfigMap` keys: `LLM_PROVIDER, AZURE_OPENAI_ENDPOINT, AZURE_OPENAI_DEPLOYMENT,
AZURE_OPENAI_API_VERSION, AZURE_OPENAI_MAX_TOKENS, AZURE_OPENAI_API_KEY, ANTHROPIC_MODEL,
ANTHROPIC_MAX_TOKENS, ANTHROPIC_API_KEY, OPENAI_MODEL, OPENAI_MAX_TOKENS, OPENAI_API_KEY,
COPILOT_BRIDGE_URL, COPILOT_BRIDGE_MODEL_FAMILY, GITHUB_COPILOT_MODEL` (plus arbitrary string keys).

### Runners
- `GET /api/runners` → `{ runners: RunnerInfo[] }`
```ts
interface RunnerModel { id: string; label: string; default?: boolean; }
interface RunnerInfo {
  id: "copilot-bridge"|"github-copilot"|"azure-openai"|"claude"|"openai";
  name: string; description: string;
  available: boolean;           // config present (bridge: always offered; reachability optional)
  mode: "llm-direct";
  models: RunnerModel[]; modelSelectable: boolean; notes?: string[];
}
```
Availability: `copilot-bridge` available if `COPILOT_BRIDGE_URL` set OR default (always show).
`azure-openai` available if endpoint+deployment+key set. `claude`/`openai` if key set.
Models: claude → [claude-sonnet-4-6 (default), claude-opus-4-8, claude-haiku-4-5-20251001];
copilot-bridge/github-copilot → [gpt-4o (default), gpt-4.1, o3-mini] (modelSelectable true);
azure-openai/openai → single model from config (modelSelectable false).

### Projects & features
- `GET /api/projects` → `{ projects: ProjectSummary[] }`  where
  `ProjectSummary = { name: string; description?: string; features: number; created?: string }`
- `POST /api/projects` (body `{ name: string; description?: string }`) → create `{root}/{slug}/` +
  `project.json`. Returns `{ ok: true, name: slug }`. 409 if exists.
- `GET /api/projects/:name` → `{ name, description?, created?, features: string[] }`
- `GET /api/projects/:name/features` → `{ features: FeatureInfo[] }` where
  `FeatureInfo = { name: string; created?: string; docCount: number }`
- `POST /api/projects/:name/features` (body `{ featureName: string }`) → create feature folder +
  `feature.json` + empty `input/`. Returns `{ ok: true, feature: slug }`. 409 if exists.
- `POST /api/projects/:name/features/:feature/upload` (body
  `{ files: Array<{ filename: string; content: string /*base64*/ }> }`) → decode + write each into
  `{feature}/input/`. Returns `{ ok: true, written: string[] }`. Sanitize filenames (basename only).
- `GET /api/projects/:name/features/:feature/files` → `{ inputs: FileItem[]; generated: FileItem[] }`
  where `FileItem = { name: string; path: string /*projects/-relative*/; size: number; mtime?: string }`.
  `inputs` = contents of `input/`; `generated` = top-level `.md` files in the feature folder.
- `GET /api/projects/:name/features/:feature/generations` → `{ entries: GenerationEntry[] }`
```ts
interface GenerationEntry {
  id: string; docType: string; title?: string; ts: string;
  runner: string; model: string | null;
  promptTokens: number; completionTokens: number; totalTokens: number;
  durationMs: number; result: "completed"|"failed"|"stopped"; files: string[];
}
```
  (Appended by the commands route when a run closes — see §11.)

### Doc types
- `GET /api/doc-types` → `{ docTypes: { id, label, filename }[] }`

### Commands (generation)
- `POST /api/commands/run` body:
```ts
interface RunBody {
  project: string; feature: string;
  docType: string; title?: string; instructions?: string;
  contextNote?: string;
  referenceFiles: string[];     // projects/-relative paths selected from input/ (+ existing generated)
  runner?: string;              // defaults to {root}/.env LLM_PROVIDER or "copilot-bridge"
  model?: string;
}
```
  Server: resolve settings via `loadWorkspaceEnv`; for each referenceFile read text (office-reader for
  .docx/.xlsx/.pptx, utf-8 otherwise) → `referenceTexts`; call `startLlmRun`; attach a `close` listener
  that appends a `GenerationEntry` to `.generations.json`. Respond `{ runId, startedAt, runner, model }`.
- `POST /api/commands/:runId/stop` → call `descriptor.abort()` → `{ ok: true }` (404 if unknown).

### Docs (view/edit generated files)
- `GET /api/docs/content?path={projects/-relative}` → `{ path, content, mime }` (text only).
- `GET /api/docs/tree?root={projects/-relative}&recursive=true` → `{ root, nodes: TreeNode[] }`
  `TreeNode = { name, path, type: "file"|"directory", size? }`.
- `POST /api/docs/save` body `{ path: string; content: string }` → write (projects/ whitelist). `{ ok, path }`.

**All doc/file paths from the client are `projects/`-relative** and get remapped onto PROJECTS_ROOT
server-side with the same whitelist/traversal guard as file-extractor.

---

## 11. Token counter & generations log

- The executor emits a single `usage` SSE event. The commands route, on run `close`, reads the last
  `usage` event from the buffer + duration + written files and appends a `GenerationEntry` to
  `{feature}/.generations.json`.
- Client shows: live token line from the `usage` event during/after a run, AND a cumulative table
  from `GET …/generations` (per-doc rows with ↑input ↓output total + time).

---

## 12. Client — routes, pages, API client

Routes (`App.tsx`, react-router v6, all under `<Layout/>`):
- `/` → **Dashboard** — workspace path banner (localStorage `afd:projectsRoot`, edit + save → sets
  `X-Projects-Root`), "New project" form (name + description), project cards grid (name, feature count,
  open button). Link to LLM Settings in nav.
- `/project/:projectName` → **ProjectHome** — project header, "New feature" form, feature cards
  (name, docCount, open). Breadcrumb back to Dashboard.
- `/project/:projectName/:featureName` → **FeatureWorkspace** — THE core screen (see below).
- `/settings/llm` → **LLMSetup** — provider cards (Copilot Bridge, Azure OpenAI, Claude, OpenAI,
  GitHub Copilot), per-provider credential form, "Test" + "Save" (→ `/api/config`), pick active
  `LLM_PROVIDER`.

**FeatureWorkspace layout (3 regions):**
- Left/top: **Document setup** — doc-type selector (from `/api/doc-types`; "custom" reveals a Title
  field + Instructions textarea), **Context window** textarea (the main free-text input), runner +
  model selector (from `/api/runners`).
- **Upload & reference files**: a file input supporting **multiple** files → `upload`; a checklist of
  `input/` files (+ existing generated docs) with select-all/clear; selected ones become `referenceFiles`.
- **Generate** button → `POST /api/commands/run` → open SSE stream → **StreamOutput** terminal panel
  (color by kind). Show the live **token counter** when a `usage` event arrives.
- Right/bottom: **Artifacts** — list generated `.md` files (from `files`); each has **Open** →
  opens **DocEditor** modal (view rendered markdown via MarkdownView + an Edit toggle → textarea →
  Save via `/api/docs/save`). Also a **generations/token table**.

`api/client.ts` exports an `api` object with typed wrappers for EVERY endpoint in §10, plus:
```ts
openStream(runId): EventSource  // new EventSource(`/api/stream/${runId}`)
```
and `wsHeaders()` that injects `X-Projects-Root` from `localStorage["afd:projectsRoot"]` on every call
(same pattern as reference `client.ts`).

**Components:**
- `Layout.tsx` — sidebar/nav (Dashboard, LLM Settings, Help-optional) + top bar with a server health
  pill (poll `/api/health` every 30s) + `<Outlet/>`.
- `ProjectContext.tsx` — React context holding `workspacePath` (+ setter persisting to localStorage).
- `StreamOutput.tsx` — JetBrains-Mono log panel; props `{ lines: {kind,text}[] }`; auto-scroll.
- `MarkdownView.tsx` — render markdown via `marked`; run `mermaid.run()` on ```mermaid blocks after render.
- `DocEditor.tsx` — modal: view (MarkdownView) ↔ edit (textarea) toggle, Save, Close.

---

## 13. Design tokens (`styles/app.css`, single file, dark-first)

```css
:root{
  --bg:#0f0f11; --panel:#1a1a1f; --panel-2:#15151a; --border:#2a2a35;
  --text:#e8e8f0; --muted:#6b6b80; --accent:#6366f1; --accent-hover:#4f52e0;
  --success:#22c55e; --warning:#f59e0b; --error:#ef4444;
  --font-ui:"Inter",system-ui,sans-serif; --font-mono:"JetBrains Mono",ui-monospace,monospace;
  --radius:10px;
}
```
No inline styles, no CSS modules — all classes in `app.css`. Clean, modern, generous spacing,
card surfaces `--panel`, primary buttons `--accent`. Terminal panel uses `--font-mono`.

---

## 14. launcher.js — the "Setup Page" (infra agent)

Zero-dependency Node `http` control panel on **3030** (adapt from reference `launcher.js`, trimmed):
- Start/Stop **Backend Server** (`npm run dev:server` → 8080) — track PID, show chip.
- Start/Stop **Frontend Client** (`npm run dev:client` → 5173).
- **Install Copilot Bridge** (`tools/vscode-copilot-bridge/install-bridge.ps1`) + "Open in VS Code".
- `GET /status` pings 8080/5173/3131. `GET /logs` SSE multiplexes managed-process stdout/stderr.
- Self-contained embedded HTML control panel. Header shows launcher PID. **Remove** all Claude-Code-CLI
  and Bundle-Agents controls from the reference.

`Start.bat`: `@echo off` → `node launcher.js` → open `http://localhost:3030`.

Root `package.json` scripts:
```json
{
  "scripts": {
    "install:all": "npm install && npm --prefix server install && npm --prefix client install",
    "dev:server": "npm --prefix server run dev",
    "dev:client": "npm --prefix client run dev",
    "build:client": "npm --prefix client run build",
    "build": "npm run build:client",
    "start": "npm --prefix server run start",
    "launcher": "node launcher.js"
  }
}
```

---

## 15. Acceptance

- `npm --prefix server run build`/typecheck (`npx tsc --noEmit`) → 0 errors.
- `npm --prefix client run build` → succeeds, emits `client/dist/`.
- Server boots on 8080; `GET /api/health` returns ok.
- Launcher boots on 3030 and can start/stop server & client.
- End-to-end: create project → create feature → upload a .txt/.docx → type context → pick FDD →
  Generate (copilot-bridge) → file written under `{PROJECTS_ROOT}/{project}/{feature}/fdd.md` →
  token counter populated → artifact opens in DocEditor → edit + save persists.

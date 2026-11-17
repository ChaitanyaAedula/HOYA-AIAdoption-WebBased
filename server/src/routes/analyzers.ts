import { Router } from "express";
import { promises as fs } from "node:fs";
import { join } from "node:path";

import { APP_ROOT, isFile, safeJoin, projectsRoot } from "../lib/app-paths.js";
import { startScriptRun } from "../lib/executor/script-executor.js";
import type { RunDescriptor } from "../lib/executor/llm-executor.js";
import { loadWorkspaceEnv, penv } from "../lib/workspace-env.js";

export const analyzersRouter = Router();

// Analyzer scripts live in server/scripts/analyzers. Any output they write goes to <app root>/output/analyzers.
const SCRIPTS_DIR = join(APP_ROOT, "server", "scripts", "analyzers");
const ANALYZERS_DIR = join(APP_ROOT, "output", "analyzers");
const GENERATIONS_LOG = join(ANALYZERS_DIR, ".generations.json");
const GENERATIONS_LOG_MAX = 200;

// Scripts that call an AI provider emit one line of the form
// ##AILITE-GENERATION##{"title":...,"runner":...,"model":...,"promptTokens":...,"completionTokens":...,"totalTokens":...}
// right before they finish, so the run's token usage can be recorded without the server having to
// understand each script's own AI-calling logic.
const GENERATION_SENTINEL = /^##AILITE-GENERATION##(.+)$/;

interface AnalyzerGenerationEntry {
  id: string;
  title: string;
  ts: string;
  runner: string;
  model: string | null;
  promptTokens: number;
  completionTokens: number;
  totalTokens: number;
  durationMs: number;
  result: "completed" | "failed" | "stopped";
}

function attachAnalyzerGenerationLog(descriptor: RunDescriptor, label: string): void {
  const startedAt = new Date(descriptor.startedAt).getTime();
  descriptor.emitter.once("close", () => {
    void (async () => {
      const exitEv = [...descriptor.buffer].reverse().find((e) => e.kind === "exit");
      const exitCode = exitEv?.code ?? descriptor.exitCode ?? null;
      const result: AnalyzerGenerationEntry["result"] =
        exitCode === 0 ? "completed" : exitCode === null ? "stopped" : "failed";

      let title = label;
      let runner = "powershell";
      let model: string | null = null;
      let promptTokens = 0, completionTokens = 0, totalTokens = 0;
      for (const ev of descriptor.buffer) {
        if (ev.kind !== "stdout" || !ev.data) continue;
        const m = GENERATION_SENTINEL.exec(ev.data.trim());
        if (!m) continue;
        try {
          const g = JSON.parse(m[1]) as {
            title?: string; runner?: string; model?: string | null;
            promptTokens?: number; completionTokens?: number; totalTokens?: number;
          };
          if (g.title) title = g.title;
          if (g.runner) runner = g.runner;
          if (g.model !== undefined) model = g.model;
          promptTokens = g.promptTokens ?? 0;
          completionTokens = g.completionTokens ?? 0;
          totalTokens = g.totalTokens ?? 0;
        } catch { /* ignore malformed sentinel */ }
      }

      const entry: AnalyzerGenerationEntry = {
        id: descriptor.runId,
        title,
        ts: new Date().toISOString(),
        runner,
        model,
        promptTokens,
        completionTokens,
        totalTokens,
        durationMs: Date.now() - startedAt,
        result,
      };

      let existing: { entries: AnalyzerGenerationEntry[] } = { entries: [] };
      try {
        existing = JSON.parse(await fs.readFile(GENERATIONS_LOG, "utf-8")) as { entries: AnalyzerGenerationEntry[] };
        if (!Array.isArray(existing.entries)) existing.entries = [];
      } catch { /* new log */ }
      existing.entries.push(entry);
      if (existing.entries.length > GENERATIONS_LOG_MAX) existing.entries = existing.entries.slice(-GENERATIONS_LOG_MAX);
      try {
        await fs.mkdir(ANALYZERS_DIR, { recursive: true });
        await fs.writeFile(GENERATIONS_LOG, JSON.stringify(existing, null, 2), "utf-8");
      } catch { /* best-effort */ }
    })();
  });
}

interface AnalyzerDef {
  id: string;
  label: string;
  description: string;
  script: string;
}

// To add an analyzer: add an entry here and put its script in server/scripts/analyzers.
const ANALYZERS: AnalyzerDef[] = [
  {
    id: "business-req-analyzer",
    label: "Business Requirement Analyzer",
    description:
      "Pick a Business Requirement and get an AI fit/gap, workaround and WRICEF complexity assessment.",
    script: "business-req-analyzer.ps1",
  },
  {
    id: "defect-analyzer",
    label: "Defect Analyzer",
    description:
      "Scan FUT/SIT defects and get an Excel workbook with dashboards, trend charts and pivot tables.",
    script: "defect-analyser.ps1",
  },
];

// Analyzer scripts save their findings as Markdown (.md) so they can be downloaded, previewed, and
// pasted/converted into Excel manually; other text/office formats are also accepted.
const ANALYZER_FILE_RE = /^[\w .()-]+\.(xlsx|docx|md|txt)$/;

analyzersRouter.get("/", async (_req, res) => {
  const analyzers = ANALYZERS.map(({ id, label, description, script }) => ({
    id,
    label,
    description,
    script,
    available: isFile(join(SCRIPTS_DIR, script)),
  }));

  let files: Array<{ name: string; size: number; mtime: string }> = [];
  try {
    const names = (await fs.readdir(ANALYZERS_DIR)).filter((n) => ANALYZER_FILE_RE.test(n));
    files = await Promise.all(
      names.map(async (name) => {
        const st = await fs.stat(join(ANALYZERS_DIR, name));
        return { name, size: st.size, mtime: st.mtime.toISOString() };
      }),
    );
    files.sort((a, b) => b.mtime.localeCompare(a.mtime));
  } catch { /* no Analyzers folder yet */ }

  res.json({ scriptsDir: SCRIPTS_DIR, analyzers, files });
});

analyzersRouter.post("/run", (req, res) => {
  const body = req.body as { analyzerId?: string; model?: string };
  const def = ANALYZERS.find((a) => a.id === body?.analyzerId);
  if (!def) {
    res.status(400).json({ error: "Unknown analyzer." });
    return;
  }
  const scriptPath = join(SCRIPTS_DIR, def.script);
  if (!isFile(scriptPath)) {
    res.status(404).json({ error: `Script not found: ${scriptPath}` });
    return;
  }
  // Both analyzer scripts accept an optional -Model override (default gpt-4o). An explicit
  // request model wins; otherwise fall back to the "Default LLM model" set on the LLM Settings
  // page (COPILOT_BRIDGE_MODEL_FAMILY), and finally to the script's own built-in default.
  const settings = loadWorkspaceEnv(projectsRoot(res.locals.projectsRoot as string | undefined));
  const model = body.model?.trim() || penv("COPILOT_BRIDGE_MODEL_FAMILY", settings)?.trim();
  const args = model ? ["-Model", model] : [];
  const run = startScriptRun({ scriptPath, cwd: SCRIPTS_DIR, args });
  attachAnalyzerGenerationLog(run, def.label);
  res.json({ runId: run.runId, startedAt: run.startedAt });
});

analyzersRouter.get("/generations", async (_req, res) => {
  try {
    const raw = JSON.parse(await fs.readFile(GENERATIONS_LOG, "utf-8")) as { entries: AnalyzerGenerationEntry[] };
    res.json({ entries: Array.isArray(raw.entries) ? raw.entries : [] });
  } catch {
    res.json({ entries: [] });
  }
});

analyzersRouter.get("/files/:name", (req, res) => {
  const name = req.params.name;
  if (!ANALYZER_FILE_RE.test(name)) {
    res.status(400).json({ error: "Invalid file name." });
    return;
  }
  try {
    const abs = safeJoin(ANALYZERS_DIR, name);
    if (!isFile(abs)) {
      res.status(404).json({ error: "File not found." });
      return;
    }
    res.download(abs, name);
  } catch (err) {
    res.status(400).json({ error: String(err) });
  }
});

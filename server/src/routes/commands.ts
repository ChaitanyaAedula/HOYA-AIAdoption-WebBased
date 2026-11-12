import { Router } from "express";
import { promises as fs } from "node:fs";
import { join, resolve } from "node:path";

import { projectsRoot, projectRoot } from "../lib/app-paths.js";
import { loadWorkspaceEnv } from "../lib/workspace-env.js";
import { extractText } from "../lib/office-reader.js";
import { startLlmRun, getLlmRun, type Runner, type RunDescriptor } from "../lib/executor/llm-executor.js";

export const commandsRouter = Router();

const PROJECT_RE = /^[a-z0-9][a-z0-9-]*$/;
const FEATURE_RE = /^[a-z0-9][a-z0-9-_]*$/;

const LLM_RUNNERS = new Set<Runner>(["azure-openai", "claude", "openai", "github-copilot", "copilot-bridge"]);

interface RunBody {
  project: string;
  feature: string;
  docType: string;
  contextNote?: string;
  referenceFiles?: string[];
  runner?: string;
  model?: string;
}

interface GenerationEntry {
  id: string;
  docType: string;
  title?: string;
  ts: string;
  runner: string;
  model: string | null;
  promptTokens: number;
  completionTokens: number;
  totalTokens: number;
  durationMs: number;
  result: "completed" | "failed" | "stopped";
  files: string[];
}

// Resolve a projects/-relative reference path onto the effective projects root.
function resolveReferencePath(relPath: string, overrideRoot?: string): string {
  const root = resolve(projectsRoot(overrideRoot));
  const stripped = relPath.replace(/\\/g, "/").replace(/^projects\/?/, "");
  const abs = resolve(join(root, stripped));
  if (abs !== root && !abs.startsWith(root + "/") && !abs.startsWith(root + "\\")) {
    throw new Error(`Path traversal detected: ${relPath}`);
  }
  return abs;
}

function attachGenerationLog(
  descriptor: RunDescriptor,
  featureDir: string,
  body: RunBody,
  runner: string,
  model: string | null,
): void {
  const startedAt = new Date(descriptor.startedAt).getTime();
  descriptor.emitter.once("close", () => {
    void (async () => {
      const usageEv = [...descriptor.buffer].reverse().find(e => e.kind === "usage");
      const exitEv = [...descriptor.buffer].reverse().find(e => e.kind === "exit");
      const exitCode = exitEv?.code ?? descriptor.exitCode ?? null;
      const result: GenerationEntry["result"] =
        exitCode === 0 ? "completed" : exitCode === null ? "stopped" : "failed";

      let promptTokens = 0, completionTokens = 0, totalTokens = 0;
      if (usageEv?.data) {
        try {
          const u = JSON.parse(usageEv.data) as { promptTokens: number; completionTokens: number; totalTokens: number };
          promptTokens = u.promptTokens; completionTokens = u.completionTokens; totalTokens = u.totalTokens;
        } catch { /* ignore */ }
      }

      // Parse written file paths from info "✓ Wrote:" lines.
      const files: string[] = [];
      for (const ev of descriptor.buffer) {
        if (ev.kind !== "info" || !ev.data) continue;
        const m = /✓ Wrote:\s*(.+)\s*$/.exec(ev.data);
        if (m) files.push(m[1].trim());
      }

      const entry: GenerationEntry = {
        id: descriptor.runId,
        docType: body.docType,
        ts: new Date().toISOString(),
        runner,
        model,
        promptTokens,
        completionTokens,
        totalTokens,
        durationMs: Date.now() - startedAt,
        result,
        files,
      };

      const logFile = join(featureDir, ".generations.json");
      let existing: { entries: GenerationEntry[] } = { entries: [] };
      try {
        existing = JSON.parse(await fs.readFile(logFile, "utf-8")) as { entries: GenerationEntry[] };
        if (!Array.isArray(existing.entries)) existing.entries = [];
      } catch { /* new log */ }
      existing.entries.push(entry);
      try {
        await fs.mkdir(featureDir, { recursive: true });
        await fs.writeFile(logFile, JSON.stringify(existing, null, 2), "utf-8");
      } catch { /* best-effort */ }
    })();
  });
}

commandsRouter.post("/run", async (req, res) => {
  try {
    const body = (req.body ?? {}) as RunBody;
    if (!body.project || !PROJECT_RE.test(body.project)) {
      res.status(400).json({ error: "Invalid or missing project." });
      return;
    }
    if (!body.feature || !FEATURE_RE.test(body.feature)) {
      res.status(400).json({ error: "Invalid or missing feature." });
      return;
    }
    if (!body.docType || typeof body.docType !== "string") {
      res.status(400).json({ error: "Missing docType." });
      return;
    }

    const override = res.locals.projectsRoot as string | undefined;
    const settings = loadWorkspaceEnv(projectsRoot(override)) as Record<string, string>;

    // Default runner from workspace .env LLM_PROVIDER, else copilot-bridge.
    const envProvider = settings.LLM_PROVIDER ?? process.env.LLM_PROVIDER;
    const runnerCandidate = (body.runner ?? envProvider ?? "copilot-bridge") as Runner;
    const runner: Runner = LLM_RUNNERS.has(runnerCandidate) ? runnerCandidate : "copilot-bridge";

    // Read reference file texts.
    const referenceTexts: Array<{ path: string; text: string }> = [];
    for (const relPath of body.referenceFiles ?? []) {
      if (typeof relPath !== "string" || !relPath) continue;
      try {
        const abs = resolveReferencePath(relPath, override);
        const text = await extractText(abs);
        referenceTexts.push({ path: relPath, text });
      } catch (e) {
        referenceTexts.push({ path: relPath, text: `[unreadable: ${String(e)}]` });
      }
    }

    const descriptor = startLlmRun({
      runner,
      model: body.model,
      project: body.project,
      feature: body.feature,
      docType: body.docType,
      contextNote: body.contextNote,
      referenceTexts,
      projectsRoot: override,
      settings,
    });

    const featureDir = join(projectRoot(body.project, override), body.feature);
    attachGenerationLog(descriptor, featureDir, body, runner, body.model ?? null);

    res.json({
      runId: descriptor.runId,
      startedAt: descriptor.startedAt,
      runner,
      model: body.model ?? null,
    });
  } catch (err) {
    res.status(500).json({ error: String(err) });
  }
});

commandsRouter.post("/:runId/stop", (req, res) => {
  const run = getLlmRun(req.params.runId);
  if (!run) {
    res.status(404).json({ error: `Run not found: ${req.params.runId}` });
    return;
  }
  run.abort();
  res.json({ ok: true });
});

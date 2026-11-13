import { Router } from "express";
import { promises as fs } from "node:fs";
import { join } from "node:path";

import { APP_ROOT, isFile, safeJoin } from "../lib/app-paths.js";
import { startScriptRun } from "../lib/executor/script-executor.js";

export const analyzersRouter = Router();

// Analyzer scripts live alongside the ADO report scripts. Any output they write goes to ./Analyzers.
const SCRIPTS_DIR = join(APP_ROOT, "tools", "ado-reports");
const ANALYZERS_DIR = join(SCRIPTS_DIR, "Analyzers");

interface AnalyzerDef {
  id: string;
  label: string;
  description: string;
  script: string;
}

// To add an analyzer: add an entry here and put its script in tools/ado-reports.
const ANALYZERS: AnalyzerDef[] = [
  {
    id: "business-req-analyzer",
    label: "Business Requirement Analyzer",
    description:
      "Pick a Business Requirement from Azure DevOps and get an AI fit/gap, workaround and WRICEF complexity analysis.",
    script: "BusinessReqAnalyzer.ps1",
  },
  {
    id: "defect-analyzer",
    label: "Defect Analyzer",
    description:
      "Analyze FUT and SIT bugs from Azure DevOps and generate an Excel workbook with phase dashboards, charts and pivot tables.",
    script: "defectAnalyser.ps1",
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
  const def = ANALYZERS.find((a) => a.id === (req.body as { analyzerId?: string })?.analyzerId);
  if (!def) {
    res.status(400).json({ error: "Unknown analyzer." });
    return;
  }
  const scriptPath = join(SCRIPTS_DIR, def.script);
  if (!isFile(scriptPath)) {
    res.status(404).json({ error: `Script not found: ${scriptPath}` });
    return;
  }
  const run = startScriptRun({ scriptPath, cwd: SCRIPTS_DIR });
  res.json({ runId: run.runId, startedAt: run.startedAt });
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

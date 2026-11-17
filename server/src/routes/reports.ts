import { Router } from "express";
import { promises as fs } from "node:fs";
import { join } from "node:path";

import { APP_ROOT, isFile, safeJoin } from "../lib/app-paths.js";
import { startScriptRun } from "../lib/executor/script-executor.js";
import type { RunDescriptor } from "../lib/executor/llm-executor.js";

export const reportsRouter = Router();

// Drop the ADO PowerShell scripts here. They write their output to <app root>/output/reports.
const SCRIPTS_DIR = join(APP_ROOT, "server", "scripts", "reports");
const REPORTS_DIR = join(APP_ROOT, "output", "reports");
let statusRun: RunDescriptor | undefined;

reportsRouter.get("/status", async (_req, res, next) => {
  try {
    let report: unknown = null;
    try {
      report = JSON.parse(await fs.readFile(join(REPORTS_DIR, "DailyStatus.json"), "utf8"));
      if (!report || typeof report !== "object" || !("schemaVersion" in report) || report.schemaVersion !== 1
        || !("sheets" in report) || !Array.isArray(report.sheets) || report.sheets.length !== 4) {
        throw new Error("Invalid Daily Status snapshot. Refresh to regenerate it.");
      }
    } catch (err) {
      if (!(err instanceof Error && "code" in err && err.code === "ENOENT")) throw err;
    }
    res.setHeader("Cache-Control", "no-store");
    res.json({
      report,
      run: statusRun ? {
        runId: statusRun.runId,
        startedAt: statusRun.startedAt,
        endedAt: statusRun.endedAt ?? null,
        exitCode: statusRun.exitCode ?? null,
        lines: statusRun.buffer.filter((event) => event.data).slice(-12).map((event) => ({
          kind: event.kind, text: event.data,
        })),
      } : null,
    });
  } catch (err) { next(err); }
});

reportsRouter.post("/status/refresh", (_req, res, next) => {
  try {
    if (statusRun && !statusRun.endedAt) {
      res.status(409).json({ error: "A status refresh is already running. Its progress is shown on the Status page." });
      return;
    }
    const scriptPath = join(SCRIPTS_DIR, "daily-status.ps1");
    if (!isFile(scriptPath)) {
      res.status(404).json({ error: "daily-status.ps1 is missing." });
      return;
    }
    statusRun = startScriptRun({ scriptPath, cwd: SCRIPTS_DIR });
    res.json({ runId: statusRun.runId, startedAt: statusRun.startedAt });
  } catch (err) { next(err); }
});

interface ReportDef {
  id: string;
  label: string;
  description: string;
  script: string;
}

// To add a report: add an entry here and put its script in server/scripts/reports.
const REPORTS: ReportDef[] = [
  {
    id: "test",
    label: "Test Report",
    description: "Track overall, area-wise and end-to-end test progress in an Excel report.",
    script: "test-report.ps1",
  },
  {
    id: "deployment-notes",
    label: "Deployment Notes",
    description: "Review planned changes and check-in authors in Excel, with deployment notes in Word.",
    script: "auto-deployment-note.ps1",
  },
  {
    id: "release-notes",
    label: "Release Notes",
    description: "Review pipeline runs and linked changes in Excel, with release notes in Word.",
    script: "auto-release-note.ps1",
  },
  {
    id: "car-report-helper",
    label: "CAR Report Helper",
    description: "Find object authors, projects, PBI owners, area paths and FUT waves in Excel.",
    script: "car-report-helper.ps1",
  },
];

// Reports write .xlsx; auto-release-note.ps1 also writes <Pipeline>_RelNotes_<timestamp>.docx.
const REPORT_FILE_RE = /^[\w .()-]+\.(xlsx|docx)$/;

reportsRouter.get("/", async (_req, res) => {
  const reports = REPORTS.map(({ id, label, description, script }) => ({
    id,
    label,
    description,
    script,
    available: isFile(join(SCRIPTS_DIR, script)),
  }));

  let files: Array<{ name: string; size: number; mtime: string }> = [];
  try {
    const names = (await fs.readdir(REPORTS_DIR)).filter((n) => REPORT_FILE_RE.test(n) && !n.endsWith(".tmp.xlsx"));
    files = await Promise.all(
      names.map(async (name) => {
        const st = await fs.stat(join(REPORTS_DIR, name));
        return { name, size: st.size, mtime: st.mtime.toISOString() };
      }),
    );
    files.sort((a, b) => b.mtime.localeCompare(a.mtime));
  } catch { /* no Reports folder yet */ }

  res.json({ scriptsDir: SCRIPTS_DIR, reports, files });
});

reportsRouter.post("/run", (req, res) => {
  const def = REPORTS.find((r) => r.id === (req.body as { reportId?: string })?.reportId);
  if (!def) {
    res.status(400).json({ error: "Unknown report." });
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

reportsRouter.get("/files/:name", (req, res) => {
  const name = req.params.name;
  if (!REPORT_FILE_RE.test(name)) {
    res.status(400).json({ error: "Invalid file name." });
    return;
  }
  try {
    const abs = safeJoin(REPORTS_DIR, name);
    if (!isFile(abs)) {
      res.status(404).json({ error: "File not found." });
      return;
    }
    res.download(abs, name);
  } catch (err) {
    res.status(400).json({ error: String(err) });
  }
});

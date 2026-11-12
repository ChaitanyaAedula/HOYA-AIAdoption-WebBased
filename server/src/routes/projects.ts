import { Router } from "express";
import { promises as fs } from "node:fs";
import { basename, join } from "node:path";

import { projectsRoot, projectRoot, isDir, isFile } from "../lib/app-paths.js";
import { writeUploadedFile } from "../lib/filesystem.js";

export const projectsRouter = Router();

const PROJECT_RE = /^[a-z0-9][a-z0-9-]*$/;
const FEATURE_RE = /^[a-z0-9][a-z0-9-_]*$/;

function wsRoot(res: import("express").Response): string {
  return projectsRoot(res.locals.projectsRoot as string | undefined);
}
function wsProjectDir(res: import("express").Response, name: string): string {
  return projectRoot(name, res.locals.projectsRoot as string | undefined);
}

interface FileItem { name: string; path: string; size: number; mtime?: string }

async function readJson<T>(file: string): Promise<T | null> {
  try { return JSON.parse(await fs.readFile(file, "utf-8")) as T; } catch { return null; }
}

async function countFeatures(projectDir: string): Promise<number> {
  try {
    const entries = await fs.readdir(projectDir, { withFileTypes: true });
    let n = 0;
    for (const e of entries) {
      if (!e.isDirectory() || e.name.startsWith(".")) continue;
      if (isFile(join(projectDir, e.name, "feature.json"))) n++;
    }
    return n;
  } catch { return 0; }
}

async function countDocs(featureDir: string): Promise<number> {
  try {
    const entries = await fs.readdir(featureDir, { withFileTypes: true });
    return entries.filter(e => e.isFile() && e.name.toLowerCase().endsWith(".md")).length;
  } catch { return 0; }
}

// ── Projects ───────────────────────────────────────────────────────────────

projectsRouter.get("/", async (_req, res) => {
  try {
    const root = wsRoot(res);
    if (!isDir(root)) { res.json({ projects: [] }); return; }
    const entries = await fs.readdir(root, { withFileTypes: true });
    const projects = [];
    for (const e of entries) {
      if (!e.isDirectory() || e.name.startsWith(".")) continue;
      const dir = join(root, e.name);
      const meta = await readJson<{ name?: string; description?: string; created?: string }>(join(dir, "project.json"));
      projects.push({
        name: e.name,
        description: meta?.description,
        features: await countFeatures(dir),
        created: meta?.created,
      });
    }
    projects.sort((a, b) => a.name.localeCompare(b.name));
    res.json({ projects });
  } catch (err) { res.status(500).json({ error: String(err) }); }
});

projectsRouter.post("/", async (req, res) => {
  try {
    const { name, description } = (req.body ?? {}) as { name?: string; description?: string };
    if (!name || !PROJECT_RE.test(name)) {
      res.status(400).json({ error: "Invalid project name. Use ^[a-z0-9][a-z0-9-]*$" });
      return;
    }
    const dir = wsProjectDir(res, name);
    if (isDir(dir)) { res.status(409).json({ error: `Project already exists: ${name}` }); return; }
    await fs.mkdir(dir, { recursive: true });
    const meta = { name, description: description ?? "", created: new Date().toISOString() };
    await fs.writeFile(join(dir, "project.json"), JSON.stringify(meta, null, 2), "utf-8");
    res.json({ ok: true, name });
  } catch (err) { res.status(500).json({ error: String(err) }); }
});

projectsRouter.get("/:name", async (req, res) => {
  try {
    const { name } = req.params;
    if (!PROJECT_RE.test(name)) { res.status(400).json({ error: "Invalid project name." }); return; }
    const dir = wsProjectDir(res, name);
    if (!isDir(dir)) { res.status(404).json({ error: `Project not found: ${name}` }); return; }
    const meta = await readJson<{ name?: string; description?: string; created?: string }>(join(dir, "project.json"));
    const entries = await fs.readdir(dir, { withFileTypes: true });
    const features = [];
    for (const e of entries) {
      if (!e.isDirectory() || e.name.startsWith(".")) continue;
      if (isFile(join(dir, e.name, "feature.json"))) features.push(e.name);
    }
    features.sort();
    res.json({ name, description: meta?.description, created: meta?.created, features });
  } catch (err) { res.status(500).json({ error: String(err) }); }
});

// ── Features ─────────────────────────────────────────────────────────────────

projectsRouter.get("/:name/features", async (req, res) => {
  try {
    const { name } = req.params;
    if (!PROJECT_RE.test(name)) { res.status(400).json({ error: "Invalid project name." }); return; }
    const dir = wsProjectDir(res, name);
    if (!isDir(dir)) { res.status(404).json({ error: `Project not found: ${name}` }); return; }
    const entries = await fs.readdir(dir, { withFileTypes: true });
    const features = [];
    for (const e of entries) {
      if (!e.isDirectory() || e.name.startsWith(".")) continue;
      const featureDir = join(dir, e.name);
      const meta = await readJson<{ name?: string; created?: string }>(join(featureDir, "feature.json"));
      if (!meta) continue;
      features.push({ name: e.name, created: meta.created, docCount: await countDocs(featureDir) });
    }
    features.sort((a, b) => a.name.localeCompare(b.name));
    res.json({ features });
  } catch (err) { res.status(500).json({ error: String(err) }); }
});

projectsRouter.post("/:name/features", async (req, res) => {
  try {
    const { name } = req.params;
    if (!PROJECT_RE.test(name)) { res.status(400).json({ error: "Invalid project name." }); return; }
    const projectDir = wsProjectDir(res, name);
    if (!isDir(projectDir)) { res.status(404).json({ error: `Project not found: ${name}` }); return; }
    const { featureName } = (req.body ?? {}) as { featureName?: string };
    if (!featureName || !FEATURE_RE.test(featureName)) {
      res.status(400).json({ error: "Invalid feature slug. Use ^[a-z0-9][a-z0-9-_]*$" });
      return;
    }
    const featureDir = join(projectDir, featureName);
    if (isDir(featureDir)) { res.status(409).json({ error: `Feature already exists: ${featureName}` }); return; }
    await fs.mkdir(join(featureDir, "input"), { recursive: true });
    const meta = { name: featureName, created: new Date().toISOString() };
    await fs.writeFile(join(featureDir, "feature.json"), JSON.stringify(meta, null, 2), "utf-8");
    res.json({ ok: true, feature: featureName });
  } catch (err) { res.status(500).json({ error: String(err) }); }
});

// ── Upload ───────────────────────────────────────────────────────────────────

projectsRouter.post("/:name/features/:feature/upload", async (req, res) => {
  try {
    const { name, feature } = req.params;
    if (!PROJECT_RE.test(name)) { res.status(400).json({ error: "Invalid project name." }); return; }
    if (!FEATURE_RE.test(feature)) { res.status(400).json({ error: "Invalid feature slug." }); return; }
    const featureDir = join(wsProjectDir(res, name), feature);
    if (!isDir(featureDir)) { res.status(404).json({ error: `Feature not found: ${feature}` }); return; }

    const { files } = (req.body ?? {}) as { files?: Array<{ filename?: string; content?: string }> };
    if (!Array.isArray(files) || files.length === 0) {
      res.status(400).json({ error: "Missing files array." });
      return;
    }
    const inputDir = join(featureDir, "input");
    const written: string[] = [];
    for (const f of files) {
      if (!f?.filename || typeof f.content !== "string") continue;
      const safeName = basename(f.filename);
      const result = await writeUploadedFile(safeName, f.content, inputDir);
      written.push(result.name);
    }
    res.json({ ok: true, written });
  } catch (err) { res.status(500).json({ error: String(err) }); }
});

// ── Files (inputs + generated) ───────────────────────────────────────────────

projectsRouter.get("/:name/features/:feature/files", async (req, res) => {
  try {
    const { name, feature } = req.params;
    if (!PROJECT_RE.test(name)) { res.status(400).json({ error: "Invalid project name." }); return; }
    if (!FEATURE_RE.test(feature)) { res.status(400).json({ error: "Invalid feature slug." }); return; }
    const featureDir = join(wsProjectDir(res, name), feature);
    if (!isDir(featureDir)) { res.status(404).json({ error: `Feature not found: ${feature}` }); return; }

    const relBase = `projects/${name}/${feature}`;
    const inputs: FileItem[] = [];
    const generated: FileItem[] = [];

    const inputDir = join(featureDir, "input");
    if (isDir(inputDir)) {
      const entries = await fs.readdir(inputDir, { withFileTypes: true });
      for (const e of entries) {
        if (!e.isFile()) continue;
        const stat = await fs.stat(join(inputDir, e.name));
        inputs.push({ name: e.name, path: `${relBase}/input/${e.name}`, size: stat.size, mtime: stat.mtime.toISOString() });
      }
    }

    const topEntries = await fs.readdir(featureDir, { withFileTypes: true });
    for (const e of topEntries) {
      if (!e.isFile() || !e.name.toLowerCase().endsWith(".md")) continue;
      const stat = await fs.stat(join(featureDir, e.name));
      generated.push({ name: e.name, path: `${relBase}/${e.name}`, size: stat.size, mtime: stat.mtime.toISOString() });
    }

    inputs.sort((a, b) => a.name.localeCompare(b.name));
    generated.sort((a, b) => a.name.localeCompare(b.name));
    res.json({ inputs, generated });
  } catch (err) { res.status(500).json({ error: String(err) }); }
});

// ── Generations log ──────────────────────────────────────────────────────────

projectsRouter.get("/:name/features/:feature/generations", async (req, res) => {
  try {
    const { name, feature } = req.params;
    if (!PROJECT_RE.test(name)) { res.status(400).json({ error: "Invalid project name." }); return; }
    if (!FEATURE_RE.test(feature)) { res.status(400).json({ error: "Invalid feature slug." }); return; }
    const featureDir = join(wsProjectDir(res, name), feature);
    const logFile = join(featureDir, ".generations.json");
    const log = await readJson<{ entries?: unknown[] }>(logFile);
    res.json({ entries: log?.entries ?? [] });
  } catch (err) { res.status(500).json({ error: String(err) }); }
});

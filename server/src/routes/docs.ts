import { Router } from "express";
import { listDir, readTextFile, writeTextFile } from "../lib/filesystem.js";

export const docsRouter = Router();

docsRouter.get("/content", async (req, res) => {
  try {
    const rel = String(req.query.path ?? "");
    if (!rel) { res.status(400).json({ error: "Missing path query param." }); return; }
    const overrideRoot = res.locals.projectsRoot as string | undefined;
    const result = await readTextFile(rel, overrideRoot);
    res.json({ path: rel, ...result });
  } catch (err) {
    res.status(400).json({ error: String(err) });
  }
});

docsRouter.get("/tree", async (req, res) => {
  try {
    const root = String(req.query.root ?? "projects");
    const recursive = req.query.recursive === "true";
    const overrideRoot = res.locals.projectsRoot as string | undefined;
    const nodes = await listDir(root, overrideRoot, recursive);
    res.json({ root, nodes });
  } catch (err) {
    res.status(400).json({ error: String(err) });
  }
});

docsRouter.post("/save", async (req, res) => {
  try {
    const { path: relPath, content } = req.body as { path?: string; content?: string };
    if (!relPath || content === undefined) {
      res.status(400).json({ error: "Missing path or content." });
      return;
    }
    const overrideRoot = res.locals.projectsRoot as string | undefined;
    await writeTextFile(relPath, content, overrideRoot);
    res.json({ ok: true, path: relPath });
  } catch (err) {
    res.status(400).json({ error: String(err) });
  }
});

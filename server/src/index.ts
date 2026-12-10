import cors from "cors";
import express from "express";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { existsSync, promises as fsp } from "node:fs";
import { timingSafeEqual } from "node:crypto";

import { logger } from "./lib/logger.js";
import { projectsRoot } from "./lib/app-paths.js";
import { configRouter } from "./routes/config.js";
import { runnersRouter } from "./routes/runners.js";
import { projectsRouter } from "./routes/projects.js";
import { doctypesRouter } from "./routes/doctypes.js";
import { commandsRouter } from "./routes/commands.js";
import { streamRouter } from "./routes/stream.js";
import { docsRouter } from "./routes/docs.js";
import { reportsRouter } from "./routes/reports.js";
import { analyzersRouter } from "./routes/analyzers.js";

const __dirname = dirname(fileURLToPath(import.meta.url));

const PORT = Number(process.env.PORT ?? 8080);

function main(): void {
  const app = express();

  // Optional passcode gate for hosted deployments: set APP_PASSCODE to enable.
  // Uses HTTP Basic auth (any username, the passcode as the password); the browser
  // prompts once and then sends it with every request, including streaming ones.
  const passcode = process.env.APP_PASSCODE;
  if (passcode) {
    const expected = Buffer.from(passcode);
    app.use((req, res, next) => {
      if (req.path === "/api/ping") return next(); // unauthenticated liveness probe
      const header = req.headers.authorization ?? "";
      if (header.startsWith("Basic ")) {
        const decoded = Buffer.from(header.slice(6), "base64").toString("utf-8");
        const given = Buffer.from(decoded.slice(decoded.indexOf(":") + 1));
        if (given.length === expected.length && timingSafeEqual(given, expected)) return next();
      }
      res.set("WWW-Authenticate", 'Basic realm="HOYA-AI-Adoption", charset="UTF-8"');
      res.status(401).send("Passcode required.");
    });
  }

  app.get("/api/ping", (_req, res) => { res.json({ ok: true }); });
  app.use(cors());
  // Uploads arrive base64-encoded in JSON bodies.
  app.use(express.json({ limit: "25mb" }));

  app.get("/api/health", async (_req, res) => {
    const wsRoot = projectsRoot();
    const wsEnvPath = join(wsRoot, ".env");
    let wsProvider = "";
    try {
      const text = await fsp.readFile(wsEnvPath, "utf-8").catch(() => "");
      for (const line of text.split("\n")) {
        const m = /^LLM_PROVIDER=(.+)$/.exec(line.trim());
        if (m) { wsProvider = m[1]; break; }
      }
    } catch { /* ignore */ }
    res.json({
      ok: true,
      provider: wsProvider || process.env.LLM_PROVIDER || "not set",
      defaultProjectsRoot: wsRoot,
      workspaceEnv: wsEnvPath,
    });
  });

  app.use("/api/config", configRouter);
  app.use("/api/runners", runnersRouter);
  app.use("/api/projects", projectsRouter);
  app.use("/api/doc-types", doctypesRouter);
  app.use("/api/commands", commandsRouter);
  app.use("/api/stream", streamRouter);
  app.use("/api/docs", docsRouter);
  app.use("/api/reports", reportsRouter);
  app.use("/api/analyzers", analyzersRouter);

  // Serve the built client if present (server/src → ../../client/dist).
  const clientDist = join(__dirname, "..", "..", "client", "dist");
  if (existsSync(clientDist)) {
    app.use(express.static(clientDist));
    app.get(/^(?!\/api).*/, (_req, res) => res.sendFile(join(clientDist, "index.html")));
  }

  // JSON 404 for unmatched /api routes.
  app.use("/api", (_req, res) => res.status(404).json({ error: "Not found." }));

  // Global JSON error handler.
  // eslint-disable-next-line @typescript-eslint/no-unused-vars
  app.use((err: unknown, _req: express.Request, res: express.Response, _next: express.NextFunction) => {
    const msg = err instanceof Error ? err.message : String(err);
    logger.error("unhandled server error", { msg });
    if (!res.headersSent) res.status(500).json({ error: msg });
  });

  app.listen(PORT, () => {
    logger.info("HOYA-AI-Adoption server listening", { port: PORT, url: `http://localhost:${PORT}` });
    console.log(`\nHOYA-AI-Adoption server listening on http://localhost:${PORT}\n`);
  });
}

main();

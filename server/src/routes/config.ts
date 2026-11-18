import { Router } from "express";
import { join } from "node:path";
import { readFileSync } from "node:fs";
import fetch from "node-fetch";

import { APP_ROOT, projectsRoot } from "../lib/app-paths.js";
import { loadWorkspaceEnv, saveWorkspaceEnv } from "../lib/workspace-env.js";

export const configRouter = Router();

// Known ConfigMap keys (SPEC §10). Arbitrary string keys are also accepted.
const CONFIG_KEYS = [
  "LLM_PROVIDER",
  "AZURE_OPENAI_ENDPOINT",
  "AZURE_OPENAI_DEPLOYMENT",
  "AZURE_OPENAI_API_VERSION",
  "AZURE_OPENAI_MAX_TOKENS",
  "AZURE_OPENAI_API_KEY",
  "ANTHROPIC_MODEL",
  "ANTHROPIC_MAX_TOKENS",
  "ANTHROPIC_API_KEY",
  "OPENAI_MODEL",
  "OPENAI_MAX_TOKENS",
  "OPENAI_API_KEY",
  "COPILOT_BRIDGE_URL",
  "COPILOT_BRIDGE_MODEL_FAMILY",
  "GITHUB_COPILOT_MODEL",
];

function wsRoot(res: import("express").Response): string {
  return projectsRoot(res.locals.projectsRoot as string | undefined);
}

// Pulls a `$Name = "value"` / `$Name = 'value'` assignment out of a PowerShell script's source.
// These connection details (ADO org/project, SharePoint site/library) are hardcoded script
// parameters/variables rather than workspace settings, so this just reads them back for display.
function extractPs1Value(filePath: string, varName: string): string | undefined {
  try {
    const text = readFileSync(filePath, "utf-8");
    const m = new RegExp(`\\$${varName}\\s*=\\s*['"]([^'"]*)['"]`).exec(text);
    return m?.[1];
  } catch {
    return undefined;
  }
}

// Reads a `Key = 'value'` entry from deployment-settings.psd1 (the key is not prefixed with `$`).
function extractSettingsValue(filePath: string, key: string): string | undefined {
  try {
    const text = readFileSync(filePath, "utf-8");
    const m = new RegExp(`^\\s*${key}\\s*=\\s*['"]([^'"]*)['"]`, "m").exec(text);
    return m?.[1];
  } catch {
    return undefined;
  }
}

configRouter.get("/connections", (_req, res) => {
  const adoConfigPath = join(APP_ROOT, "server", "scripts", "reports", "ado-config.ps1");
  const settingsPath = join(APP_ROOT, "server", "scripts", "config", "deployment-settings.psd1");
  res.json({
    adoOrganization: extractPs1Value(adoConfigPath, "Organization"),
    adoProject: extractPs1Value(adoConfigPath, "Project"),
    sharePointSiteUrl: extractSettingsValue(settingsPath, "SiteUrl"),
    changesetLibraryName: extractSettingsValue(settingsPath, "ListName"),
  });
});

configRouter.get("/", (_req, res) => {
  const root = wsRoot(res);
  const settings = loadWorkspaceEnv(root);
  const config: Record<string, string | undefined> = {};
  // Include the known keys (even when unset) plus any extra keys found in .env.
  for (const key of CONFIG_KEYS) {
    config[key] = settings[key] ?? process.env[key];
  }
  for (const [key, value] of Object.entries(settings)) {
    if (!(key in config)) config[key] = value;
  }
  res.json({ config, workspaceEnv: join(root, ".env") });
});

configRouter.post("/", (req, res) => {
  try {
    const updates = (req.body ?? {}) as Record<string, string>;
    const patch: Record<string, string> = {};
    for (const [key, value] of Object.entries(updates)) {
      if (typeof key !== "string" || !/^[A-Za-z_][A-Za-z0-9_]*$/.test(key)) continue;
      patch[key] = value == null ? "" : String(value);
    }
    const root = wsRoot(res);
    saveWorkspaceEnv(root, patch);
    res.json({ ok: true, message: `Configuration saved to ${join(root, ".env")}` });
  } catch (err) {
    res.status(500).json({ error: String(err) });
  }
});

configRouter.post("/test", async (req, res) => {
  const body = (req.body ?? {}) as { provider?: string; settings?: Record<string, string> };
  const root = wsRoot(res);
  const wsSettings = loadWorkspaceEnv(root);
  const s = body.settings ?? {};
  const env = (key: string): string | undefined => s[key] ?? wsSettings[key] ?? process.env[key];
  const provider = (body.provider ?? env("LLM_PROVIDER") ?? "").toLowerCase();

  try {
    if (provider === "azure-openai") {
      const endpoint = env("AZURE_OPENAI_ENDPOINT")?.replace(/\/$/, "");
      const deployment = env("AZURE_OPENAI_DEPLOYMENT");
      const apiVersion = env("AZURE_OPENAI_API_VERSION") ?? "2024-02-01";
      const apiKey = env("AZURE_OPENAI_API_KEY");
      if (!endpoint || !deployment || !apiKey) {
        res.json({ ok: false, provider, message: "Missing AZURE_OPENAI_ENDPOINT, AZURE_OPENAI_DEPLOYMENT, or AZURE_OPENAI_API_KEY." });
        return;
      }
      const url = `${endpoint}/openai/deployments/${deployment}/chat/completions?api-version=${apiVersion}`;
      const r = await fetch(url, {
        method: "POST",
        headers: { "Content-Type": "application/json", "api-key": apiKey },
        body: JSON.stringify({ messages: [{ role: "user", content: "ping" }], max_tokens: 1 }),
      });
      if (!r.ok) { const t = await r.text(); res.json({ ok: false, provider, message: `Azure OpenAI returned HTTP ${r.status}: ${t.slice(0, 200)}` }); return; }
      res.json({ ok: true, provider, message: `Azure OpenAI connection OK (deployment: ${deployment})` });

    } else if (provider === "claude") {
      const apiKey = env("ANTHROPIC_API_KEY");
      const model = env("ANTHROPIC_MODEL") ?? "claude-haiku-4-5-20251001";
      if (!apiKey) { res.json({ ok: false, provider, message: "Missing ANTHROPIC_API_KEY." }); return; }
      const r = await fetch("https://api.anthropic.com/v1/messages", {
        method: "POST",
        headers: { "Content-Type": "application/json", "x-api-key": apiKey, "anthropic-version": "2023-06-01" },
        body: JSON.stringify({ model, max_tokens: 1, messages: [{ role: "user", content: "ping" }] }),
      });
      if (!r.ok) { const t = await r.text(); res.json({ ok: false, provider, message: `Anthropic returned HTTP ${r.status}: ${t.slice(0, 200)}` }); return; }
      res.json({ ok: true, provider, message: `Anthropic connection OK (model: ${model})` });

    } else if (provider === "openai") {
      const apiKey = env("OPENAI_API_KEY");
      const model = env("OPENAI_MODEL") ?? "gpt-4o";
      if (!apiKey) { res.json({ ok: false, provider, message: "Missing OPENAI_API_KEY." }); return; }
      const r = await fetch("https://api.openai.com/v1/chat/completions", {
        method: "POST",
        headers: { "Content-Type": "application/json", "Authorization": `Bearer ${apiKey}` },
        body: JSON.stringify({ model, max_tokens: 1, messages: [{ role: "user", content: "ping" }] }),
      });
      if (!r.ok) { const t = await r.text(); res.json({ ok: false, provider, message: `OpenAI returned HTTP ${r.status}: ${t.slice(0, 200)}` }); return; }
      res.json({ ok: true, provider, message: `OpenAI connection OK (model: ${model})` });

    } else if (provider === "github-copilot") {
      const { execSync } = await import("node:child_process");
      let token = env("GITHUB_TOKEN") ?? env("GITHUB_COPILOT_TOKEN") ?? "";
      if (!token) {
        try {
          const bin = process.env.GH_CLI ?? "gh";
          token = execSync(`"${bin}" auth token`, { timeout: 5000, encoding: "utf-8" }).trim();
        } catch {
          res.json({ ok: false, provider, message: "No GitHub token found. Run: gh auth login  — or set GITHUB_TOKEN in .env" });
          return;
        }
      }
      try {
        const r = await fetch("https://api.githubcopilot.com/chat/completions", {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "Authorization": `Bearer ${token}`,
            "Copilot-Integration-Id": "vscode-chat",
            "Editor-Version": "vscode/1.90.0",
            "Editor-Plugin-Version": "copilot-chat/0.17.2024060601",
          },
          body: JSON.stringify({ model: env("GITHUB_COPILOT_MODEL") ?? "gpt-4o", max_tokens: 1, stream: false, messages: [{ role: "user", content: "ping" }] }),
        });
        if (r.ok) {
          res.json({ ok: true, provider, message: "GitHub Copilot API connection OK (token authenticated)" });
        } else {
          const t = await r.text();
          res.json({ ok: false, provider, message: `GitHub Copilot API returned HTTP ${r.status}: ${t.slice(0, 200)}` });
        }
      } catch (e) {
        res.json({ ok: false, provider, message: `GitHub Copilot API unreachable: ${String(e)}` });
      }

    } else if (provider === "copilot-bridge") {
      const baseUrl = (env("COPILOT_BRIDGE_URL") ?? "http://127.0.0.1:3131").replace(/\/$/, "");
      try {
        const testAbort = new AbortController();
        const testTimer = setTimeout(() => testAbort.abort(), 20_000);
        const testRes = await fetch(`${baseUrl}/chat/completions`, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            model: env("COPILOT_BRIDGE_MODEL_FAMILY") ?? "gpt-4o",
            max_tokens: 5,
            stream: false,
            messages: [{ role: "user", content: "Reply with the single word: OK" }],
          }),
          signal: testAbort.signal as any,
        }).finally(() => clearTimeout(testTimer));

        if (!testRes.ok) {
          const t = await testRes.text();
          let detail = t.slice(0, 300);
          try { detail = (JSON.parse(t) as { error?: string }).error ?? detail; } catch { /* ignore */ }
          res.json({ ok: false, provider, message: `Copilot Bridge returned HTTP ${testRes.status}: ${detail}` });
          return;
        }
        const j = await testRes.json() as { choices?: Array<{ message?: { content?: string } }>; error?: string };
        if (j.error) {
          res.json({ ok: false, provider, message: `Copilot Bridge error: ${j.error}` });
          return;
        }
        const reply = j.choices?.[0]?.message?.content ?? "(empty)";
        res.json({ ok: true, provider, message: `Copilot Bridge OK — model replied: "${reply.trim().slice(0, 60)}"` });
      } catch (e) {
        const isTimeout = String(e).toLowerCase().includes("abort");
        const msg = isTimeout
          ? `Copilot Bridge timed out (20s). VS Code may be waiting for your permission — switch to VS Code and approve the "Allow language model access" prompt, then test again.`
          : `Copilot Bridge not reachable at ${baseUrl}. Make sure VS Code is open with GitHub Copilot active. Error: ${String(e)}`;
        res.json({ ok: false, provider, message: msg });
      }

    } else {
      res.json({ ok: false, provider, message: `Unknown provider: ${provider || "(none)"}` });
    }
  } catch (err) {
    res.json({ ok: false, provider, message: String(err) });
  }
});

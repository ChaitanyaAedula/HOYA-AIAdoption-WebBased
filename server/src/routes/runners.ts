import { Router } from "express";
import fetch from "node-fetch";
import { projectsRoot } from "../lib/app-paths.js";
import { loadWorkspaceEnv, penv, type Settings } from "../lib/workspace-env.js";

export const runnersRouter = Router();

interface RunnerModel { id: string; label: string; default?: boolean; }

interface RunnerInfo {
  id: "copilot-bridge" | "github-copilot" | "azure-openai" | "claude" | "openai";
  name: string;
  description: string;
  available: boolean;
  mode: "llm-direct";
  models: RunnerModel[];
  modelSelectable: boolean;
  notes?: string[];
}

const COPILOT_MODELS: RunnerModel[] = [
  { id: "gpt-4o", label: "GPT-4o", default: true },
  { id: "gpt-4.1", label: "GPT-4.1" },
  { id: "gpt-4o-mini", label: "GPT-4o mini" },
  { id: "gpt-5.3-codex", label: "GPT-5.3-Codex" },
];

const CLAUDE_MODELS: RunnerModel[] = [
  { id: "claude-sonnet-5.5", label: "Claude Sonnet 5.5", default: true },
  { id: "claude-haiku-5.5", label: "Claude Haiku 5.5" },
];

const BRIDGE_FALLBACK_MODELS: RunnerModel[] = [
  ...CLAUDE_MODELS,
  ...COPILOT_MODELS,
];

interface BridgeModelResponse {
  data?: Array<{ family?: string; name?: string }>;
}

function isAllowedBridgeModel(family: string, label: string): boolean {
  const normalizedFamily = family.toLowerCase();
  if (normalizedFamily === "claude-sonnet-5.5" || normalizedFamily === "claude-haiku-5.5") return true;
  if (normalizedFamily === "gpt-5.3-codex" || /^gpt-5\.3-codex\b/i.test(label)) return true;

  const version = /^gpt[- ]?(\d+)(?:\.(\d+))?/i.exec(family)
    ?? /^gpt[- ]?(\d+)(?:\.(\d+))?/i.exec(label);
  if (!version) return false;

  const major = Number(version[1]);
  const minor = Number(version[2] ?? 0);
  return major < 5 || (major === 5 && minor < 3);
}

async function getBridgeModels(s: Settings): Promise<RunnerModel[]> {
  const baseUrl = (penv("COPILOT_BRIDGE_URL", s) ?? "http://127.0.0.1:3131").replace(/\/$/, "");
  try {
    const response = await fetch(`${baseUrl}/models`, { signal: AbortSignal.timeout(1500) });
    if (!response.ok) return BRIDGE_FALLBACK_MODELS;

    const payload = await response.json() as BridgeModelResponse;
    const models = new Map<string, RunnerModel>();
    const labels = new Set<string>();
    for (const model of payload.data ?? []) {
      const family = model.family?.trim();
      const label = model.name?.trim() || family;
      if (!family || !label || models.has(family) || labels.has(label.toLowerCase())) continue;
      if (!isAllowedBridgeModel(family, label)) continue;
      models.set(family, { id: family, label });
      labels.add(label.toLowerCase());
    }
    if (models.size === 0) return BRIDGE_FALLBACK_MODELS;

    const configuredDefault = penv("COPILOT_BRIDGE_MODEL_FAMILY", s);
    const defaultFamily = configuredDefault && models.has(configuredDefault)
      ? configuredDefault
      : models.has("claude-sonnet-5.5") ? "claude-sonnet-5.5" : models.keys().next().value!;
    return [...models.values()].map(model => ({ ...model, default: model.id === defaultFamily }));
  } catch {
    return BRIDGE_FALLBACK_MODELS;
  }
}

function buildRunners(s: Settings, bridgeModels: RunnerModel[]): RunnerInfo[] {
  const azureConfigured = !!(
    penv("AZURE_OPENAI_API_KEY", s) &&
    penv("AZURE_OPENAI_ENDPOINT", s) &&
    penv("AZURE_OPENAI_DEPLOYMENT", s)
  );
  const claudeConfigured = !!penv("ANTHROPIC_API_KEY", s);
  const openaiConfigured = !!penv("OPENAI_API_KEY", s);
  const ghcpConfigured = !!(penv("GITHUB_TOKEN", s) ?? penv("GITHUB_COPILOT_TOKEN", s));

  const azureModel = penv("AZURE_OPENAI_DEPLOYMENT", s) ?? "deployment";
  const openaiModel = penv("OPENAI_MODEL", s) ?? "gpt-4o";

  return [
    {
      id: "copilot-bridge",
      name: "Copilot Bridge (VS Code)",
      description: "Calls GitHub Copilot via a local VS Code extension on port 3131. Keep VS Code open. No API key.",
      available: true, // bridge is always offered; reachability is optional
      mode: "llm-direct",
      models: bridgeModels,
      modelSelectable: true,
      notes: penv("COPILOT_BRIDGE_URL", s)
        ? [`Bridge URL: ${penv("COPILOT_BRIDGE_URL", s)}`]
        : ["Defaults to http://127.0.0.1:3131. Open VS Code with GitHub Copilot active."],
    },
    {
      id: "github-copilot",
      name: "GitHub Copilot",
      description: "Direct API calls via your GitHub Copilot subscription. Token from GITHUB_TOKEN or gh auth.",
      available: ghcpConfigured,
      mode: "llm-direct",
      models: COPILOT_MODELS,
      modelSelectable: true,
      notes: ghcpConfigured ? undefined : ["Set GITHUB_TOKEN in Settings or run: gh auth login"],
    },
    {
      id: "azure-openai",
      name: "Azure OpenAI",
      description: "Direct API calls to Azure-hosted GPT models. Best for enterprise projects.",
      available: azureConfigured,
      mode: "llm-direct",
      models: [{ id: azureModel, label: azureModel, default: true }],
      modelSelectable: false,
      notes: azureConfigured ? undefined : ["Add AZURE_OPENAI_API_KEY, AZURE_OPENAI_ENDPOINT, and AZURE_OPENAI_DEPLOYMENT via Settings."],
    },
    {
      id: "claude",
      name: "Anthropic Claude API",
      description: "Direct Anthropic API calls. Fast, high quality.",
      available: claudeConfigured,
      mode: "llm-direct",
      models: CLAUDE_MODELS,
      modelSelectable: true,
      notes: claudeConfigured ? undefined : ["Add ANTHROPIC_API_KEY via Settings."],
    },
    {
      id: "openai",
      name: "OpenAI",
      description: "Direct OpenAI API calls.",
      available: openaiConfigured,
      mode: "llm-direct",
      models: [{ id: openaiModel, label: openaiModel, default: true }],
      modelSelectable: false,
      notes: openaiConfigured ? undefined : ["Add OPENAI_API_KEY via Settings."],
    },
  ];
}

runnersRouter.get("/", async (_req, res) => {
  const root = projectsRoot(res.locals.projectsRoot as string | undefined);
  const settings = loadWorkspaceEnv(root);
  res.json({ runners: buildRunners(settings, await getBridgeModels(settings)) });
});

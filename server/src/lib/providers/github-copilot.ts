import { execSync } from "node:child_process";
import fetch from "node-fetch";
import { type ChatMessage } from "./azure-openai.js";
import { penv, type ProjectSettings } from "../workspace-env.js";

// -- Copilot Bridge (local OpenAI-compatible proxy) ---------------------------
// VS Code's GitHub Copilot extension exposes a local bridge at 127.0.0.1:3131.
// This is OpenAI-compatible -- no API key required, auth is handled by VS Code.
interface BridgeChunk {
  choices?: Array<{ delta?: { content?: string }; finish_reason?: string | null }>;
  error?: string;
}

export async function* callCopilotBridge(
  messages: ChatMessage[],
  model: string,
  signal?: AbortSignal,
  settings: ProjectSettings = {},
): AsyncGenerator<string> {
  const baseUrl = (penv("COPILOT_BRIDGE_URL", settings) ?? "http://127.0.0.1:3131").replace(/\/$/, "");
  // Don't pass max_tokens — let the bridge use the model's native default.
  // Passing a value larger than the model's actual output limit causes VS Code
  // LM API to throw "Response contained no choices" on every request.

  const res = await fetch(`${baseUrl}/chat/completions`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ model, stream: true, messages }),
    signal: signal as any,
  });

  if (!res.ok) {
    const body = await res.text();
    let detail = body;
    try { detail = (JSON.parse(body) as { error?: string }).error ?? body; } catch { /* ignore */ }
    throw new Error(`Copilot Bridge HTTP ${res.status}: ${detail}`);
  }
  if (!res.body) throw new Error("No response body from Copilot Bridge.");

  let buf = "";
  for await (const chunk of res.body) {
    buf += chunk.toString();
    const lines = buf.split("\n");
    buf = lines.pop() ?? "";
    for (const line of lines) {
      const trimmed = line.trim();
      if (!trimmed.startsWith("data:")) continue;
      const data = trimmed.slice(5).trim();
      if (data === "[DONE]") return;
      try {
        const parsed = JSON.parse(data) as BridgeChunk;
        if (parsed.error) throw new Error(`Copilot Bridge: ${parsed.error}`);
        const text = parsed.choices?.[0]?.delta?.content;
        if (text) yield text;
      } catch (e) {
        if (e instanceof SyntaxError) continue;
        throw e;
      }
    }
  }
}

// -- Direct Copilot API (requires GitHub App authorization -- usually 403) -----

interface CopilotChunk {
  choices?: Array<{ delta?: { content?: string }; finish_reason?: string | null }>;
}

function resolveToken(settings: ProjectSettings = {}): string {
  const env = penv("GITHUB_TOKEN", settings) ?? penv("GITHUB_COPILOT_TOKEN", settings);
  if (env) return env;
  try {
    const bin = process.env.GH_CLI ?? "gh";
    return execSync(`"${bin}" auth token`, { timeout: 5000, encoding: "utf-8" }).trim();
  } catch {
    throw new Error(
      "No GitHub token found. Either set GITHUB_TOKEN in .env or run: gh auth login"
    );
  }
}

export async function* callGitHubCopilot(
  messages: ChatMessage[],
  model: string,
  signal?: AbortSignal,
  settings: ProjectSettings = {},
): AsyncGenerator<string> {
  const token = resolveToken(settings);
  const maxTokens = parseInt(penv("GITHUB_COPILOT_MAX_TOKENS", settings) ?? "16384", 10);

  const res = await fetch("https://api.githubcopilot.com/chat/completions", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "Authorization": `Bearer ${token}`,
      "Copilot-Integration-Id": "vscode-chat",
      "Editor-Version": "vscode/1.90.0",
      "Editor-Plugin-Version": "copilot-chat/0.17.2024060601",
      "OpenAI-Intent": "conversation-panel",
    },
    body: JSON.stringify({ model, max_tokens: maxTokens, stream: true, messages }),
    signal: signal as any,
  });

  if (!res.ok) {
    const body = await res.text();
    throw new Error(`GitHub Copilot API HTTP ${res.status}: ${body}`);
  }
  if (!res.body) throw new Error("No response body from GitHub Copilot API.");

  let buf = "";
  for await (const chunk of res.body) {
    buf += chunk.toString();
    const lines = buf.split("\n");
    buf = lines.pop() ?? "";
    for (const line of lines) {
      const trimmed = line.trim();
      if (!trimmed.startsWith("data:")) continue;
      const data = trimmed.slice(5).trim();
      if (data === "[DONE]") return;
      try {
        const parsed = JSON.parse(data) as CopilotChunk;
        const text = parsed.choices?.[0]?.delta?.content;
        if (text) yield text;
      } catch { /* ignore malformed SSE frames */ }
    }
  }
}

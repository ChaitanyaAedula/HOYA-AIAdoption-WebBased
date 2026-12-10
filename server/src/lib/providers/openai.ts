import fetch from "node-fetch";
import { type ChatMessage } from "./azure-openai.js";
import { penv, type ProjectSettings } from "../workspace-env.js";

interface OpenAIChunk {
  choices?: Array<{ delta?: { content?: string }; finish_reason?: string | null }>;
}

export async function* callOpenAI(
  messages: ChatMessage[],
  model: string,
  signal?: AbortSignal,
  settings: ProjectSettings = {},
): AsyncGenerator<string> {
  const apiKey = penv("OPENAI_API_KEY", settings);
  const maxTokens = parseInt(penv("OPENAI_MAX_TOKENS", settings) ?? "16384", 10);

  if (!apiKey) {
    throw new Error("OpenAI not configured. Set OPENAI_API_KEY.");
  }

  // Any OpenAI-compatible endpoint works (e.g. GitHub Models: https://models.github.ai/inference).
  const baseUrl = (penv("OPENAI_BASE_URL", settings) ?? "https://api.openai.com/v1").replace(/\/+$/, "");
  // Optional fixed model id for endpoints whose ids differ from the UI list (e.g. "openai/gpt-4.1").
  const effectiveModel = penv("OPENAI_FORCE_MODEL", settings) || model;

  const res = await fetch(`${baseUrl}/chat/completions`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "Authorization": `Bearer ${apiKey}` },
    body: JSON.stringify({ model: effectiveModel, messages, max_tokens: maxTokens, stream: true }),
    signal: signal as any,
  });

  if (!res.ok) {
    const body = await res.text();
    throw new Error(`OpenAI HTTP ${res.status}: ${body}`);
  }
  if (!res.body) throw new Error("No response body from OpenAI.");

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
        const parsed = JSON.parse(data) as OpenAIChunk;
        const text = parsed.choices?.[0]?.delta?.content;
        if (text) yield text;
      } catch { /* ignore malformed */ }
    }
  }
}

import fetch from "node-fetch";
import { penv, type ProjectSettings } from "../workspace-env.js";

export interface ChatMessage { role: "system" | "user" | "assistant"; content: string; }

interface AzureChunk {
  choices?: Array<{ delta?: { content?: string }; finish_reason?: string | null }>;
}

export async function* callAzureOpenAI(
  messages: ChatMessage[],
  signal?: AbortSignal,
  settings: ProjectSettings = {},
): AsyncGenerator<string> {
  const endpoint = (penv("AZURE_OPENAI_ENDPOINT", settings) ?? "").replace(/\/$/, "");
  const deployment = penv("AZURE_OPENAI_DEPLOYMENT", settings);
  const apiVersion = penv("AZURE_OPENAI_API_VERSION", settings) ?? "2024-02-01";
  const apiKey = penv("AZURE_OPENAI_API_KEY", settings);
  const maxTokens = parseInt(penv("AZURE_OPENAI_MAX_TOKENS", settings) ?? "16384", 10);

  if (!endpoint || !deployment || !apiKey) {
    throw new Error("Azure OpenAI not configured. Set AZURE_OPENAI_ENDPOINT, AZURE_OPENAI_DEPLOYMENT, AZURE_OPENAI_API_KEY.");
  }

  const url = `${endpoint}/openai/deployments/${deployment}/chat/completions?api-version=${apiVersion}`;
  const res = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json", "api-key": apiKey },
    body: JSON.stringify({ messages, max_tokens: maxTokens, stream: true }),
    signal: signal as any,
  });

  if (!res.ok) {
    const body = await res.text();
    throw new Error(`Azure OpenAI HTTP ${res.status}: ${body}`);
  }
  if (!res.body) throw new Error("No response body from Azure OpenAI.");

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
        const parsed = JSON.parse(data) as AzureChunk;
        const text = parsed.choices?.[0]?.delta?.content;
        if (text) yield text;
      } catch { /* ignore malformed */ }
    }
  }
}

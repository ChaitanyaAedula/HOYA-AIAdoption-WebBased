import fetch from "node-fetch";
import { type ChatMessage } from "./azure-openai.js";
import { penv, type ProjectSettings } from "../workspace-env.js";

interface AnthropicChunk {
  type: string;
  delta?: { type?: string; text?: string };
  error?: { message?: string };
}

export async function* callAnthropic(
  messages: ChatMessage[],
  model: string,
  signal?: AbortSignal,
  settings: ProjectSettings = {},
): AsyncGenerator<string> {
  const apiKey = penv("ANTHROPIC_API_KEY", settings);
  const maxTokens = parseInt(penv("ANTHROPIC_MAX_TOKENS", settings) ?? "64000", 10);

  if (!apiKey) {
    throw new Error("Anthropic not configured. Set ANTHROPIC_API_KEY.");
  }

  // Split system message out of messages array (Anthropic requires it separately)
  const systemMsg = messages.find(m => m.role === "system")?.content ?? "";
  const userMessages = messages.filter(m => m.role !== "system");

  const res = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-api-key": apiKey,
      "anthropic-version": "2023-06-01",
    },
    body: JSON.stringify({
      // The UI lists models like "claude-sonnet-5.5"; the API id uses dashes ("claude-sonnet-5-5").
      model: model.replace(/\./g, "-"),
      max_tokens: maxTokens,
      stream: true,
      ...(systemMsg ? { system: systemMsg } : {}),
      messages: userMessages,
    }),
    signal: signal as any,
  });

  if (!res.ok) {
    const body = await res.text();
    throw new Error(`Anthropic HTTP ${res.status}: ${body}`);
  }
  if (!res.body) throw new Error("No response body from Anthropic.");

  let buf = "";
  for await (const chunk of res.body) {
    buf += chunk.toString();
    const lines = buf.split("\n");
    buf = lines.pop() ?? "";
    for (const line of lines) {
      const trimmed = line.trim();
      if (!trimmed.startsWith("data:")) continue;
      const data = trimmed.slice(5).trim();
      try {
        const parsed = JSON.parse(data) as AnthropicChunk;
        if (parsed.type === "content_block_delta" && parsed.delta?.text) {
          yield parsed.delta.text;
        }
        if (parsed.type === "error") {
          throw new Error(`Anthropic error: ${parsed.error?.message ?? "unknown"}`);
        }
      } catch (e) {
        if (e instanceof SyntaxError) continue;
        throw e;
      }
    }
  }
}

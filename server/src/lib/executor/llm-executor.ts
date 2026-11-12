import { randomUUID } from "node:crypto";
import { EventEmitter } from "node:events";

import { logger } from "../logger.js";
import { assemblePrompt, type AssembleOptions } from "../prompt-assembler.js";
import { writeExtractedFiles } from "../file-extractor.js";
import { callAzureOpenAI, type ChatMessage } from "../providers/azure-openai.js";
import { callAnthropic } from "../providers/anthropic.js";
import { callOpenAI } from "../providers/openai.js";
import { callGitHubCopilot, callCopilotBridge } from "../providers/github-copilot.js";

export type RunEventKind = "stdout" | "stderr" | "exit" | "info" | "usage";

export interface RunEvent {
  kind: RunEventKind;
  data?: string;
  code?: number | null;
  ts: string;
}

export interface RunDescriptor {
  runId: string;
  startedAt: string;
  endedAt?: string;
  exitCode?: number | null;
  buffer: RunEvent[];        // ring buffer, max 2000 events
  emitter: EventEmitter;
  abort(): void;
}

export type Runner =
  | "azure-openai"
  | "claude"
  | "openai"
  | "github-copilot"
  | "copilot-bridge";

export interface LlmRunInput extends AssembleOptions {
  runner: Runner;
  model?: string;
  settings: Record<string, string>;
}

const BUFFER_MAX = 2000;
const llmRuns = new Map<string, RunDescriptor>();

export function getLlmRun(runId: string): RunDescriptor | undefined {
  return llmRuns.get(runId);
}

/** Lets other executors (e.g. report scripts) reuse the stream/stop endpoints. */
export function registerRun(descriptor: RunDescriptor): void {
  llmRuns.set(descriptor.runId, descriptor);
}

// Soft provider token limits — warn only, no hard batching in HOYA-AI-Adoption.
const PROVIDER_LIMITS: Record<Runner, number> = {
  "copilot-bridge":  24_000,
  "github-copilot":  32_000,
  "azure-openai":   128_000,
  "claude":         200_000,
  "openai":         128_000,
};

export function startLlmRun(input: LlmRunInput): RunDescriptor {
  const runId = randomUUID();
  const startedAt = new Date().toISOString();
  const emitter = new EventEmitter();
  const buffer: RunEvent[] = [];
  const abortController = new AbortController();

  const descriptor: RunDescriptor = {
    runId,
    startedAt,
    buffer,
    emitter,
    abort: () => abortController.abort(),
  };
  llmRuns.set(runId, descriptor);

  function record(kind: RunEventKind, data?: string, extras: Partial<RunEvent> = {}) {
    const ev: RunEvent = { kind, ts: new Date().toISOString(), ...(data !== undefined ? { data } : {}), ...extras };
    buffer.push(ev);
    if (buffer.length > BUFFER_MAX) buffer.shift();
    emitter.emit("event", ev);
  }

  const settings = input.settings ?? {};

  function buildStream(messages: ChatMessage[], signal: AbortSignal): AsyncGenerator<string> {
    switch (input.runner) {
      case "azure-openai":
        return callAzureOpenAI(messages, signal, settings);
      case "claude":
        return callAnthropic(messages, input.model ?? settings.ANTHROPIC_MODEL ?? process.env.ANTHROPIC_MODEL ?? "claude-sonnet-4-6", signal, settings);
      case "github-copilot":
        return callGitHubCopilot(messages, input.model ?? settings.GITHUB_COPILOT_MODEL ?? process.env.GITHUB_COPILOT_MODEL ?? "gpt-4o", signal, settings);
      case "copilot-bridge":
        return callCopilotBridge(messages, input.model ?? settings.COPILOT_BRIDGE_MODEL_FAMILY ?? process.env.COPILOT_BRIDGE_MODEL_FAMILY ?? "gpt-4o", signal, settings);
      case "openai":
      default:
        return callOpenAI(messages, input.model ?? settings.OPENAI_MODEL ?? process.env.OPENAI_MODEL ?? "gpt-4o", signal, settings);
    }
  }

  // Run async without blocking the HTTP response.
  void (async () => {
    try {
      record("info", "Assembling prompt…");

      const assembled = assemblePrompt(input);
      const limit = PROVIDER_LIMITS[input.runner] ?? 32_000;
      if (assembled.tokenEstimate > limit) {
        record("stderr", `⚠ prompt (~${assembled.tokenEstimate.toLocaleString()} tokens) near/over ${input.runner} limit (~${limit.toLocaleString()} tokens). Proceeding anyway.`);
      }
      record("info", `Prompt ready — ~${assembled.tokenEstimate.toLocaleString()} tokens. Calling ${input.runner}…`);

      const messages: ChatMessage[] = [
        { role: "system", content: assembled.system },
        { role: "user", content: assembled.user },
      ];

      let response = "";
      for await (const chunk of buildStream(messages, abortController.signal)) {
        response += chunk;
        record("stdout", chunk);
      }

      record("info", "\n\nExtracting generated files…");
      const written = await writeExtractedFiles(response, input.project, input.projectsRoot);
      if (written.length === 0) {
        record("info", "No <file> blocks found in response. Output above is the full LLM response.");
      } else {
        for (const f of written) {
          if (f.written) record("info", `✓ Wrote: ${f.path}`);
          else record("stderr", `⚠ Skipped: ${f.path} — ${f.skipped}`);
        }
      }

      const promptTokens = assembled.tokenEstimate;
      const completionTokens = Math.ceil(response.length / 4);
      const totalTokens = promptTokens + completionTokens;
      record("usage", JSON.stringify({ promptTokens, completionTokens, totalTokens }));
      record("info", `\n⬡ Tokens — ↑ ${promptTokens.toLocaleString()} input · ↓ ${completionTokens.toLocaleString()} output · ${totalTokens.toLocaleString()} total`);

      descriptor.endedAt = new Date().toISOString();
      descriptor.exitCode = 0;
      record("exit", undefined, { code: 0 });
      emitter.emit("close");
    } catch (err) {
      logger.error("LLM executor error", { runId, err: String(err) });
      const msg = err instanceof Error ? err.message : String(err);
      record("stderr", `\nError: ${msg}`);
      descriptor.endedAt = new Date().toISOString();
      descriptor.exitCode = 1;
      record("exit", undefined, { code: 1 });
      emitter.emit("close");
    }
  })();

  return descriptor;
}

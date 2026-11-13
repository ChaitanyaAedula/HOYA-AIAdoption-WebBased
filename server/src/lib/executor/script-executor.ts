import { randomUUID } from "node:crypto";
import { EventEmitter } from "node:events";
import { spawn } from "node:child_process";

import { logger } from "../logger.js";
import { registerRun, type RunDescriptor, type RunEvent, type RunEventKind } from "./llm-executor.js";

const BUFFER_MAX = 2000;
const TIMEOUT_MS = 15 * 60 * 1000;

export interface ScriptRunInput {
  scriptPath: string;
  cwd: string;
  args?: string[];
}

/**
 * Runs a PowerShell script and exposes it as a RunDescriptor, so the existing
 * /api/stream (SSE) and /api/commands/:id/stop endpoints work unchanged.
 */
export function startScriptRun(input: ScriptRunInput): RunDescriptor {
  const runId = randomUUID();
  const emitter = new EventEmitter();
  const buffer: RunEvent[] = [];

  // Match the PowerShell 7 STA session used for interactive Office reports.
  const child = spawn(
    "pwsh.exe",
    ["-NoProfile", "-STA", "-ExecutionPolicy", "Bypass", "-File", input.scriptPath, ...(input.args ?? [])],
    { cwd: input.cwd, stdio: ["ignore", "pipe", "pipe"], windowsHide: false },
  );

  const descriptor: RunDescriptor = {
    runId,
    startedAt: new Date().toISOString(),
    buffer,
    emitter,
    abort: () => killTree(child.pid),
  };
  registerRun(descriptor);

  function record(kind: RunEventKind, data?: string, extras: Partial<RunEvent> = {}) {
    const ev: RunEvent = { kind, ts: new Date().toISOString(), ...(data !== undefined ? { data } : {}), ...extras };
    buffer.push(ev);
    if (buffer.length > BUFFER_MAX) buffer.shift();
    emitter.emit("event", ev);
  }

  // The terminal UI renders one row per event, so emit whole lines.
  function lineEmitter(kind: RunEventKind) {
    let partial = "";
    return {
      push(chunk: Buffer) {
        partial += chunk.toString("utf8");
        const parts = partial.split(/\r?\n/);
        partial = parts.pop() ?? "";
        for (const line of parts) record(kind, line);
      },
      flush() {
        if (partial) record(kind, partial);
        partial = "";
      },
    };
  }

  const out = lineEmitter("stdout");
  const err = lineEmitter("stderr");
  child.stdout.on("data", (d: Buffer) => out.push(d));
  child.stderr.on("data", (d: Buffer) => err.push(d));

  record("info", "Report runtime: PowerShell 7 (pwsh.exe), STA");
  record("info", `Running ${input.scriptPath}`);

  let finished = false;
  function finish(code: number | null, message?: string) {
    if (finished) return;
    finished = true;
    clearTimeout(timer);
    out.flush();
    err.flush();
    if (message) record("stderr", message);
    descriptor.endedAt = new Date().toISOString();
    descriptor.exitCode = code;
    record("exit", undefined, { code });
    emitter.emit("close");
  }

  const timer = setTimeout(() => {
    killTree(child.pid);
    finish(1, "Script timed out after 15 minutes and was stopped.");
  }, TIMEOUT_MS);

  child.on("error", (e) => {
    logger.error("script spawn error", { runId, err: String(e) });
    finish(1, `Failed to start PowerShell 7 (pwsh.exe): ${e.message}. Ensure PowerShell 7 is installed and available on the backend's PATH.`);
  });
  child.on("close", (code) => finish(code));

  return descriptor;
}

// PowerShell may spawn children (e.g. a browser sign-in); kill the whole tree.
function killTree(pid: number | undefined): void {
  if (!pid) return;
  spawn("taskkill", ["/PID", String(pid), "/T", "/F"], { stdio: "ignore" });
}

import { Router } from "express";
import { getLlmRun, type RunEvent } from "../lib/executor/llm-executor.js";

export const streamRouter = Router();

streamRouter.get("/:runId", (req, res) => {
  const { runId } = req.params;
  const run = getLlmRun(runId);
  if (!run) {
    res.status(404).json({ error: `Unknown runId: ${runId}` });
    return;
  }

  res.setHeader("Content-Type", "text/event-stream");
  res.setHeader("Cache-Control", "no-cache, no-transform");
  res.setHeader("Connection", "keep-alive");
  res.setHeader("X-Accel-Buffering", "no");
  res.flushHeaders();

  // Replay the buffer first.
  for (const ev of run.buffer) {
    writeSSE(res, ev);
  }
  if (run.endedAt) {
    res.end();
    return;
  }

  function onEvent(ev: RunEvent) { writeSSE(res, ev); }
  function onClose() { res.end(); }

  run.emitter.on("event", onEvent);
  run.emitter.on("close", onClose);

  req.on("close", () => {
    run!.emitter.off("event", onEvent);
    run!.emitter.off("close", onClose);
  });
});

function writeSSE(res: import("express").Response, ev: RunEvent) {
  // No "event:" line — all events fire as the default "message" type.
  // The kind field inside the JSON payload carries the event type.
  res.write(`data: ${JSON.stringify(ev)}\n\n`);
}

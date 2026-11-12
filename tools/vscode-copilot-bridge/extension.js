// AI First Delivery — Copilot Bridge
// VS Code extension that exposes GitHub Copilot as a local OpenAI-compatible API.
//
// How it works:
//   1. On VS Code startup this extension starts an HTTP server on 127.0.0.1:3131
//   2. The AI First Delivery server (Express, port 8080) calls POST /chat/completions
//   3. This extension receives the request and forwards it to GitHub Copilot via
//      VS Code's official Language Model API (vscode.lm) — the same API used by
//      the Copilot Chat extension itself
//   4. The response is buffered, retried on failure, and returned to the caller.
//
// Zero npm dependencies — uses only Node built-in 'http' module and VS Code APIs.

const http = require("http");
const vscode = require("vscode");

const PORT = 3131;
const VERSION = "0.1.1";

// Model families to try on retry, in order
const FALLBACK_FAMILIES = ["gpt-4o", "claude-3.5-sonnet", "gpt-4o-mini", "gpt-4", "claude-3-sonnet"];

let server = null;
let statusBarItem = null;

// ── Request body reader ──────────────────────────────────────────────────────

function readBody(req) {
  return new Promise((resolve, reject) => {
    let data = "";
    req.on("data", chunk => { data += chunk.toString(); });
    req.on("end", () => resolve(data));
    req.on("error", reject);
  });
}

// ── OpenAI messages → VS Code LM messages ───────────────────────────────────
// VS Code LM API has User and Assistant roles only. System messages are
// prepended to the first user message's content.

function toVsMessages(rawMessages) {
  let pendingSystem = "";
  const vsMessages = [];

  for (const msg of rawMessages) {
    if (msg.role === "system") {
      pendingSystem += (pendingSystem ? "\n\n" : "") + msg.content;
    } else if (msg.role === "user") {
      const content = pendingSystem
        ? `${pendingSystem}\n\n---\n\n${msg.content}`
        : msg.content;
      vsMessages.push(vscode.LanguageModelChatMessage.User(content));
      pendingSystem = "";
    } else if (msg.role === "assistant") {
      vsMessages.push(vscode.LanguageModelChatMessage.Assistant(msg.content));
    }
  }
  return vsMessages;
}

// ── Model selector ───────────────────────────────────────────────────────────

async function pickModel(family) {
  if (family) {
    const candidates = await vscode.lm.selectChatModels({ vendor: "copilot", family });
    if (candidates.length > 0) return candidates[0];
  }
  const all = await vscode.lm.selectChatModels({ vendor: "copilot" });
  return all[0] ?? null;
}

// ── Retry helper ─────────────────────────────────────────────────────────────
// Attempts model.sendRequest + full text collection up to MAX_ATTEMPTS times.
// On each retry a different Copilot model family is tried so transient
// "Response contained no choices" errors from one model don't block the run.

async function collectWithRetry(vsMessages, options, cancelToken, preferredFamily) {
  const MAX_ATTEMPTS = 3;
  const DELAY_MS = [0, 2000, 4000];
  const triedFamilies = new Set([preferredFamily].filter(Boolean));

  let lastError = new Error("Copilot returned no response after all retries");

  for (let attempt = 0; attempt < MAX_ATTEMPTS; attempt++) {
    if (cancelToken.isCancellationRequested) throw new Error("Cancelled");
    if (DELAY_MS[attempt]) await new Promise(r => setTimeout(r, DELAY_MS[attempt]));

    // Pick model: first attempt uses preferred family, then cycle through fallbacks
    let family = attempt === 0
      ? preferredFamily
      : FALLBACK_FAMILIES.find(f => !triedFamilies.has(f)) ?? preferredFamily;
    triedFamilies.add(family);

    let model;
    try {
      model = await pickModel(family);
    } catch (e) {
      lastError = e;
      continue;
    }
    if (!model) {
      lastError = new Error("No Copilot model available");
      continue;
    }

    try {
      const chatResponse = await model.sendRequest(vsMessages, options, cancelToken);
      let fullText = "";
      for await (const fragment of chatResponse.text) {
        if (cancelToken.isCancellationRequested) break;
        fullText += fragment;
      }
      // Consider empty response a failure worth retrying
      if (!fullText && attempt < MAX_ATTEMPTS - 1) {
        lastError = new Error("Response contained no choices");
        continue;
      }
      return { text: fullText, modelId: model.id };
    } catch (e) {
      lastError = e;
    }
  }

  throw lastError;
}

// ── HTTP request handler ─────────────────────────────────────────────────────

async function handleRequest(req, res) {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
  res.setHeader("Access-Control-Allow-Headers", "Content-Type, Authorization");

  if (req.method === "OPTIONS") {
    res.writeHead(204);
    res.end();
    return;
  }

  // Strip query string for route matching so ?params don't cause 404
  const pathname = req.url.split("?")[0].replace(/\/+$/, "") || "/";

  // ── GET /health ────────────────────────────────────────────────────────────
  if (req.method === "GET" && pathname === "/health") {
    res.writeHead(200, { "Content-Type": "application/json" });
    res.end(JSON.stringify({ ok: true, port: PORT, version: VERSION }));
    return;
  }

  // ── GET /models ────────────────────────────────────────────────────────────
  if (req.method === "GET" && pathname === "/models") {
    try {
      const models = await vscode.lm.selectChatModels({ vendor: "copilot" });
      const data = models.map(m => ({
        id: m.id,
        object: "model",
        family: m.family,
        name: m.name,
        maxInputTokens: m.maxInputTokens,
      }));
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ object: "list", data }));
    } catch (e) {
      res.writeHead(503, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ error: `Cannot list Copilot models: ${e.message}` }));
    }
    return;
  }

  // ── POST /chat/completions ─────────────────────────────────────────────────
  if (req.method === "POST" && pathname === "/chat/completions") {
    let body;
    try {
      body = JSON.parse(await readBody(req));
    } catch {
      res.writeHead(400, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ error: "Invalid JSON body" }));
      return;
    }

    const { model: modelFamily, messages: rawMessages, stream = true, max_tokens } = body;

    if (!Array.isArray(rawMessages) || rawMessages.length === 0) {
      res.writeHead(400, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ error: "messages array is required" }));
      return;
    }

    const vsMessages = toVsMessages(rawMessages);
    // Don't forward max_tokens — passing a value beyond the model's native
    // output limit causes VS Code LM API to throw "Response contained no choices".
    const options = {};
    const cancelSource = new vscode.CancellationTokenSource();
    req.on("close", () => cancelSource.cancel());

    const requestId = `chatcmpl-bridge-${Date.now()}`;

    if (stream) {
      // ── Streaming ──────────────────────────────────────────────
      // Collect full text first (with retry), then emit as SSE.
      // This allows model-family fallback on failure without a half-written stream.
      res.writeHead(200, {
        "Content-Type": "text/event-stream",
        "Cache-Control": "no-cache, no-transform",
        "Connection": "keep-alive",
        "X-Accel-Buffering": "no",
      });

      try {
        const { text, modelId } = await collectWithRetry(vsMessages, options, cancelSource.token, modelFamily);
        // Emit word-by-word so the client renders progressively
        const words = text.split(/(?<=\s)/);
        for (const word of words) {
          if (cancelSource.token.isCancellationRequested) break;
          const chunk = {
            id: requestId,
            object: "chat.completion.chunk",
            created: Math.floor(Date.now() / 1000),
            model: modelId,
            choices: [{ index: 0, delta: { content: word }, finish_reason: null }],
          };
          res.write(`data: ${JSON.stringify(chunk)}\n\n`);
        }
        const doneChunk = {
          id: requestId,
          object: "chat.completion.chunk",
          created: Math.floor(Date.now() / 1000),
          model: modelId,
          choices: [{ index: 0, delta: {}, finish_reason: "stop" }],
        };
        res.write(`data: ${JSON.stringify(doneChunk)}\n\n`);
        res.write("data: [DONE]\n\n");
      } catch (e) {
        if (!cancelSource.token.isCancellationRequested) {
          res.write(`data: ${JSON.stringify({ error: String(e) })}\n\n`);
        }
      } finally {
        cancelSource.dispose();
        res.end();
      }
    } else {
      // ── Non-streaming ──────────────────────────────────────────
      try {
        const { text, modelId } = await collectWithRetry(vsMessages, options, cancelSource.token, modelFamily);
        res.writeHead(200, { "Content-Type": "application/json" });
        res.end(JSON.stringify({
          id: requestId,
          object: "chat.completion",
          created: Math.floor(Date.now() / 1000),
          model: modelId,
          choices: [{
            index: 0,
            message: { role: "assistant", content: text },
            finish_reason: "stop",
          }],
          usage: { prompt_tokens: 0, completion_tokens: 0, total_tokens: 0 },
        }));
      } catch (e) {
        res.writeHead(500, { "Content-Type": "application/json" });
        res.end(JSON.stringify({ error: String(e) }));
      } finally {
        cancelSource.dispose();
      }
    }
    return;
  }

  res.writeHead(404, { "Content-Type": "application/json" });
  res.end(JSON.stringify({ error: `Not found: ${req.method} ${req.url}` }));
}

// ── Server lifecycle ─────────────────────────────────────────────────────────

function createServer() {
  return new Promise((resolve, reject) => {
    const s = http.createServer(async (req, res) => {
      try {
        await handleRequest(req, res);
      } catch (e) {
        if (!res.headersSent) {
          res.writeHead(500, { "Content-Type": "application/json" });
          res.end(JSON.stringify({ error: String(e) }));
        }
      }
    });
    s.on("error", reject);
    s.listen(PORT, "127.0.0.1", () => resolve(s));
  });
}

// ── VS Code extension entry points ───────────────────────────────────────────

async function activate(context) {
  statusBarItem = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Right, 100);
  statusBarItem.command = "ai-first.showBridgeStatus";
  context.subscriptions.push(statusBarItem);

  context.subscriptions.push(
    vscode.commands.registerCommand("ai-first.showBridgeStatus", () => {
      const msg = server
        ? `AI First Copilot Bridge is running on http://127.0.0.1:${PORT}`
        : "AI First Copilot Bridge is NOT running.";
      vscode.window.showInformationMessage(msg);
    }),

    vscode.commands.registerCommand("ai-first.restartBridge", async () => {
      if (server) {
        await new Promise(r => server.close(r));
        server = null;
      }
      try {
        server = await createServer();
        setStatus(true);
        vscode.window.showInformationMessage(`AI First Copilot Bridge restarted on port ${PORT}`);
      } catch (e) {
        setStatus(false, e.message);
        vscode.window.showErrorMessage(`AI First Copilot Bridge failed: ${e.message}`);
      }
    })
  );

  try {
    server = await createServer();
    setStatus(true);
    vscode.window.setStatusBarMessage(`✓ Copilot Bridge is running on http://127.0.0.1:${PORT}`, 6000);
  } catch (e) {
    setStatus(false, e.message);
    vscode.window.showWarningMessage(
      `AI First Copilot Bridge could not start on port ${PORT}: ${e.message}. ` +
      `Run "AI First: Restart Copilot Bridge" to retry.`
    );
  }
}

async function deactivate() {
  if (server) {
    await new Promise(r => server.close(r));
    server = null;
  }
}

function setStatus(ok, errorMsg) {
  if (!statusBarItem) return;
  if (ok) {
    statusBarItem.text = "$(copilot) AI Bridge ✓";
    statusBarItem.tooltip = `AI First Copilot Bridge running on http://127.0.0.1:${PORT}\nClick for status`;
    statusBarItem.backgroundColor = undefined;
  } else {
    statusBarItem.text = "$(copilot) AI Bridge ✗";
    statusBarItem.tooltip = `AI First Copilot Bridge not running: ${errorMsg ?? "unknown error"}\nClick for status`;
    statusBarItem.backgroundColor = new vscode.ThemeColor("statusBarItem.errorBackground");
  }
  statusBarItem.show();
}

module.exports = { activate, deactivate };

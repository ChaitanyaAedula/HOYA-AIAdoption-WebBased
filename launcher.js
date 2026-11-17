#!/usr/bin/env node
// HOYA-AI-Adoption — Setup Page / App Launcher
// Zero npm dependencies — uses only Node.js built-ins (http + child_process).
// Usage:  node launcher.js   (or double-click Start.bat on Windows)
// Opens a control panel at http://localhost:3030

"use strict";
const http = require("http");
const { spawn, exec } = require("child_process");
const path = require("path");
const os = require("os");

const LAUNCHER_PORT = 3030;
const ROOT = __dirname;
const IS_WIN = os.platform() === "win32";
const BRIDGE_PS1 = path.join(ROOT, "tools", "vscode-copilot-bridge", "install-bridge.ps1");

// ── Process / log state ───────────────────────────────────────────────────────
let serverProc = null;
let clientProc = null;
let bridgeProc = null; // install-script process (transient)

const logs = { server: [], client: [], bridge: [] };
const sseClients = new Set(); // single multiplexed SSE connection per browser tab
const MAX_LOG = 300;

function pushLog(name, text, level = "out") {
  if (!text || !text.trim()) return;
  const entry = { ts: Date.now(), text: text.trim(), level };
  logs[name].push(entry);
  if (logs[name].length > MAX_LOG) logs[name].shift();
  const msg = `data: ${JSON.stringify({ ...entry, ch: name })}\n\n`;
  for (const r of sseClients) {
    try { r.write(msg); } catch { sseClients.delete(r); }
  }
}

function pipeLines(proc, name) {
  proc.stdout.on("data", d => d.toString().split(/\r?\n/).filter(Boolean).forEach(l => pushLog(name, l, "out")));
  proc.stderr.on("data", d => d.toString().split(/\r?\n/).filter(Boolean).forEach(l => pushLog(name, l, "err")));
}

// ── Service spawn/kill (server → 8080, client → 5173) ─────────────────────────
function spawnService(name) {
  if (name === "server" && serverProc) return;
  if (name === "client" && clientProc) return;

  const script = name === "server" ? "dev:server" : "dev:client";
  // Node 24 on some Windows setups throws EINVAL when spawning npm.cmd directly.
  // Route npm through cmd.exe for consistent behavior.
  const proc = IS_WIN
    ? spawn("cmd.exe", ["/d", "/s", "/c", `npm run ${script}`], { cwd: ROOT, env: { ...process.env }, windowsHide: true })
    : spawn("npm", ["run", script], { cwd: ROOT, env: { ...process.env }, windowsHide: true });

  pipeLines(proc, name);
  proc.on("exit", code => {
    pushLog(name, `Process exited (code ${code ?? "?"})`, "sys");
    if (name === "server") serverProc = null; else clientProc = null;
  });
  proc.on("error", e => pushLog(name, `Failed to start: ${e.message}`, "sys"));

  if (name === "server") serverProc = proc; else clientProc = proc;
  pushLog(name, `Starting ${name}… (npm run ${script})`, "sys");
}

function killByPort(name, port) {
  pushLog(name, `Stopping process on port ${port}…`, "sys");
  exec("netstat -ano", (err, stdout) => {
    if (err) { pushLog(name, `netstat error: ${err.message}`, "sys"); return; }
    const pids = new Set();
    for (const line of stdout.split(/\r?\n/)) {
      if (new RegExp(`:${port}\\s`).test(line) && /LISTENING/.test(line)) {
        const parts = line.trim().split(/\s+/);
        const pid = parts[parts.length - 1];
        if (pid && /^\d+$/.test(pid) && pid !== "0") pids.add(pid);
      }
    }
    if (pids.size === 0) { pushLog(name, `No process found on port ${port}.`, "sys"); return; }
    for (const pid of pids) {
      exec(`taskkill /PID ${pid} /T /F`, (_e, out) => {
        pushLog(name, out ? out.trim() : `Sent stop signal to PID ${pid}.`, "sys");
      });
    }
  });
}

function killService(name) {
  const proc = name === "server" ? serverProc : clientProc;
  const port = name === "server" ? 8080 : 5173;
  if (proc) {
    try {
      if (IS_WIN) {
        exec(`taskkill /PID ${proc.pid} /T /F`);
        pushLog(name, `Stop signal sent to managed process (PID ${proc.pid}).`, "sys");
      } else {
        proc.kill("SIGTERM");
      }
    } catch {}
  } else if (IS_WIN) {
    killByPort(name, port);
  } else {
    exec(`fuser -k ${port}/tcp 2>/dev/null`, err => {
      if (!err) pushLog(name, `Killed process on port ${port}.`, "sys");
      else pushLog(name, `Could not stop process on port ${port}.`, "sys");
    });
  }
}

// ── Copilot Bridge: install + open VS Code ────────────────────────────────────
function installBridge() {
  if (bridgeProc) { pushLog("bridge", "Install already in progress…", "sys"); return; }
  pushLog("bridge", "Running install-bridge.ps1…", "sys");

  const shell = IS_WIN ? "powershell" : "pwsh";
  const proc = spawn(shell, ["-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", BRIDGE_PS1], {
    cwd: path.dirname(BRIDGE_PS1),
    env: { ...process.env },
    windowsHide: true,
  });

  bridgeProc = proc;
  pipeLines(proc, "bridge");
  proc.on("exit", code => {
    bridgeProc = null;
    if (code === 0) {
      pushLog("bridge", "Install complete! Reload VS Code (Ctrl+Shift+P → Reload Window) to activate.", "sys");
    } else {
      pushLog("bridge", `Install script exited with code ${code}.`, "sys");
    }
  });
  proc.on("error", e => { bridgeProc = null; pushLog("bridge", `PowerShell error: ${e.message}`, "sys"); });
}

function openVsCode() {
  pushLog("bridge", "Opening VS Code…", "sys");
  const cmd = IS_WIN ? `start "" code "${ROOT}"` : `code "${ROOT}"`;
  exec(cmd, err => {
    if (err) pushLog("bridge", `Could not open VS Code: ${err.message}. Is "code" on your PATH?`, "sys");
    else pushLog("bridge", 'VS Code opened. After it loads, check the status bar for "AI Bridge OK".', "sys");
  });
}

// ── Status (ping actual ports 8080 / 5173 / 3131) ─────────────────────────────
function pingPort(port, p = "/") {
  return new Promise(resolve => {
    const req = http.get({ hostname: "127.0.0.1", port, path: p, timeout: 900 }, () => resolve(true));
    req.on("error", () => resolve(false));
    req.on("timeout", () => { req.destroy(); resolve(false); });
  });
}

async function getStatus() {
  const [serverUp, clientUp, bridgeUp] = await Promise.all([
    pingPort(8080),
    pingPort(5173),
    pingPort(3131, "/health"),
  ]);
  return {
    server: { running: serverUp, managed: !!serverProc, pid: serverProc ? serverProc.pid : null },
    client: { running: clientUp, managed: !!clientProc, pid: clientProc ? clientProc.pid : null },
    bridge: { running: bridgeUp, installing: !!bridgeProc },
    launcherPid: process.pid,
  };
}

// ── HTTP router ───────────────────────────────────────────────────────────────
async function route(req, res) {
  const url = req.url.split("?")[0];
  const method = req.method;
  res.setHeader("Access-Control-Allow-Origin", "*");

  if (url === "/" && method === "GET") {
    res.writeHead(200, { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" });
    return res.end(HTML);
  }
  if (url === "/status" && method === "GET") {
    res.writeHead(200, { "Content-Type": "application/json" });
    return res.end(JSON.stringify(await getStatus()));
  }
  if (url === "/stop/launcher" && method === "POST") {
    const origin = req.headers.origin;
    if (origin && origin !== `http://localhost:${LAUNCHER_PORT}` && origin !== `http://127.0.0.1:${LAUNCHER_PORT}`) {
      res.writeHead(403);
      return res.end("Origin not allowed");
    }
    res.once("finish", () => {
      srv.close();
      for (const client of sseClients) client.end();
      setImmediate(() => process.exit(0));
    });
    res.writeHead(200, { "Content-Type": "application/json" });
    return res.end(JSON.stringify({ ok: true }));
  }

  // Actions — wrapped in try/catch so errors appear in the log, never cause HTTP 500.
  function act(fn, ch) { try { fn(); } catch (e) { pushLog(ch, "Launch error: " + e.message, "sys"); } }
  if (url === "/start/server")   { act(() => spawnService("server"), "server"); res.writeHead(200); return res.end("ok"); }
  if (url === "/start/client")   { act(() => spawnService("client"), "client"); res.writeHead(200); return res.end("ok"); }
  if (url === "/stop/server")    { act(() => killService("server"), "server"); res.writeHead(200); return res.end("ok"); }
  if (url === "/stop/client")    { act(() => killService("client"), "client"); res.writeHead(200); return res.end("ok"); }
  if (url === "/install/bridge") { act(installBridge, "bridge"); res.writeHead(200); return res.end("ok"); }
  if (url === "/open/vscode")    { act(openVsCode, "bridge"); res.writeHead(200); return res.end("ok"); }

  if (url === "/logs" && method === "GET") {
    res.writeHead(200, { "Content-Type": "text/event-stream", "Cache-Control": "no-cache", "Connection": "keep-alive" });
    res.flushHeaders();
    // Replay all buffered logs in chronological order with their channel tag.
    const all = [];
    for (const name of ["server", "client", "bridge"]) {
      for (const e of logs[name]) all.push({ ...e, ch: name });
    }
    all.sort((a, b) => a.ts - b.ts);
    for (const e of all) res.write(`data: ${JSON.stringify(e)}\n\n`);
    sseClients.add(res);
    const hb = setInterval(() => { try { res.write(": hb\n\n"); } catch { clearInterval(hb); sseClients.delete(res); } }, 15000);
    req.on("close", () => { clearInterval(hb); sseClients.delete(res); });
    return;
  }

  res.writeHead(404); res.end("Not found");
}

const srv = http.createServer(async (req, res) => {
  try { await route(req, res); }
  catch (e) { if (!res.headersSent) { res.writeHead(500); res.end(String(e)); } }
});

srv.listen(LAUNCHER_PORT, "127.0.0.1", () => {
  const url = `http://localhost:${LAUNCHER_PORT}`;
  console.log(`\n  HOYA-AI-Adoption Launcher (PID ${process.pid})\n  Control panel: ${url}\n`);
  const cmd = IS_WIN ? `start "" ${url}` : os.platform() === "darwin" ? `open ${url}` : `xdg-open ${url}`;
  exec(cmd);
});

process.on("SIGINT", () => { killService("server"); killService("client"); setTimeout(() => process.exit(0), 500); });

// ── Embedded HTML control panel (design tokens match SPEC §13) ────────────────
const HTML = `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>HOYA-AI-Adoption — Setup Page</title>
<style>
*{box-sizing:border-box;margin:0;padding:0}
:root{
  --bg:#0f0f11;--panel:#1a1a1f;--panel-2:#15151a;--border:#2a2a35;
  --text:#e8e8f0;--muted:#6b6b80;
  --accent:#6366f1;--accent-hover:#4f52e0;--accent-dim:rgba(99,102,241,.13);--accent-ring:rgba(99,102,241,.3);
  --success:#22c55e;--success-dim:rgba(34,197,94,.12);--success-ring:rgba(34,197,94,.28);
  --error:#ef4444;--error-dim:rgba(239,68,68,.12);--error-ring:rgba(239,68,68,.28);
  --warning:#f59e0b;--warning-dim:rgba(245,158,11,.12);--warning-ring:rgba(245,158,11,.3);
  --font-ui:"Inter",system-ui,-apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif;
  --font-mono:"JetBrains Mono",ui-monospace,Consolas,monospace;
  --radius:10px;
}
body{font-family:var(--font-ui);background:var(--bg);color:var(--text);min-height:100vh;display:flex;flex-direction:column}

header{background:var(--panel);border-bottom:1px solid var(--border);padding:14px 28px;display:flex;align-items:center;gap:14px}
.logo{width:32px;height:32px;border-radius:8px;background:var(--accent);display:grid;place-items:center;font-size:18px;flex-shrink:0}
header h1{font-size:15px;font-weight:700;letter-spacing:-.3px}
.hdr-right{margin-left:auto;font-size:11px;color:var(--muted)}
.hdr-right code{font-family:var(--font-mono);background:rgba(255,255,255,.08);padding:1px 6px;border-radius:4px;font-size:11px}

main{flex:1;max-width:960px;width:100%;margin:0 auto;padding:28px 24px;display:flex;flex-direction:column;gap:18px}

h2{font-size:21px;font-weight:800;letter-spacing:-.5px}
.subtitle{font-size:13px;color:var(--muted);margin-top:3px}

/* global bar */
.global-bar{background:var(--panel);border:1px solid var(--border);border-radius:var(--radius);padding:13px 18px;display:flex;align-items:center;gap:10px;flex-wrap:wrap}
.g-status{margin-left:auto;display:flex;align-items:center;gap:7px;font-size:12px;color:var(--muted)}
.gdot{width:7px;height:7px;border-radius:50%;background:var(--muted);flex-shrink:0}
.gdot.all{background:var(--success);box-shadow:0 0 0 3px var(--success-ring);animation:pulse 2s infinite}
.gdot.part{background:var(--warning)}

/* ready banner */
.ready{background:var(--success-dim);border:1px solid var(--success-ring);border-radius:var(--radius);padding:13px 18px;display:none;align-items:center;gap:14px}
.ready.show{display:flex}
.ready-text{font-size:13px;font-weight:600}
.ready-text small{font-weight:400;font-size:11px;color:var(--muted);display:block;margin-top:2px}

/* cards */
.cards-top{display:grid;grid-template-columns:1fr 1fr;gap:14px}
.card{background:var(--panel);border:1px solid var(--border);border-radius:var(--radius);overflow:hidden;display:flex;flex-direction:column;transition:border-color .2s}
.card.up{border-color:var(--success-ring)}

.card-top{padding:15px 18px 13px;display:flex;align-items:flex-start;gap:12px}
.card-icon{width:38px;height:38px;border-radius:8px;background:var(--panel-2);border:1px solid var(--border);display:grid;place-items:center;flex-shrink:0}
.card-meta{flex:1;min-width:0}
.card-name{font-weight:700;font-size:14px}
.port{font-size:11px;color:var(--muted);font-family:var(--font-mono);background:var(--panel-2);padding:2px 6px;border-radius:4px;border:1px solid var(--border);margin-left:6px}
.pid-chip{display:none;font-size:10px;color:var(--muted);font-family:var(--font-mono);margin-left:7px;background:var(--panel-2);border:1px solid var(--border);padding:1px 6px;border-radius:4px}
.card-desc{font-size:12px;color:var(--muted);margin-top:5px;line-height:1.6}

/* status badge */
.badge{display:flex;align-items:center;gap:5px;font-size:11px;font-weight:700;padding:4px 10px;border-radius:20px;flex-shrink:0;white-space:nowrap}
.badge.up  {background:var(--success-dim);color:var(--success);border:1px solid var(--success-ring)}
.badge.down{background:var(--panel-2);color:var(--muted);border:1px solid var(--border)}
.badge.busy{background:var(--warning-dim);color:var(--warning);border:1px solid var(--warning-ring)}
.bdot{width:6px;height:6px;border-radius:50%;background:currentColor;flex-shrink:0}
.badge.up .bdot{animation:pulse 2s infinite;box-shadow:0 0 0 2px var(--success-ring)}
.badge.busy .bdot{animation:spin 1s linear infinite}

.card-actions{padding:0 18px 15px;display:flex;align-items:center;gap:8px;flex-wrap:wrap}
.log-btn{margin-left:auto;font-size:11px;color:var(--muted);background:none;border:none;cursor:pointer;display:flex;align-items:center;gap:4px;padding:4px 6px;border-radius:4px}
.log-btn:hover{background:var(--panel-2);color:var(--text)}

/* bridge info strip */
.bridge-info{margin:0 18px 14px;padding:10px 14px;background:var(--panel-2);border:1px solid var(--border);border-radius:7px;font-size:12px;color:var(--muted);line-height:1.7}
.bridge-info b{color:var(--text)}
.bridge-steps{margin-top:6px;padding-left:16px;list-style:decimal}
.bridge-steps li{margin-top:3px}

/* log panel */
.log-wrap{border-top:1px solid var(--border);display:none;flex-direction:column}
.log-wrap.open{display:flex}
.log-bar{padding:5px 14px;background:var(--panel-2);display:flex;align-items:center;justify-content:space-between}
.log-bar span{font-size:11px;color:var(--muted)}
.log-clr{font-size:11px;color:var(--muted);background:none;border:none;cursor:pointer;padding:2px 6px;border-radius:3px}
.log-clr:hover{color:var(--text);background:var(--border)}
.log-body{height:180px;overflow-y:auto;padding:10px 14px;background:#07090f;font-family:var(--font-mono);font-size:11px;line-height:1.8}
.ll{white-space:pre-wrap;word-break:break-all}
.ll.err{color:#f87171}.ll.sys{color:var(--muted);font-style:italic}
.ll.ph{color:var(--muted);font-style:italic}

/* buttons */
.btn{display:inline-flex;align-items:center;gap:5px;padding:7px 14px;border-radius:7px;border:none;font-size:13px;font-weight:600;cursor:pointer;transition:all .15s;white-space:nowrap;text-decoration:none}
.btn:disabled{opacity:.35;cursor:not-allowed}
.btn-primary{background:var(--accent);color:#fff}
.btn-primary:hover:not(:disabled){background:var(--accent-hover)}
.btn-ghost{background:var(--panel-2);color:var(--text);border:1px solid var(--border)}
.btn-ghost:hover:not(:disabled){background:var(--border)}
.btn-danger{background:var(--error-dim);color:var(--error);border:1px solid var(--error-ring)}
.btn-danger:hover:not(:disabled){background:rgba(239,68,68,.22)}
.btn-success{background:var(--success-dim);color:var(--success);border:1px solid var(--success-ring)}
.btn-success:hover:not(:disabled){background:rgba(34,197,94,.22)}
.btn-yellow{background:var(--warning-dim);color:var(--warning);border:1px solid var(--warning-ring)}
.btn-yellow:hover:not(:disabled){background:rgba(245,158,11,.22)}
.btn-lg{padding:9px 18px;font-size:14px;border-radius:8px}

@keyframes pulse{0%,100%{opacity:1}50%{opacity:.5}}
@keyframes spin{to{transform:rotate(360deg)}}

/* help / quick-start panel */
.help-card{background:var(--panel);border:1px solid var(--border);border-radius:var(--radius);overflow:hidden}
.help-hdr{padding:12px 18px;display:flex;align-items:center;justify-content:space-between;cursor:pointer;user-select:none;font-size:13px;font-weight:600;gap:8px;transition:background .15s}
.help-hdr:hover{background:var(--panel-2)}
.help-hdr .chev{transition:transform .2s;flex-shrink:0}
.help-hdr.open .chev{transform:rotate(180deg)}
.help-body{padding:0 18px 18px;display:none;flex-direction:column;gap:16px;border-top:1px solid var(--border)}
.help-body.open{display:flex}
.help-sec{font-size:12px;color:var(--muted);line-height:1.8}
.help-sec h4{font-size:12px;font-weight:700;color:var(--text);margin:0 0 8px;display:flex;align-items:center;gap:7px}
.help-sec b{color:var(--text)}
.help-sec code{font-family:var(--font-mono);background:var(--panel-2);padding:1px 6px;border-radius:3px;font-size:11px;border:1px solid var(--border);color:var(--text)}
.help-steps{display:flex;flex-direction:column;gap:9px;margin-top:4px}
.help-step{display:flex;gap:11px;align-items:flex-start}
.help-num{width:22px;height:22px;min-width:22px;border-radius:50%;background:var(--accent);color:#fff;font-size:11px;font-weight:800;display:grid;place-items:center;margin-top:1px}
.help-divider{border:none;border-top:1px solid var(--border);margin:2px 0}
</style>
</head>
<body>
<header>
  <div class="logo">&#x2B21;</div>
  <h1>HOYA-AI-Adoption &mdash; Setup Page</h1>
  <span class="hdr-right">Launcher &mdash; port 3030 &mdash; PID <code>${process.pid}</code></span>
</header>

<main>
  <div>
    <h2>Setup Page</h2>
    <p class="subtitle">Start the backend &amp; frontend, then install the Copilot Bridge &mdash; no terminal needed.</p>
  </div>

  <!-- Quick Start / Help -->
  <div class="help-card">
    <div class="help-hdr" id="help-hdr" onclick="toggleHelp()">
      <div style="display:flex;align-items:center;gap:8px">
        <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="var(--accent)" stroke-width="2"><circle cx="12" cy="12" r="10"/><line x1="12" y1="8" x2="12" y2="12"/><line x1="12" y1="16" x2="12.01" y2="16"/></svg>
        Quick Start &mdash; how to use this launcher
      </div>
      <svg class="chev" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5"><polyline points="6 9 12 15 18 9"/></svg>
    </div>
    <div class="help-body" id="help-body">
      <div class="help-sec" style="padding-top:4px">
        <h4>
          <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="var(--accent)" stroke-width="2"><path d="M5 3l14 9-14 9V3z"/></svg>
          4 steps to your first document
        </h4>
        <div class="help-steps">
          <div class="help-step"><div class="help-num">1</div><div>Click <b>Start</b> on <b>Backend Server</b>. Wait for the green <b style="color:var(--success)">Running</b> badge, then <b>Start</b> the <b>Frontend Client</b>.</div></div>
          <div class="help-step"><div class="help-num">2</div><div>(Recommended) <b>Install Copilot Bridge</b>, open VS Code, and <b>Reload Window</b> so the bridge activates on <code>:3131</code>.</div></div>
          <div class="help-step"><div class="help-num">3</div><div>Open the app at <code>http://localhost:5173</code>, go to <b>LLM Settings</b>, and pick a provider (Copilot Bridge needs no key; Azure/Claude/OpenAI need credentials).</div></div>
          <div class="help-step"><div class="help-num">4</div><div>Create a <b>project</b> &rarr; a <b>feature</b> &rarr; upload reference files + type context &rarr; pick a doc type (FDD/TDD/custom) &rarr; <b>Generate</b>.</div></div>
        </div>
      </div>
      <hr class="help-divider">
      <div class="help-sec">
        <h4>Tips</h4>
        <ul style="padding-left:18px">
          <li style="margin-top:4px">Click <b>Logs</b> on any card to watch live output. Failures show up there.</li>
          <li style="margin-top:4px">The <b>PID</b> chip is the managed process ID. To kill a stuck service: <code>taskkill /PID &lt;number&gt; /T /F</code>.</li>
          <li style="margin-top:4px">Your AI credentials are saved in <code>{PROJECTS_ROOT}/.env</code> by the app's LLM Settings page &mdash; do not commit it.</li>
          <li style="margin-top:4px">The launcher runs on port 3030; once both services are up you can close it and the app keeps working.</li>
        </ul>
      </div>
    </div>
  </div>

  <!-- global bar -->
  <div class="global-bar">
    <button class="btn btn-primary btn-lg" onclick="startAll()">
      <svg width="13" height="13" viewBox="0 0 24 24" fill="currentColor"><path d="M5 3l14 9-14 9V3z"/></svg>
      Start All
    </button>
    <button class="btn btn-ghost btn-lg" onclick="stopAll()">
      <svg width="12" height="12" viewBox="0 0 24 24" fill="currentColor"><rect x="4" y="4" width="16" height="16" rx="3"/></svg>
      Stop All
    </button>
    <button class="btn btn-danger btn-lg" id="launcher-stop" onclick="stopLauncher()" title="Stop only the launcher">
      &#x23FB; Stop Launcher
    </button>
    <div class="g-status">
      <div class="gdot" id="gdot"></div>
      <span id="glabel">Checking&hellip;</span>
    </div>
  </div>

  <!-- ready banner -->
  <div id="ready-banner" class="ready">
    <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="var(--success)" stroke-width="2.5"><circle cx="12" cy="12" r="10"/><path d="M9 12l2 2 4-4"/></svg>
    <div class="ready-text">
      Backend &amp; frontend are running!
      <small>Open the app at localhost:5173</small>
    </div>
    <a href="http://localhost:5173" target="_blank" class="btn btn-primary" style="margin-left:auto">Open App &rarr;</a>
  </div>

  <!-- server + client -->
  <div class="cards-top">

    <!-- Server -->
    <div class="card" id="card-server">
      <div class="card-top">
        <div class="card-icon">
          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="var(--accent)" stroke-width="1.8"><rect x="2" y="3" width="20" height="4" rx="1"/><rect x="2" y="10" width="20" height="4" rx="1"/><rect x="2" y="17" width="20" height="4" rx="1"/><circle cx="6" cy="5" r="1" fill="var(--accent)" stroke="none"/><circle cx="6" cy="12" r="1" fill="var(--accent)" stroke="none"/><circle cx="6" cy="19" r="1" fill="var(--accent)" stroke="none"/></svg>
        </div>
        <div class="card-meta">
          <div style="display:flex;align-items:center;margin-bottom:5px">
            <span class="card-name">Backend Server</span><span class="port">:8080</span><span id="pid-server" class="pid-chip"></span>
          </div>
          <div class="card-desc">Express API &mdash; handles LLM calls, file writes, and SSE streaming. Start this first.</div>
        </div>
        <div class="badge down" id="badge-server"><div class="bdot"></div><span id="badge-server-lbl">Stopped</span></div>
      </div>
      <div class="card-actions">
        <button class="btn btn-primary" id="svr-start" onclick="startService('server')">
          <svg width="11" height="11" viewBox="0 0 24 24" fill="currentColor"><path d="M5 3l14 9-14 9V3z"/></svg>Start
        </button>
        <button class="btn btn-danger" id="svr-stop" onclick="stopService('server')" style="display:none">
          <svg width="11" height="11" viewBox="0 0 24 24" fill="currentColor"><rect x="4" y="4" width="16" height="16" rx="2"/></svg>Stop
        </button>
        <button class="log-btn" onclick="toggleLog('server')">
          <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="4 17 10 11 4 5"/><line x1="12" y1="19" x2="20" y2="19"/></svg>Logs
        </button>
      </div>
      <div class="log-wrap" id="logw-server">
        <div class="log-bar"><span>Server output</span><button class="log-clr" onclick="clearLog('server')">Clear</button></div>
        <div class="log-body" id="log-server"><div class="ll ph">No output yet.</div></div>
      </div>
    </div>

    <!-- Client -->
    <div class="card" id="card-client">
      <div class="card-top">
        <div class="card-icon">
          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="var(--accent)" stroke-width="1.8"><rect x="2" y="3" width="20" height="14" rx="2"/><line x1="8" y1="21" x2="16" y2="21"/><line x1="12" y1="17" x2="12" y2="21"/></svg>
        </div>
        <div class="card-meta">
          <div style="display:flex;align-items:center;margin-bottom:5px">
            <span class="card-name">Frontend Client</span><span class="port">:5173</span><span id="pid-client" class="pid-chip"></span>
          </div>
          <div class="card-desc">Vite dev server &mdash; serves the React UI. Start after the backend is up.</div>
        </div>
        <div class="badge down" id="badge-client"><div class="bdot"></div><span id="badge-client-lbl">Stopped</span></div>
      </div>
      <div class="card-actions">
        <button class="btn btn-primary" id="cli-start" onclick="startService('client')">
          <svg width="11" height="11" viewBox="0 0 24 24" fill="currentColor"><path d="M5 3l14 9-14 9V3z"/></svg>Start
        </button>
        <button class="btn btn-danger" id="cli-stop" onclick="stopService('client')" style="display:none">
          <svg width="11" height="11" viewBox="0 0 24 24" fill="currentColor"><rect x="4" y="4" width="16" height="16" rx="2"/></svg>Stop
        </button>
        <a href="http://localhost:5173" target="_blank" class="btn btn-success" id="cli-open" style="display:none">Open App &rarr;</a>
        <button class="log-btn" onclick="toggleLog('client')">
          <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="4 17 10 11 4 5"/><line x1="12" y1="19" x2="20" y2="19"/></svg>Logs
        </button>
      </div>
      <div class="log-wrap" id="logw-client">
        <div class="log-bar"><span>Client output</span><button class="log-clr" onclick="clearLog('client')">Clear</button></div>
        <div class="log-body" id="log-client"><div class="ll ph">No output yet.</div></div>
      </div>
    </div>
  </div>

  <!-- Copilot Bridge -->
  <div class="card" id="card-bridge">
    <div class="card-top">
      <div class="card-icon">
        <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="var(--accent)" stroke-width="1.8"><circle cx="12" cy="12" r="3"/><path d="M12 2v3M12 19v3M4.22 4.22l2.12 2.12M17.66 17.66l2.12 2.12M2 12h3M19 12h3M4.22 19.78l2.12-2.12M17.66 6.34l2.12-2.12"/></svg>
      </div>
      <div class="card-meta">
        <div style="display:flex;align-items:center;margin-bottom:5px">
          <span class="card-name">Copilot Bridge</span><span class="port">:3131</span>
        </div>
        <div class="card-desc">VS Code extension that exposes GitHub Copilot as a local API. Install once, then keep VS Code open whenever you use the app.</div>
      </div>
      <div class="badge down" id="badge-bridge"><div class="bdot"></div><span id="badge-bridge-lbl">Not running</span></div>
    </div>
    <div class="bridge-info">
      <b>How to set up the Copilot Bridge:</b>
      <ol class="bridge-steps">
        <li>Click <b>Install Copilot Bridge</b> below &mdash; this copies the extension into your VS Code extensions folder.</li>
        <li>Click <b>Open in VS Code</b> (or open it yourself), then press <b>Ctrl+Shift+P &rarr; Reload Window</b>.</li>
        <li>Check the VS Code status bar for <b>"AI Bridge OK"</b>. The badge above will turn green.</li>
        <li>Keep VS Code open while using the app &mdash; the bridge only runs while VS Code is open.</li>
      </ol>
    </div>
    <div class="card-actions">
      <button class="btn btn-yellow" id="brg-install" onclick="installBridge()">
        <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" y1="15" x2="12" y2="3"/></svg>
        Install Copilot Bridge
      </button>
      <button class="btn btn-ghost" onclick="openVsCode()">
        <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M18 3l3 3-10 10H8v-3L18 3z"/><path d="M2 20h20"/></svg>
        Open in VS Code
      </button>
      <button class="log-btn" onclick="toggleLog('bridge')">
        <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="4 17 10 11 4 5"/><line x1="12" y1="19" x2="20" y2="19"/></svg>Install log
      </button>
    </div>
    <div class="log-wrap" id="logw-bridge">
      <div class="log-bar"><span>Install output</span><button class="log-clr" onclick="clearLog('bridge')">Clear</button></div>
      <div class="log-body" id="log-bridge"><div class="ll ph">Install log appears here.</div></div>
    </div>
  </div>

</main>

<script>
let svrUp = false, cliUp = false, brgUp = false;
let launcherStopped = false, logStream = null;

async function poll() {
  if (launcherStopped) return;
  try {
    const s = await fetch('/status').then(r => r.json());
    if (!launcherStopped) apply(s);
  } catch {}
}

function apply({ server, client, bridge }) {
  svrUp = server.running; cliUp = client.running; brgUp = bridge.running;

  setServiceCard('server', server.running, server.managed, server.pid);
  setServiceCard('client', client.running, client.managed, client.pid);
  setBridgeCard(bridge.running, bridge.installing);

  const n = (svrUp?1:0)+(cliUp?1:0)+(brgUp?1:0);
  const dot = document.getElementById('gdot');
  const lbl = document.getElementById('glabel');
  if (n === 3)    { dot.className='gdot all';  lbl.textContent='All services ready'; }
  else if (n > 0) { dot.className='gdot part'; lbl.textContent=n+' of 3 ready'; }
  else            { dot.className='gdot';      lbl.textContent='Nothing running'; }

  document.getElementById('ready-banner').className = 'ready' + (svrUp && cliUp ? ' show' : '');
}

function setServiceCard(name, running, managed, pid) {
  document.getElementById('card-'+name).className = 'card' + (running ? ' up' : '');
  const b = document.getElementById('badge-'+name);
  b.className = 'badge ' + (running ? 'up' : (managed ? 'busy' : 'down'));
  document.getElementById('badge-'+name+'-lbl').textContent = running ? 'Running' : (managed ? 'Starting…' : 'Stopped');
  const showStop = running || managed;
  document.getElementById((name==='server'?'svr':'cli')+'-start').style.display = showStop ? 'none' : '';
  document.getElementById((name==='server'?'svr':'cli')+'-stop').style.display  = showStop ? '' : 'none';
  if (name === 'client') document.getElementById('cli-open').style.display = running ? '' : 'none';
  const pidEl = document.getElementById('pid-'+name);
  if (pidEl) { pidEl.textContent = pid ? 'PID '+pid : ''; pidEl.style.display = pid ? '' : 'none'; }
}

function setBridgeCard(running, installing) {
  document.getElementById('card-bridge').className = 'card' + (running ? ' up' : '');
  const b = document.getElementById('badge-bridge');
  if (running)        { b.className='badge up';   document.getElementById('badge-bridge-lbl').textContent='Running'; }
  else if (installing){ b.className='badge busy'; document.getElementById('badge-bridge-lbl').textContent='Installing…'; }
  else                { b.className='badge down'; document.getElementById('badge-bridge-lbl').textContent='Not running'; }
  document.getElementById('brg-install').disabled = installing;
}

function showErr(msg) {
  let el = document.getElementById('_err_banner');
  if (!el) {
    el = document.createElement('div');
    el.id = '_err_banner';
    el.style.cssText = 'position:fixed;top:0;left:0;right:0;z-index:9999;background:#ef4444;color:#fff;padding:10px 20px;font-size:13px;cursor:pointer;font-family:monospace';
    el.title = 'Click to dismiss';
    el.onclick = () => el.remove();
    document.body.prepend(el);
  }
  el.textContent = 'Action failed: ' + msg + '  [click to dismiss]';
}
window.onerror = (msg, _s, line) => showErr(msg + ' (line ' + line + ')');
window.onunhandledrejection = e => showErr((e.reason && e.reason.message) || String(e.reason));

async function act(url, logName) {
  try {
    const r = await fetch(url);
    if (logName) openLog(logName);
    if (!r.ok) {
      const body = await r.text().catch(() => '');
      showErr(body ? body.slice(0, 300) : ('HTTP ' + r.status + ' from ' + url));
    }
  } catch(e) { showErr(e.message + ' — is the launcher running?'); }
}

async function startService(name) { await act('/start/'+name, name); setTimeout(poll, 1200); }
async function stopService(name)  { await act('/stop/'+name, name);  setTimeout(poll, 1500); }
async function installBridge()     { await act('/install/bridge', 'bridge'); setTimeout(poll, 500); }
async function openVsCode()        { await act('/open/vscode', 'bridge'); }

async function stopLauncher() {
  if (!confirm('Stop only the launcher? Frontend, backend and Copilot Bridge will remain running.')) return;
  const button = document.getElementById('launcher-stop');
  button.disabled = true;
  try {
    const response = await fetch('/stop/launcher', { method: 'POST' });
    if (!response.ok) throw new Error('HTTP ' + response.status);
    launcherStopped = true;
    clearInterval(pollTimer);
    if (logStream) logStream.close();
    document.querySelectorAll('button').forEach(control => { control.disabled = true; });
    document.getElementById('gdot').className = 'gdot';
    document.getElementById('glabel').textContent = 'Launcher stopped';
  } catch (error) {
    button.disabled = false;
    showErr(error.message);
  }
}

async function startAll() {
  await act('/start/server', 'server');
  await new Promise(r=>setTimeout(r,900));
  await act('/start/client', 'client');
  setTimeout(poll, 2000);
}
async function stopAll() {
  await act('/stop/client', null);
  await act('/stop/server', null);
  setTimeout(poll, 800);
}

function toggleHelp() {
  document.getElementById('help-hdr').classList.toggle('open');
  document.getElementById('help-body').classList.toggle('open');
}

function openLog(name)   { document.getElementById('logw-'+name).classList.add('open'); }
function toggleLog(name) { document.getElementById('logw-'+name).classList.toggle('open'); }
function clearLog(name)  { document.getElementById('log-'+name).innerHTML='<div class="ll ph">Cleared.</div>'; }

function appendLog(name, e) {
  const el = document.getElementById('log-'+name);
  if (!el) return;
  const ph = el.querySelector('.ph'); if (ph) ph.remove();
  const d  = document.createElement('div');
  const time = e.ts ? new Date(e.ts).toLocaleTimeString([], {hour:'2-digit',minute:'2-digit',second:'2-digit'}) : '';
  d.className = 'll' + (e.level==='err' ? ' err' : e.level==='sys' ? ' sys' : '');
  d.textContent = (time ? time + '  ' : '') + e.text;
  el.appendChild(d);
  if (el.scrollHeight - el.scrollTop < el.clientHeight + 60) el.scrollTop = el.scrollHeight;
  while (el.children.length > 250) el.removeChild(el.firstChild);
}

function connectSse() {
  if (launcherStopped) return;
  const es = new EventSource('/logs');
  logStream = es;
  es.onmessage = ev => { try { const d = JSON.parse(ev.data); appendLog(d.ch, d); } catch {} };
  es.onerror   = ()  => { es.close(); setTimeout(connectSse, 3000); };
}

poll();
const pollTimer = setInterval(poll, 3000);
connectSse();
</script>
</body>
</html>`;

#!/usr/bin/env node
// Stops processes bound to the application's default service ports.
// Fixes "address already in use" / EADDRINUSE errors when a previous
// server/client/launcher process was not shut down cleanly.
// Usage:  node server/scripts/stop-ports.js [port ...]
//   (no args = stop the default launcher/server/client/bridge ports)

"use strict";
const { execSync } = require("child_process");
const os = require("os");

const DEFAULT_PORTS = [3030, 8080, 5173, 3131]; // launcher, server, client, Copilot Bridge
const IS_WIN = os.platform() === "win32";

function portsFromArgs() {
  const args = process.argv.slice(2).map(Number).filter(n => Number.isInteger(n) && n > 0);
  return args.length ? args : DEFAULT_PORTS;
}

function findPidsWindows(port) {
  let stdout;
  try {
    stdout = execSync("netstat -ano", { encoding: "utf8" });
  } catch (e) {
    console.error(`netstat failed: ${e.message}`);
    return [];
  }
  const pids = new Set();
  const re = new RegExp(`:${port}\\s`);
  for (const line of stdout.split(/\r?\n/)) {
    if (re.test(line) && /LISTENING/.test(line)) {
      const parts = line.trim().split(/\s+/);
      const pid = parts[parts.length - 1];
      if (pid && /^\d+$/.test(pid) && pid !== "0") pids.add(pid);
    }
  }
  return [...pids];
}

function findPidsPosix(port) {
  try {
    const stdout = execSync(`lsof -ti tcp:${port} -sTCP:LISTEN`, { encoding: "utf8" });
    return stdout.split(/\r?\n/).map(s => s.trim()).filter(Boolean);
  } catch {
    return []; // lsof exits non-zero when no match is found
  }
}

function stopPort(port) {
  const pids = IS_WIN ? findPidsWindows(port) : findPidsPosix(port);
  if (pids.length === 0) {
    console.log(`Port ${port}: no listening process found.`);
    return;
  }
  for (const pid of pids) {
    try {
      if (IS_WIN) {
        execSync(`taskkill /PID ${pid} /T /F`, { encoding: "utf8" });
      } else {
        execSync(`kill -9 ${pid}`);
      }
      console.log(`Port ${port}: stopped process PID ${pid}.`);
    } catch (e) {
      console.error(`Port ${port}: could not stop PID ${pid} (${e.message}).`);
    }
  }
}

for (const port of portsFromArgs()) {
  stopPort(port);
}

# AI First Delivery — Copilot Bridge

A VS Code extension that exposes your GitHub Copilot subscription as a local OpenAI-compatible HTTP API on `http://127.0.0.1:3131`.

## How it works

```
AI First Delivery server (port 8080)
        │
        │  POST http://127.0.0.1:3131/chat/completions
        │  { model, messages, stream: true }   ← OpenAI format
        ▼
VS Code Extension (this)
        │
        │  vscode.lm.selectChatModels({ vendor: "copilot" })
        │  model.sendRequest(messages)          ← official VS Code LM API
        ▼
GitHub Copilot Chat
(your existing Copilot Business / Enterprise seat)
```

The bridge runs **inside the VS Code process** — it uses VS Code's official `vscode.lm` Language Model API, the same one used by the Copilot Chat extension. No tokens are extracted. No extra credentials needed.

**Zero npm dependencies** — uses only Node's built-in `http` module and VS Code APIs.

---

## Install (one-time per machine)

Open PowerShell at the **repository root**:

```powershell
Copy-Item -Recurse -Force `
  "tools\vscode-copilot-bridge" `
  "$env:USERPROFILE\.vscode\extensions\ai-first-delivery-copilot-bridge-0.1.0"
```

Then **restart VS Code** (or run the Reload Window command).

> Do NOT run `npm install` inside the extension folder — it has no dependencies.

---

## Verify it's running

**Status bar**: look for `$(copilot) AI Bridge ✓` in the bottom-right corner.

**Terminal:**
```powershell
curl http://127.0.0.1:3131/health
# → {"ok":true,"port":3131,"version":"0.1.0"}

curl http://127.0.0.1:3131/models
# → {"object":"list","data":[{"id":"copilot-gpt-4o","family":"gpt-4o",...}]}
```

---

## Configure AI First Delivery

In `AIFirstDeliveryApp/.env`:
```env
LLM_PROVIDER=copilot-bridge
COPILOT_BRIDGE_URL=http://127.0.0.1:3131
COPILOT_BRIDGE_MODEL_FAMILY=gpt-4o
```

Or use the **LLM Settings** page in the app — select "Copilot Bridge (VS Code)" and click Save.

---

## API reference

### `GET /health`
```json
{"ok": true, "port": 3131, "version": "0.1.0"}
```

### `GET /models`
Returns the Copilot models available on your subscription:
```json
{
  "object": "list",
  "data": [
    {"id": "copilot-gpt-4o", "family": "gpt-4o", "name": "GPT-4o", "maxInputTokens": 128000},
    {"id": "copilot-claude-3.5-sonnet", "family": "claude-3.5-sonnet", "name": "Claude 3.5 Sonnet", "maxInputTokens": 200000}
  ]
}
```

### `POST /chat/completions`
OpenAI-compatible. Supports both streaming and non-streaming.

**Request:**
```json
{
  "model": "gpt-4o",
  "messages": [
    {"role": "system", "content": "You are a helpful assistant."},
    {"role": "user", "content": "Write a spec."}
  ],
  "stream": true,
  "max_tokens": 4096
}
```

**Streaming response** (`stream: true`): Server-Sent Events in OpenAI chunk format.  
**Non-streaming response** (`stream: false`): Standard OpenAI completion object.

---

## VS Code commands

Open Command Palette (`Ctrl+Shift+P`):

| Command | Effect |
|---|---|
| `AI First: Show Copilot Bridge Status` | Popup showing bridge state and URL |
| `AI First: Restart Copilot Bridge` | Restart the HTTP server without restarting VS Code |

---

## Prerequisites

| Requirement | Check |
|---|---|
| VS Code 1.90+ | `code --version` |
| GitHub Copilot Chat extension | Extensions → search "GitHub Copilot Chat" → installed |
| Active Copilot subscription | github.com → Settings → Copilot |
| Signed in to GitHub in VS Code | Bottom-left accounts icon |

---

## Troubleshooting

| Problem | Fix |
|---|---|
| `AI Bridge ✗` in status bar | Run: **AI First: Restart Copilot Bridge** |
| Port 3131 already in use | Edit `const PORT = 3131` in `extension.js`, re-copy, set `COPILOT_BRIDGE_URL` in `.env` |
| "No Copilot model available" | Sign in to GitHub in VS Code; verify Copilot subscription |
| Bridge stops mid-run | VS Code was closed — keep VS Code open while running the pipeline |

---

## Updating

After any change to `extension.js`:

```powershell
Copy-Item -Recurse -Force `
  "tools\vscode-copilot-bridge" `
  "$env:USERPROFILE\.vscode\extensions\ai-first-delivery-copilot-bridge-0.1.0"
```

Then run: **AI First: Restart Copilot Bridge** (no VS Code restart needed).

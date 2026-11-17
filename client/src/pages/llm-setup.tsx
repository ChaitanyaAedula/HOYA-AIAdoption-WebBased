import { useEffect, useState } from "react";
import { api, type ConfigMap, type RunnerInfo } from "../api/client";

interface ProviderDef {
  id: string;
  name: string;
  blurb: string;
  fields: Array<{
    key: keyof ConfigMap;
    label: string;
    placeholder?: string;
    type?: string;
    hint?: string;
    select?: boolean;
  }>;
}

const PROVIDERS: ProviderDef[] = [
  {
    id: "copilot-bridge",
    name: "Copilot Bridge",
    blurb: "GitHub Copilot via the local VS Code bridge (default, no API key).",
    fields: [
      { key: "COPILOT_BRIDGE_URL", label: "Bridge URL", placeholder: "http://127.0.0.1:3131" },
      {
        key: "COPILOT_BRIDGE_MODEL_FAMILY",
        label: "Default LLM model",
        select: true,
        hint: "Used by the Copilot Bridge runner and the ADO Analyzers unless a run explicitly picks a different model.",
      },
    ],
  },
  {
    id: "azure-openai",
    name: "Azure OpenAI",
    blurb: "Azure-hosted OpenAI deployment.",
    fields: [
      { key: "AZURE_OPENAI_ENDPOINT", label: "Endpoint", placeholder: "https://your-resource.openai.azure.com/" },
      { key: "AZURE_OPENAI_DEPLOYMENT", label: "Deployment", placeholder: "gpt-4o" },
      { key: "AZURE_OPENAI_API_VERSION", label: "API Version", placeholder: "2024-02-01" },
      { key: "AZURE_OPENAI_MAX_TOKENS", label: "Max tokens (optional)", placeholder: "4096" },
      { key: "AZURE_OPENAI_API_KEY", label: "API Key", type: "password", placeholder: "••••••••" },
    ],
  },
  {
    id: "claude",
    name: "Claude",
    blurb: "Anthropic Claude API.",
    fields: [
      { key: "ANTHROPIC_MODEL", label: "Model", placeholder: "claude-sonnet-4-6" },
      { key: "ANTHROPIC_MAX_TOKENS", label: "Max tokens (optional)", placeholder: "8192" },
      { key: "ANTHROPIC_API_KEY", label: "API Key", type: "password", placeholder: "sk-ant-••••••••" },
    ],
  },
  {
    id: "openai",
    name: "OpenAI",
    blurb: "OpenAI API (platform.openai.com).",
    fields: [
      { key: "OPENAI_MODEL", label: "Model", placeholder: "gpt-4o" },
      { key: "OPENAI_MAX_TOKENS", label: "Max tokens (optional)", placeholder: "4096" },
      { key: "OPENAI_API_KEY", label: "API Key", type: "password", placeholder: "sk-••••••••" },
    ],
  },
  {
    id: "github-copilot",
    name: "GitHub Copilot",
    blurb: "Direct GitHub Copilot API.",
    fields: [
      { key: "GITHUB_COPILOT_MODEL", label: "Model (optional)", placeholder: "gpt-4o" },
      {
        key: "GITHUB_TOKEN",
        label: "GitHub Token (optional)",
        type: "password",
        placeholder: "ghp_••••••••",
        hint: "Leave blank to use the gh CLI auth token.",
      },
    ],
  },
];

export function LLMSetup() {
  const [runners, setRunners] = useState<RunnerInfo[]>([]);
  const [config, setConfig] = useState<ConfigMap>({});
  const [selectedProvider, setSelectedProvider] = useState<string>("");
  const [loading, setLoading] = useState(true);

  const [dirty, setDirty] = useState(false);
  const [saving, setSaving] = useState(false);
  const [saveMsg, setSaveMsg] = useState("");
  const [saveOk, setSaveOk] = useState<boolean | null>(null);

  const [testing, setTesting] = useState(false);
  const [testMsg, setTestMsg] = useState("");
  const [testOk, setTestOk] = useState<boolean | null>(null);

  useEffect(() => {
    Promise.all([api.runners(), api.getConfig()])
      .then(([r, c]) => {
        setRunners(r.runners);
        setConfig(c.config);
        setSelectedProvider(c.config.LLM_PROVIDER ?? r.runners[0]?.id ?? "copilot-bridge");
      })
      .catch(() => {})
      .finally(() => setLoading(false));
  }, []);

  function set(key: string, val: string) {
    setConfig((c) => ({ ...c, [key]: val }));
    setDirty(true);
    setSaveMsg("");
  }

  function pickProvider(id: string) {
    setSelectedProvider(id);
    setDirty(true);
    setSaveMsg("");
    setTestMsg("");
    setTestOk(null);
  }

  async function save() {
    setSaving(true);
    setSaveMsg("");
    setSaveOk(null);
    try {
      const r = await api.saveConfig({ ...config, LLM_PROVIDER: selectedProvider });
      setSaveMsg(r.message || "Settings saved.");
      setSaveOk(true);
      setDirty(false);
    } catch (e) {
      setSaveMsg(String(e));
      setSaveOk(false);
    } finally {
      setSaving(false);
    }
  }

  async function test() {
    setTesting(true);
    setTestMsg("");
    setTestOk(null);
    try {
      const r = await api.testConfig(selectedProvider);
      setTestMsg(r.message);
      setTestOk(r.ok);
    } catch (e) {
      setTestMsg(String(e));
      setTestOk(false);
    } finally {
      setTesting(false);
    }
  }

  if (loading)
    return (
      <div className="empty-state">
        <div className="loading-spinner" />
      </div>
    );

  const active = PROVIDERS.find((p) => p.id === selectedProvider);
  const runnerById = (id: string) => runners.find((r) => r.id === id);
  // Guarantee GPT-4o is always a selectable, pre-selected default for the Copilot Bridge's
  // "Default LLM model" even if the bridge itself didn't report it (e.g. unreachable).
  const bridgeModels = runnerById("copilot-bridge")?.models ?? [];
  const defaultModelOptions = bridgeModels.some((m) => m.id === "gpt-4o")
    ? bridgeModels
    : [{ id: "gpt-4o", label: "GPT-4o" }, ...bridgeModels];

  return (
    <div className="page fade-in">
      <div className="page-header">
        <div>
          <h1 className="page-title">LLM Settings</h1>
          <p className="page-subtitle">Pick your active provider and configure its credentials.</p>
        </div>
        <div className="row">
          <button className="btn btn-secondary" onClick={test} disabled={testing}>
            {testing ? "Testing…" : "Test connection"}
          </button>
          <button className="btn btn-primary" onClick={save} disabled={saving || !dirty}>
            {saving ? "Saving…" : "Save"}
          </button>
        </div>
      </div>

      {saveMsg && <div className={`alert alert--${saveOk ? "success" : "error"}`}>{saveMsg}</div>}
      {testMsg && <div className={`alert alert--${testOk ? "success" : "error"}`}>{testMsg}</div>}

      <h2 className="section-title">Active provider</h2>
      <div className="provider-grid">
        {PROVIDERS.map((p) => {
          const r = runnerById(p.id);
          const available = r?.available ?? false;
          return (
            <div
              key={p.id}
              className={`provider-card${selectedProvider === p.id ? " provider-card--selected" : ""}`}
              onClick={() => pickProvider(p.id)}
            >
              <div className="provider-name">{p.name}</div>
              <div className="provider-mode">{p.blurb}</div>
              <div className={`provider-status provider-status--${available ? "ok" : "off"}`}>
                <svg width="8" height="8" viewBox="0 0 8 8">
                  <circle cx="4" cy="4" r="4" fill="currentColor" />
                </svg>
                {available ? "credentials set" : "not configured"}
              </div>
            </div>
          );
        })}
      </div>

      {active && (
        <>
          <h2 className="section-title">Credentials — {active.name}</h2>
          <div className="card col gap-16">
            {active.fields.map((f) => (
              <div className="form-group" key={String(f.key)}>
                <label className="form-label">{f.label}</label>
                {f.select ? (
                  <select
                    className="input"
                    value={config[f.key] || "gpt-4o"}
                    onChange={(e) => set(String(f.key), e.target.value)}
                  >
                    {defaultModelOptions.map((m) => (
                      <option key={m.id} value={m.id}>
                        {m.label}
                      </option>
                    ))}
                  </select>
                ) : (
                  <input
                    className="input"
                    type={f.type ?? "text"}
                    value={config[f.key] ?? ""}
                    onChange={(e) => set(String(f.key), e.target.value)}
                    placeholder={f.placeholder}
                    spellCheck={false}
                  />
                )}
                {f.hint && <p className="hint">{f.hint}</p>}
              </div>
            ))}
          </div>
        </>
      )}
    </div>
  );
}
